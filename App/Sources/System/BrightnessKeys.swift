import AppKit
import Carbon.HIToolbox
import CoreAudio
import SunmillCore
import SunmillDesk

/// Lets the keyboard's own brightness and volume keys control external displays. This is the one feature that needs
/// the Accessibility permission, and it is only asked for when the feature is switched on.
@Observable final class BrightnessKeys {
  @ObservationIgnored private let engine: DeskEngine
  @ObservationIgnored private let hud: HUD
  @ObservationIgnored private var tap: CFMachPort?
  @ObservationIgnored private var loop: CFRunLoopSource?
  @ObservationIgnored private var plain: PlainKeys?
  @ObservationIgnored private var wanted = false
  private(set) var isRunning = false
  init(engine: DeskEngine, hud: HUD) {
    self.engine = engine; self.hud = hud
    // macOS says when someone changes the Accessibility list, so nobody has to come back and press a button here.
    DistributedNotificationCenter.default().addObserver(forName: .init("com.apple.accessibility.api"), object: nil, queue: .main) { [weak self] _ in
      Task { @MainActor in try? await Task.sleep(for: .milliseconds(400)); if let self, self.wanted { self.start(askIfNeeded: false) } }
    }
  }

  @discardableResult func start(askIfNeeded: Bool) -> Bool {
    wanted = true
    if isRunning { return true }
    guard AXIsProcessTrusted() else {
      if askIfNeeded { AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary) }
      return false
    }
    let mask = CGEventMask(1 << 14) // system-defined events: the media keys
    tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap, eventsOfInterest: mask, callback: { _, type, event, me in
      let keys = Unmanaged<BrightnessKeys>.fromOpaque(me!).takeUnretainedValue()
      let swallow = MainActor.assumeIsolated { () -> Bool in
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput { if let t = keys.tap { CGEvent.tapEnable(tap: t, enable: true) }; return false }
        return keys.handle(event)
      }
      return swallow ? nil : Unmanaged.passUnretained(event)
    }, userInfo: Unmanaged.passUnretained(self).toOpaque())
    guard let tap else { return false }
    loop = CFMachPortCreateRunLoopSource(nil, tap, 0); CFRunLoopAddSource(CFRunLoopGetMain(), loop, .commonModes)
    CGEvent.tapEnable(tap: tap, enable: true)
    plain = PlainKeys { SunmillApp.shared.nudge($0, fine: $1) }; plain?.start()
    isRunning = true; engine.answered(.allowKeys)
    return true
  }
  func stop() {
    wanted = false; isRunning = false; plain?.stop(); plain = nil
    if let tap { CGEvent.tapEnable(tap: tap, enable: false); CFMachPortInvalidate(tap) }
    if let loop { CFRunLoopRemoveSource(CFRunLoopGetMain(), loop, .commonModes) }
    tap = nil; loop = nil
  }

  func handle(_ e: CGEvent) -> Bool {
    guard let n = NSEvent(cgEvent: e), n.type == .systemDefined, n.subtype.rawValue == 8 else { return false }
    let code = (n.data1 & 0xFFFF_0000) >> 16, down = (n.data1 & 0xFF00) >> 8 == 0x0A
    let fine = n.modifierFlags.contains([.shift, .option])
    if let way = BrightnessKey.direction(media: code) {
      guard engine.screens.contains(where: { !$0.live.fingerprint.isBuiltin }) else { return false }
      if down { SunmillApp.shared.nudge(way, fine: fine) }
      return true
    }
    switch code {
    case 0, 1, 7: // volume up, down, mute: only when sound leaves through a display that macOS cannot turn down
      guard let s = Self.soundDisplay(engine.screens), let v = s.volume else { return false }
      if down { engine.setVolume(s, code == 7 ? (v > 0 ? 0 : lastVolume) : v + (code == 0 ? 1 : -1) / (fine ? 64 : 16)); if let now = s.volume, now > 0 { lastVolume = now }; hud.show(volumeOf: s) }
      return true
    default: return false
    }
  }
  @ObservationIgnored private var lastVolume = 0.5

  private static func soundDisplay(_ all: [Screen]) -> Screen? {
    func get<T>(_ o: AudioObjectID, _ s: AudioObjectPropertySelector, _ v: T) -> T? {
      var a = AudioObjectPropertyAddress(mSelector: s, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain), v = v, n = UInt32(MemoryLayout<T>.size)
      return withUnsafeMutablePointer(to: &v) { AudioObjectGetPropertyData(o, &a, 0, nil, &n, $0) } == noErr ? v : nil
    }
    guard let d = get(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultOutputDevice, AudioDeviceID(0)),
          let t = get(d, kAudioDevicePropertyTransportType, UInt32(0)), t == kAudioDeviceTransportTypeDisplayPort || t == kAudioDeviceTransportTypeHDMI,
          let name = get(d, kAudioObjectPropertyName, "" as CFString) as String? else { return nil }
    return all.first { $0.live.fingerprint.name.caseInsensitiveCompare(name) == .orderedSame } ?? all.first { $0.volume != nil }
  }
}

