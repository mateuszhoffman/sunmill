import AppKit
import SunmillCore
import SunmillDesk
import SwiftUI

@Observable final class ShareState {
  enum Size: String, CaseIterable, Identifiable {
    case large = "Large text", normal = "Normal", roomy = "More room"
    var id: Self { self }
    var points: (Int, Int) { switch self { case .large: (1280, 720); case .normal: (1920, 1080); case .roomy: (2560, 1440) } }
  }
  var isOn = false
  var isStarting = false
  var isHolding = false
  var isInside = false
  var isAllowed = true
  var guards = false
  var covered = 0
  var size = Size.normal
  var problem: String?
}

/// A screen of its own for an audience, shown here as a window. Meeting apps list it like any other screen,
/// so it can be shared whole while notes and everything else stay on the real one.
final class SharedScreen: NSObject, NSWindowDelegate {
  let state = ShareState()
  private let engine: DeskEngine
  private var window: NSWindow?, picture: LivePicture?, feed: ScreenFeed?, cover: AudienceCover?
  private var fence: PointerFence?, monitors: [Any] = [], display: CGDirectDisplayID = 0
  private var pressed: [OtherWindows.Item] = [], liveBoxes: [CGRect] = [], heldBoxes: [CGRect] = []
  /// How long the last look for private details took.
  private(set) var lastRead: Duration?
  init(engine: DeskEngine) {
    self.engine = engine; super.init()
    state.guards = UserDefaults.standard.bool(forKey: "coverPrivate")
    state.size = UserDefaults.standard.string(forKey: "shareSize").flatMap(ShareState.Size.init) ?? .normal
  }
  static let barHeight: CGFloat = 52
  private var area: CGRect { CGDisplayBounds(display) }

  func toggle() { if state.isOn { stop() } else { Task { await start() } } }

  func start() async {
    guard !state.isOn, !state.isStarting else { window?.makeKeyAndOrderFront(nil); return }
    state.isStarting = true; defer { state.isStarting = false }
    let home = NSEvent.mouseLocation, (w, h) = state.size.points
    guard let id = await engine.startShared(width: w, height: h) else { return }
    display = id; state.isOn = true; state.problem = nil
    if window == nil { makeWindow(near: home) }
    fit(); NSApp.activate(); window?.makeKeyAndOrderFront(nil)
    watchPointer()
    await connect()
  }

