import AppKit
import CoreAudio
import SunmillCore
import SunmillDesk

/// Lets the keyboard's own brightness and volume keys control external displays. This is the one feature that needs
/// the Accessibility permission, and it is only asked for when the feature is switched on.
final class BrightnessKeys {
  private let engine: DeskEngine, hud: HUD
  private var tap: CFMachPort?, loop: CFRunLoopSource?
  init(engine: DeskEngine, hud: HUD) { self.engine = engine; self.hud = hud }
  var isRunning: Bool { tap != nil }
  static var isAllowed: Bool { AXIsProcessTrusted() }

  @discardableResult func start(askIfNeeded: Bool) -> Bool {
    if tap != nil { return true }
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
    return true
  }
  func stop() {
    if let tap { CGEvent.tapEnable(tap: tap, enable: false); CFMachPortInvalidate(tap) }
    if let loop { CFRunLoopRemoveSource(CFRunLoopGetMain(), loop, .commonModes) }
    tap = nil; loop = nil
  }

  private func handle(_ e: CGEvent) -> Bool {
    guard let n = NSEvent(cgEvent: e), n.type == .systemDefined, n.subtype.rawValue == 8 else { return false }
    let code = (n.data1 & 0xFFFF_0000) >> 16, down = (n.data1 & 0xFF00) >> 8 == 0x0A
    let fine = n.modifierFlags.contains([.shift, .option])
    switch code {
    case 2, 3: // brightness up, down
      guard engine.screens.contains(where: { !$0.live.fingerprint.isBuiltin }) else { return false }
      if down { SunmillApp.shared.nudge(code == 2 ? 1 : -1, fine: fine) }
      return true
    case 0, 1, 7: // volume up, down, mute: only when sound leaves through a display that macOS cannot turn down
      guard let s = Self.soundDisplay(engine.screens), let v = s.volume else { return false }
      if down { engine.setVolume(s, code == 7 ? (v > 0 ? 0 : lastVolume) : v + (code == 0 ? 1 : -1) / (fine ? 64 : 16)); if let now = s.volume, now > 0 { lastVolume = now }; hud.show(volumeOf: s) }
      return true
    default: return false
    }
  }
  private var lastVolume = 0.5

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