/// Keyboards that send brightness as an ordinary key. macOS can only show these together with every other key, so this runs on a thread of
/// its own, where a busy app can't slow anyone's typing down. It compares the key's number and passes everything else on, unread and unkept.
nonisolated final class PlainKeys: @unchecked Sendable {
  private let press: @MainActor (Double, Bool) -> Void, usesFunctionKeys = PlainKeys.macOSUsesFunctionKeys()
  private var tap: CFMachPort?, source: CFRunLoopSource?, loop: CFRunLoop?
  init(_ press: @escaping @MainActor (Double, Bool) -> Void) { self.press = press }

  func start() {
    let mask = CGEventMask(1 << CGEventType.keyDown.rawValue | 1 << CGEventType.keyUp.rawValue)
    tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap, eventsOfInterest: mask, callback: { _, type, event, me in
      let keys = Unmanaged<PlainKeys>.fromOpaque(me!).takeUnretainedValue()
      if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput { if let t = keys.tap { CGEvent.tapEnable(tap: t, enable: true) }; return Unmanaged.passUnretained(event) }
      return keys.handle(event, type) ? nil : Unmanaged.passUnretained(event)
    }, userInfo: Unmanaged.passUnretained(self).toOpaque())
    guard let tap else { return }
    source = CFMachPortCreateRunLoopSource(nil, tap, 0)
    let ready = DispatchSemaphore(value: 0)
    let t = Thread { [self] in loop = CFRunLoopGetCurrent(); CFRunLoopAddSource(loop, source, .commonModes); ready.signal(); CFRunLoopRun() } // keeps this object alive until it is stopped
    t.name = "Brightness keys"; t.qualityOfService = .userInteractive; t.start(); ready.wait()
    CGEvent.tapEnable(tap: tap, enable: true)
  }
  func stop() { if let tap { CGEvent.tapEnable(tap: tap, enable: false); CFMachPortInvalidate(tap) }; if let loop { CFRunLoopStop(loop) } }

  func handle(_ e: CGEvent, _ type: CGEventType) -> Bool {
    let f = e.flags, fine = f.contains([.maskShift, .maskAlternate])
    let plain = f.isDisjoint(with: [.maskCommand, .maskControl]) && (fine || f.isDisjoint(with: [.maskShift, .maskAlternate]))
    guard let way = BrightnessKey.direction(key: Int(e.getIntegerValueField(.keyboardEventKeycode)), plain: plain, usesFunctionKeys: usesFunctionKeys), Self.hasExternalDisplay else { return false }
    if type == .keyDown { let press = press; Task { @MainActor in press(way, fine) } }
    return true
  }
  private static var hasExternalDisplay: Bool {
    var ids = [CGDirectDisplayID](repeating: 0, count: 16), n: UInt32 = 0
    return CGGetActiveDisplayList(16, &ids, &n) == .success && ids.prefix(Int(n)).contains { CGDisplayIsBuiltin($0) == 0 }
  }
  /// System Settings > Keyboard > Shortcuts > Display decides whether F14 and F15 mean brightness.
  private static func macOSUsesFunctionKeys() -> Bool {
    var all: Unmanaged<CFArray>?
    guard CopySymbolicHotKeys(&all) == noErr, let list = all?.takeRetainedValue() as? [[String: Any]] else { return false }
    let on = Set(list.filter { $0[kHISymbolicHotKeyEnabled] as? Bool == true && $0[kHISymbolicHotKeyModifiers] as? Int == 0 }.compactMap { $0[kHISymbolicHotKeyCode] as? Int })
    return on.isSuperset(of: [107, 113])
  }
}