  /// Shows the picture, once macOS allows it. The shared screen itself works either way.
  func connect() async {
    state.isAllowed = CGPreflightScreenCaptureAccess()
    #if DEBUG
    if UserDefaults.standard.bool(forKey: "noPicture") { state.isAllowed = false }
    #endif
    guard state.isAllowed, state.isOn else { return }
    await feed?.stop()
    let (w, h) = state.size.points, id = display
    let f = ScreenFeed(onFrame: { [weak self] in if self?.display == id { self?.picture?.show($0) } },
                       onCovers: { [weak self] in self?.found($0, $1) },
                       onEnd: { [weak self] t in if self?.display == id, self?.state.isOn == true { self?.state.problem = "The picture stopped: \(t)" } })
    feed = f
    // A new screen takes a moment to appear in the list macOS gives to apps that record screens.
    for i in 0..<20 {
      do { try await f.start(id, width: w * 2, height: h * 2); if state.guards { f.read(true) }; return }
      catch { if i == 19 { state.problem = error.localizedDescription }; try? await Task.sleep(for: .milliseconds(150)) }
    }
  }
  func askForPicture() { if !CGRequestScreenCaptureAccess() { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!) } }

  func stop() {
    guard state.isOn else { return }
    if state.isInside { leave(CGPoint(x: 0.5, y: 0.5)) }
    state.isOn = false; state.isHolding = false; state.covered = 0; liveBoxes = []; heldBoxes = []
    monitors.forEach(NSEvent.removeMonitor); monitors = []; fence = nil
    let f = feed; feed = nil; Task { await f?.stop() }
    cover?.close(); cover = nil; window?.orderOut(nil); picture?.show(nil)
    engine.stopShared(); display = 0
  }

  func setSize(_ s: ShareState.Size) {
    guard s != state.size else { return }
    state.size = s; UserDefaults.standard.set(s.rawValue, forKey: "shareSize")
    if state.isOn { let w = window; stop(); w?.orderFront(nil); Task { await start() } }
  }

  // MARK: What the audience sees

  /// Freezes the audience's picture, so things can be rearranged behind it.
  /// Holding needs the picture, and so does looking for private details.
  var canHold: Bool { state.isOn && state.isAllowed && feed != nil }
  func hold(_ on: Bool) {
    guard canHold, on != state.isHolding else { return }
    if !on { state.isHolding = false; cover?.still = nil; heldBoxes = []; dress(); return }
    feed?.still { [weak self] i, c in
      guard let self, let i, state.isOn else { return }
      heldBoxes = c.map(\.box); curtain().still = i; state.isHolding = true; dress()
    }
  }
  func guardPrivate(_ on: Bool) { state.guards = on; UserDefaults.standard.set(on, forKey: "coverPrivate"); feed?.read(on); dress() }

  private func found(_ c: [ScreenFeed.Cover], _ took: Duration) {
    guard state.isOn else { return }
    lastRead = took; liveBoxes = c.map(\.box); dress()
  }
  /// A held picture keeps the bars that belong to it, whatever the live screen does behind it.
  private func dress() {
    let boxes = SharedCovers.shown(live: liveBoxes, held: state.isHolding ? heldBoxes : nil, guards: state.guards)
    if state.covered != boxes.audience.count { state.covered = boxes.audience.count }
    if !boxes.audience.isEmpty || cover != nil { curtain().boxes = boxes.audience }
    picture?.boxes = boxes.owner; trimCover()
  }
  private func curtain() -> AudienceCover { if let cover { return cover }; let c = AudienceCover(display); cover = c; return c }
  private func trimCover() { if let c = cover, c.still == nil, c.boxes.isEmpty { c.close(); cover = nil } }

  // MARK: The pointer

  private func watchPointer() {
    fence = PointerFence(area: area)
    let moves: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .rightMouseDragged]
    let handle: (NSEvent) -> Void = { [weak self] e in MainActor.assumeIsolated { self?.pointer(e) } }
    monitors = [NSEvent.addGlobalMonitorForEvents(matching: moves.union([.leftMouseDown, .leftMouseUp]), handler: handle), NSEvent.addLocalMonitorForEvents(matching: moves) { handle($0); return $0 }].compactMap { $0 }
  }
  private func pointer(_ e: NSEvent) {
    guard state.isOn, var f = fence, let p = CGEvent(source: nil)?.location else { return }
    switch e.type {
    case .leftMouseDown: pressed = OtherWindows.list(outside: area)
    case .leftMouseUp: dropped(at: p); pressed = []
    default:
      let act = f.moved(to: p, delta: CGVector(dx: e.deltaX, dy: e.deltaY), dragging: e.type != .mouseMoved); fence = f
      switch act {
      case .none: break
      case .putBack(let q): Self.warp(q)
      case .leave(let part): leave(part)
      }
      if state.isInside != f.isInside { state.isInside = f.isInside; if f.isInside { window?.orderFrontRegardless() } }
    }
  }
  /// Clicking the picture takes the pointer to that very spot on the shared screen.
  fileprivate func enter(at part: CGPoint) {
    guard state.isOn else { return }
    fence?.enter(); state.isInside = true
    Self.warp(CGPoint(x: area.minX + part.x * area.width, y: area.minY + part.y * area.height))
  }
  private func leave(_ part: CGPoint) {
    state.isInside = false
    guard let v = picture, let w = window, w.isVisible, !w.isMiniaturized else { return }
    let r = w.convertToScreen(v.convert(v.bounds, to: nil)), top = (NSScreen.screens.first?.frame.maxY ?? 0)
    Self.warp(CGPoint(x: r.minX + part.x * r.width, y: top - r.maxY + part.y * r.height))
  }
  private static func warp(_ p: CGPoint) { CGWarpMouseCursorPosition(p); CGAssociateMouseAndMouseCursorPosition(1) }

  // MARK: Bringing windows

  func windows() -> [OtherWindows.Item] { OtherWindows.list(outside: area) }
  func bring(_ w: OtherWindows.Item) {
    guard OtherWindows.isAllowed else { OtherWindows.ask(); return }
    state.problem = OtherWindows.move(w, to: area) ? nil : "\(w.app) did not let Sunmill move that window. Drag it past the edge of your screen instead."
  }
  /// A window dropped on the picture lands on the shared screen.
  private func dropped(at p: CGPoint) {
    guard let v = picture, let w = window, w.isVisible, !area.contains(p) else { return }
    let r = w.convertToScreen(v.convert(v.bounds, to: nil)), top = (NSScreen.screens.first?.frame.maxY ?? 0)
    guard CGRect(x: r.minX, y: top - r.maxY, width: r.width, height: r.height).contains(p) else { return }
    let now = OtherWindows.list(outside: area)
    if let moved = now.first(where: { n in pressed.contains { $0.id == n.id && $0.frame.size == n.frame.size && $0.frame.origin != n.frame.origin } }) { bring(moved) }
  }

  // MARK: The window

  private func makeWindow(near p: NSPoint) {
    let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 960, height: 540 + Self.barHeight), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: true)
    w.title = "Shared Screen"; w.isReleasedWhenClosed = false; w.delegate = self; w.backgroundColor = NSColor(white: 0.09, alpha: 1); w.appearance = NSAppearance(named: .darkAqua)
    w.contentMinSize = NSSize(width: 620, height: 349 + Self.barHeight); w.collectionBehavior = [.fullScreenNone]
    // Kept out of recordings and of the list of windows other apps can share.
    w.sharingType = .none
    #if DEBUG
    if UserDefaults.standard.bool(forKey: "recordable") { w.sharingType = .readOnly }
    #endif
    let v = LivePicture { [weak self] in self?.enter(at: $0) }, bar = NSHostingView(rootView: ShareBar(share: self, state: state)), note = NSHostingView(rootView: SharePermission(share: self, state: state))
    bar.sizingOptions = []; note.sizingOptions = []
    let all = NSView(); for x in [v, bar, note] as [NSView] { x.translatesAutoresizingMaskIntoConstraints = false; all.addSubview(x) }
    NSLayoutConstraint.activate([v.topAnchor.constraint(equalTo: all.topAnchor), v.leadingAnchor.constraint(equalTo: all.leadingAnchor), v.trailingAnchor.constraint(equalTo: all.trailingAnchor), v.bottomAnchor.constraint(equalTo: bar.topAnchor),
      bar.leadingAnchor.constraint(equalTo: all.leadingAnchor), bar.trailingAnchor.constraint(equalTo: all.trailingAnchor), bar.bottomAnchor.constraint(equalTo: all.bottomAnchor), bar.heightAnchor.constraint(equalToConstant: Self.barHeight),
      note.topAnchor.constraint(equalTo: v.topAnchor), note.bottomAnchor.constraint(equalTo: v.bottomAnchor), note.leadingAnchor.constraint(equalTo: v.leadingAnchor), note.trailingAnchor.constraint(equalTo: v.trailingAnchor)])
    w.contentView = all; picture = v; window = w
    if let s = NSScreen.screens.first(where: { $0.frame.contains(p) && $0.displayID != display }) ?? NSScreen.screens.first {
      let f = s.visibleFrame; w.setFrameOrigin(NSPoint(x: f.midX - w.frame.width / 2, y: f.midY - w.frame.height / 2))
    }
  }
  private func fit() {
    guard let w = window else { return }
    let c = w.contentRect(forFrameRect: w.frame), h = c.width * 9 / 16 + Self.barHeight
    w.setFrame(w.frameRect(forContentRect: NSRect(x: c.minX, y: c.maxY - h, width: c.width, height: h)), display: true)
  }
  func windowWillResize(_ w: NSWindow, to s: NSSize) -> NSSize {
    let c = w.contentRect(forFrameRect: NSRect(origin: .zero, size: s))
    return w.frameRect(forContentRect: NSRect(x: 0, y: 0, width: c.width, height: (c.width * 9 / 16).rounded() + Self.barHeight)).size
  }
  func windowWillClose(_ n: Notification) { stop() }
  func windowDidBecomeKey(_ n: Notification) { if state.isOn, !state.isAllowed, CGPreflightScreenCaptureAccess() { Task { await connect() } } }
  var frame: NSRect? { window?.frame }
}

