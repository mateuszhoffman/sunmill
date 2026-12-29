import AppKit
import Carbon.HIToolbox
import IOKit.pwr_mgt
import SunmillCore
import SunmillDesk
import SwiftUI

/// Every screen black and the keyboard, mouse and trackpad ignored: to clean them, or to leave the Mac working overnight in a dark room.
/// A black picture still glows, so after a while without a touch the displays really sleep, and the Mac stays awake.
@Observable final class CleaningMode: NSObject {
  private(set) var isOn = false
  private(set) var presses = 0
  private(set) var showsHint = false
  @ObservationIgnored private var way = WayOut()
  @ObservationIgnored private var touched = Date.now
  @ObservationIgnored private var hasSlept = false
  @ObservationIgnored private var isStaged = false
  @ObservationIgnored private var tap: CFMachPort?
  @ObservationIgnored private var loop: CFRunLoopSource?
  @ObservationIgnored private var assertion: IOPMAssertionID = 0
  @ObservationIgnored private var sheets: [NSPanel] = []
  @ObservationIgnored private var pointer: CGPoint?
  @ObservationIgnored private var resting: Task<Void, Never>?
  @ObservationIgnored private let engine: DeskEngine
  @ObservationIgnored private let sleepDisplays: () -> Void

  init(engine: DeskEngine, sleepDisplays: @escaping () -> Void) {
    self.engine = engine; self.sleepDisplays = sleepDisplays
    super.init()
    // Delivered at once, because Sunmill is hardly ever the app in front.
    let far = DistributedNotificationCenter.default()
    far.addObserver(self, selector: #selector(locked), name: .init("com.apple.screenIsLocked"), object: nil, suspensionBehavior: .deliverImmediately)
    far.addObserver(self, selector: #selector(unlocked), name: .init("com.apple.screenIsUnlocked"), object: nil, suspensionBehavior: .deliverImmediately)
    NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(woke), name: NSWorkspace.screensDidWakeNotification, object: nil)
    NotificationCenter.default.addObserver(self, selector: #selector(screensChanged), name: NSApplication.didChangeScreenParametersNotification, object: nil)
  }

  /// Nil when it is on, otherwise what is in the way.
  func start() -> String? {
    if isOn, tap != nil { return nil }
    stop()
    guard engine.trial == nil else { return "Answer the question about the display first." }
    guard AXIsProcessTrusted() else {
      AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
      return "Cleaning Mode needs Accessibility access to switch the keyboard off. Allow it, then start again."
    }
    // While a password is typed macOS shows the keyboard to nobody, so ⌘ could not end this.
    guard !IsSecureEventInputEnabled() else { return "An app has a password field open. Leave that field, then start again." }
    guard listen() else { return "macOS did not let Sunmill switch the keyboard off." }
    IOPMAssertionCreateWithName(kIOPMAssertPreventUserIdleSystemSleep as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn), "Sunmill keeps the Mac working in Cleaning Mode" as CFString, &assertion)
    begin(); cover()
    pointer = CGEvent(source: nil)?.location
    // The pointer waits in a corner. It can't be hidden while another app is in front.
    let b = CGDisplayBounds(CGMainDisplayID()); CGAssociateMouseAndMouseCursorPosition(0); CGWarpMouseCursorPosition(CGPoint(x: b.maxX - 1, y: b.maxY - 1))
    return nil
  }
  func stop() {
    guard isOn else { return }
    isOn = false; resting?.cancel(); resting = nil
    release()
    if assertion != 0 { IOPMAssertionRelease(assertion); assertion = 0 }
  }
  private func begin() {
    way = WayOut(isDown: !isStaged && CGEventSource.flagsState(.combinedSessionState).contains(.maskCommand)); presses = 0; hasSlept = false; isOn = true; showsHint = false; touch()
  }
  /// Gives the screens, the pointer and the keyboard back.
  private func release() {
    if let tap { CGEvent.tapEnable(tap: tap, enable: false); CFMachPortInvalidate(tap) }
    if let loop { CFRunLoopRemoveSource(CFRunLoopGetMain(), loop, .commonModes) }
    tap = nil; loop = nil
    sheets.forEach { $0.orderOut(nil) }; sheets = []
    if let pointer { CGWarpMouseCursorPosition(pointer); CGAssociateMouseAndMouseCursorPosition(1) }
    pointer = nil
  }

  // MARK: What macOS says

  /// The lock screen needs the keyboard, and guards the Mac by itself. The Mac stays awake until someone unlocks it.
  @objc private func locked() { if isOn { resting?.cancel(); release() } }
  @objc private func unlocked() { stop() }
  @objc private func woke() { if isOn, tap != nil { showsHint = false; touch() } }
  @objc private func screensChanged() { if isOn, tap != nil, sheets.map(\.frame) != NSScreen.screens.map(\.frame) { cover() } }

  // MARK: Input

  /// On the main thread on purpose: if Sunmill hangs, macOS drops a listener that does not answer, and the keyboard works again.
  private func listen() -> Bool {
    // Keys, media keys, buttons, movement, scrolling, tablets and trackpad gestures.
    let mask = ([1, 2, 3, 4, 5, 6, 7, 10, 11, 12, 14, 18, 22, 23, 24, 25, 26, 27, 29, 30, 31, 32, 34, 37] as [UInt64]).reduce(CGEventMask(0)) { $0 | 1 << $1 }
    tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap, eventsOfInterest: mask, callback: { _, type, event, me in
      let mode = Unmanaged<CleaningMode>.fromOpaque(me!).takeUnretainedValue()
      let swallow = MainActor.assumeIsolated { () -> Bool in
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
          if AXIsProcessTrusted(), let t = mode.tap { CGEvent.tapEnable(tap: t, enable: true) } else { Task { mode.stop() } }
          return false
        }
        return mode.handle(type, event)
      }
      return swallow ? nil : Unmanaged.passUnretained(event)
    }, userInfo: Unmanaged.passUnretained(self).toOpaque())
    guard let tap else { return false }
    loop = CFMachPortCreateRunLoopSource(nil, tap, 0); CFRunLoopAddSource(CFRunLoopGetMain(), loop, .commonModes)
    CGEvent.tapEnable(tap: tap, enable: true)
    return true
  }

  /// True when nobody else may see this event. Ends the mode a moment later, never while macOS waits for the answer.
  func handle(_ type: CGEventType, _ e: CGEvent) -> Bool {
    guard isOn else { return false }
    switch type {
    case .flagsChanged:
      let done = way.modifiers(command: e.flags.contains(.maskCommand), others: !e.flags.isDisjoint(with: [.maskShift, .maskControl, .maskAlternate]), at: ProcessInfo.processInfo.systemUptime)
      if done { Task { stop() } }
    case .keyDown:
      if Self.isLocked { Task { locked() }; return false }
      // The key that brings every screen back works at any time, here too. It ends this mode by itself.
      if isRescue(e) { return false }
      way.otherKey()
    case .leftMouseDown: if IsSecureEventInputEnabled() { Task { stop() } }
    default: break
    }
    if presses != way.count { presses = way.count }
    touch()
    return true
  }
  private func isRescue(_ e: CGEvent) -> Bool {
    guard let s = SunmillApp.shared.prefs.shortcuts[.rescue] ?? nil, let n = NSEvent(cgEvent: e) else { return false }
    return Shortcut(n) == s
  }
  private static var isLocked: Bool { (CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] as? Bool == true }

  /// Shows the way out for a moment, and after a rest lets the displays sleep.
  private func touch() {
    touched = .now
    guard !showsHint else { return }
    showsHint = true; resting?.cancel()
    resting = Task {
      while case let left = 4 + touched.timeIntervalSinceNow, left > 0 { try? await Task.sleep(for: .seconds(left)); if Task.isCancelled { return } }
      showsHint = false
      if presses != 0 { way.otherKey(); presses = 0 }
      try? await Task.sleep(for: .seconds(WayOut.rest(hasSlept: hasSlept) - 4))
      guard !Task.isCancelled, isOn, !isStaged else { return }
      hasSlept = true; sleepDisplays()
    }
  }

  // MARK: Sheets

  private func cover() {
    let old = sheets
    sheets = NSScreen.screens.map { sheet($0.frame) }
    old.forEach { $0.orderOut(nil) }
    if old.isEmpty { NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [.announcement: "Cleaning Mode. Press Command five times to come back.", .priority: NSAccessibilityPriorityLevel.high.rawValue]) }
  }
  private func sheet(_ f: NSRect) -> NSPanel {
    let w = NSPanel(contentRect: f, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    w.isReleasedWhenClosed = false; w.isOpaque = true; w.backgroundColor = .black; w.hasShadow = false; w.hidesOnDeactivate = false; w.title = "Cleaning Mode"
    w.level = NSWindow.Level(rawValue: Int(CGShieldingWindowLevel())); w.sharingType = isStaged ? .readOnly : .none
    w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
    // Clicks never get this far while the keyboard is off. One that does means macOS took the permission away, so it ends the mode.
    let v = Sheet(rootView: WayOutView(mode: self)); v.sizingOptions = []; v.clicked = { [weak self] in self?.stop() }
    w.contentView = v; w.setFrame(f, display: true); w.orderFrontRegardless()
    return w
  }
  private final class Sheet: NSHostingView<WayOutView> {
    var clicked: () -> Void = {}
    override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }
    override func hitTest(_ p: NSPoint) -> NSView? { self }
    override func mouseDown(with e: NSEvent) { clicked() }
  }

  #if DEBUG
  /// One small sheet that leaves the real screens, keyboard and pointer alone.
  func stage() -> NSRect { isStaged = true; begin(); let f = NSRect(x: 300, y: 400, width: 720, height: 405); sheets = [sheet(f)]; return f }
  #endif
}

/// The only thing on the black screen, and only after a touch.
private struct WayOutView: View {
  let mode: CleaningMode
  var body: some View {
    VStack(spacing: 18) {
      Text("Press ⌘ five times to come back").font(.system(size: 22, weight: .medium))
      HStack(spacing: 10) { ForEach(0..<WayOut.presses, id: \.self) { i in Circle().fill(Color(white: i < mode.presses ? 0.85 : 0.22)).frame(width: 9, height: 9) } }
    }
    .foregroundStyle(Color(white: 0.7)).opacity(mode.showsHint ? 1 : 0).animation(.easeOut(duration: 0.3), value: mode.showsHint)
    .frame(maxWidth: .infinity, maxHeight: .infinity).background(.black).ignoresSafeArea()
    .accessibilityElement(children: .ignore).accessibilityLabel("Press Command five times to come back")
  }
}