#if DEBUG
extension SharedScreen {
  /// The window with a drawn picture in it, for screenshots. No screen is made and nothing is recorded.
  func stage(_ s: IOSurface, covered: [CGRect]) { state.isOn = true; state.isAllowed = true; state.guards = true; state.covered = covered.count; makeWindow(near: .zero); fit(); window?.orderFrontRegardless(); picture?.show(s); picture?.boxes = covered }
  /// Moves the real pointer in, against the edges and out again, and says where it ended up. Puts it back afterwards.
  func exercisePointer() async {
    func at() -> CGPoint { CGEvent(source: nil)!.location }
    func push(_ dx: Double, _ dy: Double) { let e = CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: at(), mouseButton: .left)!; e.setDoubleValueField(.mouseEventDeltaX, value: dx); e.setDoubleValueField(.mouseEventDeltaY, value: dy); e.setIntegerValueField(.mouseEventDeltaX, value: Int64(dx)); e.setIntegerValueField(.mouseEventDeltaY, value: Int64(dy)); pointer(NSEvent(cgEvent: e)!) }
    func say(_ t: String) { print("POINTER \(t): \(at()) inside=\(state.isInside)"); fflush(stdout) }
    let home = at(), a = area; say("start, shared screen is \(a)")
    enter(at: CGPoint(x: 0.25, y: 0.5)); try? await Task.sleep(for: .milliseconds(150)); say("clicked the picture at 25%, 50%")
    Self.warp(CGPoint(x: a.minX + 1, y: a.midY)); push(-20, 0); try? await Task.sleep(for: .milliseconds(80)); say("one light push on the edge")
    for _ in 0..<12 where state.isInside { push(-30, 0) }
    try? await Task.sleep(for: .milliseconds(80)); say("kept pushing, window is \(window?.frame ?? .zero)")
    Self.warp(CGPoint(x: a.midX, y: a.midY)); push(3, 0); try? await Task.sleep(for: .milliseconds(80)); say("strayed onto it without clicking")
    Self.warp(home); say("home")
  }
}
#endif

/// The picture itself: the frame macOS made, handed straight to the GPU without a copy.
final class LivePicture: NSView {
  private let click: (CGPoint) -> Void, screen = CALayer(), marks = CAShapeLayer()
  private(set) var frames = 0
  var boxes: [CGRect] = [] { didSet { if boxes != oldValue { needsLayout = true } } }
  init(_ click: @escaping (CGPoint) -> Void) {
    self.click = click; super.init(frame: .zero); wantsLayer = true
    screen.contentsGravity = .resize; screen.minificationFilter = .trilinear; screen.backgroundColor = NSColor.black.cgColor
    marks.fillColor = NSColor(white: 0, alpha: 0.35).cgColor; marks.strokeColor = NSColor.white.cgColor; marks.lineWidth = 1.5; marks.lineDashPattern = [4, 3]
    layer!.addSublayer(screen); layer!.addSublayer(marks)
    setAccessibilityElement(true); setAccessibilityRole(.button); setAccessibilityLabel("Shared screen"); setAccessibilityHelp("Moves the pointer onto the shared screen")
  }
  required init?(coder: NSCoder) { nil }
  func show(_ s: IOSurface?) { frames += 1; CATransaction.begin(); CATransaction.setDisableActions(true); screen.contents = s; CATransaction.commit() }
  override var isFlipped: Bool { true }
  override func layout() {
    super.layout(); CATransaction.begin(); CATransaction.setDisableActions(true); screen.frame = bounds; marks.frame = bounds
    let p = CGMutablePath(); for b in boxes { p.addRect(CoverBox.inFlippedView(b, bounds.size).insetBy(dx: -2, dy: -2)) }
    marks.path = p; CATransaction.commit()
  }
  override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }
  override func mouseUp(with e: NSEvent) { let p = convert(e.locationInWindow, from: nil); if bounds.contains(p) { click(CGPoint(x: p.x / bounds.width, y: p.y / bounds.height)) } }
  override func accessibilityPerformPress() -> Bool { click(CGPoint(x: 0.5, y: 0.5)); return true }
  override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
}

/// Lies over the shared screen, for the audience only.
final class AudienceCover {
  private let window: NSPanel, picture = CALayer(), bars = CAShapeLayer(), size: CGSize
  var still: CGImage? { didSet { apply() } }
  var boxes: [CGRect] = [] { didSet { if boxes != oldValue { apply() } } }
  init(_ display: CGDirectDisplayID) {
    let f = NSScreen.screens.first { $0.displayID == display }?.frame ?? .zero; size = f.size
    window = NSPanel(contentRect: f, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    window.level = .screenSaver; window.isOpaque = false; window.backgroundColor = .clear; window.hasShadow = false; window.ignoresMouseEvents = true; window.isReleasedWhenClosed = false
    window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
    let v = NSView(frame: CGRect(origin: .zero, size: f.size)); v.wantsLayer = true
    picture.frame = v.bounds; bars.frame = v.bounds; bars.fillColor = NSColor(white: 0.1, alpha: 1).cgColor; v.layer!.addSublayer(picture); v.layer!.addSublayer(bars)
    window.contentView = v; window.setFrame(f, display: false); window.orderFrontRegardless()
  }
  private func apply() {
    CATransaction.begin(); CATransaction.setDisableActions(true)
    picture.contents = still; picture.isHidden = still == nil
    let p = CGMutablePath(); for b in boxes { p.addRoundedRect(in: CoverBox.inLayer(b, size).insetBy(dx: -6, dy: -4), cornerWidth: 4, cornerHeight: 4) }
    bars.path = p; CATransaction.commit(); CATransaction.flush()
  }
  func close() { window.orderOut(nil) }
}
