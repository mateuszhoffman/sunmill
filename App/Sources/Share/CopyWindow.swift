import AppKit
import SunmillCore
import ScreenCaptureKit
import UniformTypeIdentifiers

/// How a copied picture is shown. Remembered for each source.
struct CopyLook: Codable, Equatable {
  enum Fit: String, Codable, CaseIterable { case whole = "Show Everything", fill = "Fill the Window", stretch = "Stretch" }
  enum Tint: String, Codable, CaseIterable { case none = "As It Is", gray = "Black and White", invert = "Inverted", strong = "More Contrast" }
  var fit = Fit.whole, tint = Tint.none
  var flipsSide = false, flipsTop = false, turns = 0
  /// The part that is shown, from 0 to 1, measured from the bottom left.
  var crop = CGRect(x: 0, y: 0, width: 1, height: 1)
  var fps = 60, pointer = true, opacity = 1.0, staysOnTop = true, ignoresClicks = false
}

/// Live pictures of a display or of one window, each in a window of its own or filling another display.
@Observable final class CopyWindows: NSObject {
  enum Source { case display(CGDirectDisplayID, String), filter(SCContentFilter, String) }
  private(set) var list: [CopyWindow] = []
  @ObservationIgnored private var chooser: Chooser?
  var hasWindows: Bool { list.contains { $0.displayID == nil } }

  func isShowing(_ id: CGDirectDisplayID) -> Bool { list.contains { $0.displayID == id } }
  func show(_ s: Source, on target: CGDirectDisplayID?) {
    if case .display(let id, _) = s, let c = list.first(where: { $0.displayID == id }) { c.place(on: target); return }
    let c = CopyWindow(s) { [weak self] c in self?.list.removeAll { $0 === c } }
    list.append(c); c.place(on: target); c.begin()
  }
  func stop(_ id: CGDirectDisplayID) { list.filter { $0.displayID == id }.forEach { $0.stop() } }
  func stopAll() { list.forEach { $0.stop() } }
  /// Pictures that fill a display go back to a window, so nothing stays hidden behind them.
  func leaveFullScreen() { list.forEach { $0.place(on: nil) } }
  /// The system's own chooser. It gives access to the one window picked and needs no permission.
  func pick() { chooser = Chooser { [weak self] f, name in self?.show(.filter(f, name), on: nil) }; chooser?.present() }
}

private final class Chooser: NSObject, SCContentSharingPickerObserver {
  private let done: @MainActor (SCContentFilter, String) -> Void
  init(_ done: @escaping @MainActor (SCContentFilter, String) -> Void) { self.done = done }
  func present() {
    let p = SCContentSharingPicker.shared; var c = SCContentSharingPickerConfiguration(); c.allowedPickerModes = [.singleWindow, .singleApplication]
    p.defaultConfiguration = c; p.add(self); p.isActive = true; p.present()
  }
  private func end() { let p = SCContentSharingPicker.shared; p.remove(self); p.isActive = false }
  nonisolated func contentSharingPicker(_ p: SCContentSharingPicker, didUpdateWith f: SCContentFilter, for s: SCStream?) {
    nonisolated(unsafe) let f = f
    Task { @MainActor in
      let w = f.includedWindows.first
      done(f, [w?.owningApplication?.applicationName, w?.title].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ": ")); end()
    }
  }
  nonisolated func contentSharingPicker(_ p: SCContentSharingPicker, didCancelFor s: SCStream?) { Task { @MainActor in end() } }
  nonisolated func contentSharingPickerStartDidFailWithError(_ e: any Error) { Task { @MainActor in end() } }
}

final class CopyWindow: NSObject, NSWindowDelegate, NSMenuDelegate {
  let displayID: CGDirectDisplayID?
  /// Window titles can be private (an email subject, a document), so a window's settings are saved without its name.
  private let source: CopyWindows.Source, name: String, key: String, ended: (CopyWindow) -> Void
  private var window: NSWindow?, feed: ScreenFeed?, filter: ScreenFeed.Source?, target: CGDirectDisplayID?, resizing: Task<Void, Never>?
  private let view = CopyView()
  private var pixels = CGSize(width: 1920, height: 1080), isPaused = false, isOver = false, screens: NSObjectProtocol?
  private var look: CopyLook { didSet { if look != oldValue { applied(oldValue) } } }

  init(_ s: CopyWindows.Source, ended: @escaping (CopyWindow) -> Void) {
    source = s; self.ended = ended
    switch s { case .display(let id, let n): displayID = id; name = n; case .filter(_, let n): displayID = nil; name = n.isEmpty ? "Window" : n }
    key = displayID == nil ? "copy of a window" : "copy \(name)"
    look = UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(CopyLook.self, from: $0) } ?? CopyLook()
    super.init()
    view.look = look; view.cropped = { [weak self] r in self?.look.crop = r }; view.doubleClicked = { [weak self] in if self?.target != nil { self?.place(on: nil) } }
    let m = NSMenu(); m.delegate = self; view.menu = m; view.setAccessibilityLabel("Live picture of \(name)")
    screens = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.checkScreens() } }
  }
  private func checkScreens() {
    if let displayID, CGDisplayIsOnline(displayID) == 0 { stop(); return }
    if let target { place(on: NSScreen.screens.contains { $0.displayID == target } ? target : nil) }
  }

  // MARK: The picture

  func begin() {
    guard displayID == nil || CGPreflightScreenCaptureAccess() else { view.say("macOS needs Screen Recording access to show this picture. Nothing is recorded or saved.", "Allow…") { if !CGRequestScreenCaptureAccess() { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!) } }; return }
    view.say(nil)
    Task { [weak self] in
      guard let self else { return }
      do {
        let f: ScreenFeed.Source
        switch source { case .display(let id, _): f = try await ScreenFeed.source(id); case .filter(let x, _): f = ScreenFeed.Source(filter: x) }
        filter = f
        let k = CGFloat(f.filter.pointPixelScale), r = f.filter.contentRect; pixels = CGSize(width: max(r.width * k, 16), height: max(r.height * k, 16))
        view.shape = pixels; if target == nil { shapeWindow() }
        let s = ScreenFeed(onFrame: { [weak self] in self?.view.show($0) }, onCovers: { _, _ in }, onEnd: { [weak self] t in guard let self, !isOver, !isPaused else { return }; view.say("The picture stopped: \(t)", "Try Again") { self.begin() } })
        try await s.start(f, setup()); if isOver { await s.stop() } else { feed = s }
      } catch { view.say(error.localizedDescription, "Try Again") { [weak self] in self?.begin() } }
    }
  }
  /// Only as many pixels as the window can show.
  private func setup() -> ScreenFeed.Setup {
    let k = window?.backingScaleFactor ?? 2, b = view.bounds.size
    let room = max(b.width, b.height) * k / min(look.crop.width, look.crop.height), big = max(pixels.width, pixels.height), s = min(1, max(room, 320) / big)
    return ScreenFeed.Setup(width: Int(pixels.width * s / 2) * 2, height: Int(pixels.height * s / 2) * 2, fps: look.fps, pointer: look.pointer)
  }
  private func applied(_ old: CopyLook) {
    view.look = look
    window?.alphaValue = look.opacity; window?.ignoresMouseEvents = look.ignoresClicks && target == nil
    if target == nil { window?.level = look.staysOnTop ? .floating : .normal; if look.crop != old.crop || look.turns != old.turns || look.fit != old.fit { shapeWindow() } }
    if look.fps != old.fps || look.pointer != old.pointer || look.crop != old.crop { let c = setup(); Task { await feed?.change(c) } }
    if let d = try? JSONEncoder().encode(look) { UserDefaults.standard.set(d, forKey: key) }
  }

  // MARK: The window

  func place(on t: CGDirectDisplayID?) {
    if window != nil, t == target, t == nil { window?.makeKeyAndOrderFront(nil); return }
    let old = window; window = nil; target = t; old?.delegate = nil
    if let t, let s = NSScreen.screens.first(where: { $0.displayID == t }) {
      let w = FullWindow(contentRect: s.frame, styleMask: .borderless, backing: .buffered, defer: false); w.leave = { [weak self] in self?.place(on: nil) }
      w.level = NSWindow.Level(NSWindow.Level.mainMenu.rawValue + 1); w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]; w.backgroundColor = .black
      finish(w); w.setFrame(s.frame, display: true); w.orderFrontRegardless(); view.hint("Double-click to leave full screen")
    } else {
      target = nil
      let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 360), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
      w.title = name; w.level = look.staysOnTop ? .floating : .normal; w.collectionBehavior = [.fullScreenNone, .canJoinAllSpaces]; w.contentMinSize = NSSize(width: 200, height: 80); w.backgroundColor = .black
      let b = NSButton(image: NSImage(systemSymbolName: "ellipsis.circle", accessibilityDescription: "Picture options")!, target: self, action: #selector(options(_:))); b.isBordered = false; b.frame.size = NSSize(width: 34, height: 28)
      let a = NSTitlebarAccessoryViewController(); a.view = b; a.layoutAttribute = .trailing; w.addTitlebarAccessoryViewController(a)
      finish(w); w.alphaValue = look.opacity; w.ignoresMouseEvents = look.ignoresClicks
      w.center(); w.setFrameAutosaveName(key); shapeWindow(); w.makeKeyAndOrderFront(nil)
    }
    old?.orderOut(nil); let c = setup(); Task { await feed?.change(c) }
  }
  private func finish(_ w: NSWindow) { w.isReleasedWhenClosed = false; view.removeFromSuperview(); w.contentView = view; w.delegate = self; window = w }
  /// Keeps the window in the shape of the picture, so there are no bars.
  private func shapeWindow() {
    guard let w = window, target == nil else { return }
    let s = view.shown
    guard look.fit == .whole else { w.contentResizeIncrements = NSSize(width: 1, height: 1); return }
    w.contentAspectRatio = s
    let c = w.contentRect(forFrameRect: w.frame), room = (w.screen ?? NSScreen.main)?.visibleFrame.height ?? 900
    let width = min(c.width, room * 0.8 * s.width / s.height), h = width * s.height / s.width
    w.setFrame(w.frameRect(forContentRect: NSRect(x: c.minX, y: c.maxY - h, width: width, height: h)), display: true)
  }
  func windowDidResize(_ n: Notification) {
    resizing?.cancel(); resizing = Task { try? await Task.sleep(for: .milliseconds(250)); if !Task.isCancelled { let c = setup(); await feed?.change(c) } }
  }
  func windowWillClose(_ n: Notification) { stop() }
  func windowDidBecomeKey(_ n: Notification) { if feed == nil, displayID != nil, CGPreflightScreenCaptureAccess(), filter == nil { begin() } }
  /// A picture nobody can see costs nothing.
  func windowDidChangeOcclusionState(_ n: Notification) {
    guard let w = window, let filter else { return }
    let seen = w.occlusionState.contains(.visible)
    if !seen, !isPaused, let f = feed { isPaused = true; feed = nil; Task { await f.stop() } }
    else if seen, isPaused { isPaused = false; Task { [weak self] in guard let self else { return }; let s = ScreenFeed(onFrame: { [weak self] in self?.view.show($0) }, onCovers: { _, _ in }, onEnd: { _ in }); do { try await s.start(filter, setup()); feed = s } catch { begin() } } }
  }
  func stop() {
    guard !isOver else { return }
    isOver = true; let f = feed; feed = nil; Task { await f?.stop() }
    if let screens { NotificationCenter.default.removeObserver(screens) }
    window?.delegate = nil; window?.orderOut(nil); window = nil; ended(self)
  }

  // MARK: Options

  @objc private func options(_ b: NSButton) { let m = NSMenu(); menuNeedsUpdate(m); m.popUp(positioning: nil, at: NSPoint(x: 0, y: b.bounds.minY - 4), in: b) }
  func menuNeedsUpdate(_ m: NSMenu) {
    m.removeAllItems()
    func add(_ t: String, _ on: Bool = false, to m: NSMenu, _ act: @escaping () -> Void) { let c = Choice(act), i = NSMenuItem(title: t, action: #selector(Choice.go), keyEquivalent: ""); i.target = c; i.representedObject = c; i.state = on ? .on : .off; m.addItem(i) }
    func sub(_ t: String, _ fill: (NSMenu) -> Void) { let i = NSMenuItem(title: t, action: nil, keyEquivalent: ""), s = NSMenu(); fill(s); i.submenu = s; m.addItem(i) }
    if target != nil { add("Leave Full Screen", to: m) { [weak self] in self?.place(on: nil) } }
    let others = NSScreen.screens.filter { $0.displayID != displayID && $0.displayID != target }
    if !others.isEmpty { sub("Full Screen On") { s in for o in others { add(o.localizedName, to: s) { [weak self] in self?.place(on: o.displayID) } } } }
    m.addItem(.separator())
    sub("Fit") { s in for f in CopyLook.Fit.allCases { add(f.rawValue, look.fit == f, to: s) { [weak self] in self?.look.fit = f } } }
    add("Show Only a Part…", to: m) { [weak self] in self?.view.startCropping() }
    if look.crop != CopyLook().crop { add("Show the Whole Picture", to: m) { [weak self] in self?.look.crop = CopyLook().crop } }
    sub("Turn") { s in for i in 0..<4 { add(i == 0 ? "Standard" : "\(i * 90)°", look.turns == i, to: s) { [weak self] in self?.look.turns = i } } }
    add("Mirror Left to Right (Teleprompter)", look.flipsSide, to: m) { [weak self] in self?.look.flipsSide.toggle() }
    add("Mirror Top to Bottom", look.flipsTop, to: m) { [weak self] in self?.look.flipsTop.toggle() }
    sub("Color") { s in for t in CopyLook.Tint.allCases { add(t.rawValue, look.tint == t, to: s) { [weak self] in self?.look.tint = t } } }
    m.addItem(.separator())
    sub("Pictures per Second") { s in for f in [60, 30, 15, 5] { add("\(f)", look.fps == f, to: s) { [weak self] in self?.look.fps = f } } }
    add("Show the Pointer", look.pointer, to: m) { [weak self] in self?.look.pointer.toggle() }
    if target == nil {
      sub("Opacity") { s in for o in [1, 0.85, 0.7, 0.5, 0.3] { add("\(Int(o * 100)) %", look.opacity == o, to: s) { [weak self] in self?.look.opacity = o } } }
      add("Keep on Top", look.staysOnTop, to: m) { [weak self] in self?.look.staysOnTop.toggle() }
    }
    m.addItem(.separator())
    add("Copy Picture", to: m) { [weak self] in self?.feed?.still { i, _ in if let i { NSPasteboard.general.clearContents(); NSPasteboard.general.writeObjects([NSImage(cgImage: i, size: .zero)]) } } }
    add("Save Picture…", to: m) { [weak self] in self?.save() }
    m.addItem(.separator())
    add("Stop", to: m) { [weak self] in self?.stop() }
  }
  private func save() {
    feed?.still { [name] i, _ in
      guard let i, let d = NSBitmapImageRep(cgImage: i).representation(using: .png, properties: [:]) else { return }
      let p = NSSavePanel(); p.allowedContentTypes = [.png]; p.nameFieldStringValue = name.replacingOccurrences(of: "/", with: "-") + ".png"; p.level = .modalPanel
      if p.runModal() == .OK, let u = p.url { do { try d.write(to: u) } catch { NSAlert(error: error).runModal() } }
    }
  }
  var frame: NSRect? { window?.frame }
  var report: String { "\(view.frames) frames, window \(window?.frame.size ?? .zero), source \(pixels)" }
}

private final class FullWindow: NSWindow {
  var leave: () -> Void = {}
  override var canBecomeKey: Bool { true }
  override func cancelOperation(_ s: Any?) { leave() }
}
/// What a menu item does. The item holds on to it, because a target alone is not kept alive.
private final class Choice: NSObject {
  private let act: () -> Void
  init(_ act: @escaping () -> Void) { self.act = act }
  @objc func go() { act() }
}

/// Draws the frames macOS made, turned, flipped and cropped by the GPU.
final class CopyView: NSView {
  private let picture = CALayer(), marquee = CAShapeLayer(), note = NSStackView(), text = NSTextField(wrappingLabelWithString: ""), button = NSButton(title: "", target: nil, action: nil)
  private var act: () -> Void = {}, from: CGPoint?, isCropping = false
  var cropped: (CGRect) -> Void = { _ in }, doubleClicked: () -> Void = {}
  var look = CopyLook() { didSet { needsLayout = true } }
  /// The size of the whole source, in pixels.
  var shape = CGSize(width: 16, height: 9) { didSet { needsLayout = true } }
  /// The shape of what is shown, after cropping and turning.
  var shown: CGSize { let s = CGSize(width: shape.width * look.crop.width, height: shape.height * look.crop.height); return look.turns % 2 == 0 ? s : CGSize(width: s.height, height: s.width) }

  init() {
    super.init(frame: .zero); wantsLayer = true; layerUsesCoreImageFilters = true; layer!.backgroundColor = .black; layer!.masksToBounds = true
    picture.contentsGravity = .resize; picture.minificationFilter = .trilinear; layer!.addSublayer(picture)
    marquee.fillColor = NSColor(white: 1, alpha: 0.15).cgColor; marquee.strokeColor = .white; marquee.lineWidth = 1.5; marquee.lineDashPattern = [5, 4]; layer!.addSublayer(marquee)
    text.textColor = .white; text.font = .systemFont(ofSize: 13, weight: .medium); text.alignment = .center; text.preferredMaxLayoutWidth = 320; button.target = self; button.action = #selector(pressed); button.bezelStyle = .push
    note.orientation = .vertical; note.spacing = 12; note.setViews([text, button], in: .center); note.isHidden = true; note.translatesAutoresizingMaskIntoConstraints = false; addSubview(note)
    NSLayoutConstraint.activate([note.centerXAnchor.constraint(equalTo: centerXAnchor), note.centerYAnchor.constraint(equalTo: centerYAnchor), note.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor, constant: -24)])
    setAccessibilityElement(true); setAccessibilityRole(.image)
  }
  required init?(coder: NSCoder) { nil }
  @objc private func pressed() { act() }

  private(set) var frames = 0
  func show(_ s: IOSurface) { frames += 1; CATransaction.begin(); CATransaction.setDisableActions(true); picture.contents = s; CATransaction.commit() }
  func say(_ t: String?, _ b: String? = nil, _ act: @escaping () -> Void = {}) { note.isHidden = t == nil; text.stringValue = t ?? ""; button.isHidden = b == nil; button.title = b ?? ""; self.act = act }
  func hint(_ t: String) { say(t); Task { try? await Task.sleep(for: .seconds(3)); if text.stringValue == t { say(nil) } } }

  override func layout() {
    super.layout()
    CATransaction.begin(); CATransaction.setDisableActions(true)
    let s = shown, b = bounds.size
    let kx = b.width / max(s.width, 1), ky = b.height / max(s.height, 1), k = look.fit == .fill ? max(kx, ky) : min(kx, ky)
    var size = look.fit == .stretch ? b : CGSize(width: s.width * k, height: s.height * k)
    if look.turns % 2 == 1 { size = CGSize(width: size.height, height: size.width) }
    picture.setAffineTransform(.identity); picture.contentsRect = look.crop
    picture.bounds = CGRect(origin: .zero, size: size); picture.position = CGPoint(x: b.width / 2, y: b.height / 2)
    picture.setAffineTransform(CGAffineTransform(scaleX: look.flipsSide ? -1 : 1, y: look.flipsTop ? -1 : 1).rotated(by: -CGFloat(look.turns) * .pi / 2))
    picture.filters = switch look.tint {
    case .none: nil
    case .gray: [CIFilter(name: "CIPhotoEffectMono")!]
    case .invert: [CIFilter(name: "CIColorInvert")!]
    case .strong: [CIFilter(name: "CIColorControls", parameters: ["inputContrast": 1.5])!]
    }
    CATransaction.commit()
  }

  // MARK: Choosing a part

  func startCropping() { isCropping = true; hint("Drag over the part to show. Esc cancels."); window?.makeKeyAndOrderFront(nil); window?.makeFirstResponder(self); window?.invalidateCursorRects(for: self) }
  private func endCropping() { isCropping = false; from = nil; marquee.path = nil; window?.invalidateCursorRects(for: self) }
  override var acceptsFirstResponder: Bool { true }
  override func resetCursorRects() { if isCropping { addCursorRect(bounds, cursor: .crosshair) } }
  override func cancelOperation(_ s: Any?) { if isCropping { endCropping(); say(nil) } else { window?.cancelOperation(s) } }
  override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }
  override func mouseDown(with e: NSEvent) {
    if isCropping { from = convert(e.locationInWindow, from: nil); say(nil) } else if e.clickCount == 2 { doubleClicked() } else { window?.performDrag(with: e) }
  }
  private func box(_ e: NSEvent) -> CGRect? { from.map { f in let p = convert(e.locationInWindow, from: nil); return CGRect(x: min(f.x, p.x), y: min(f.y, p.y), width: abs(f.x - p.x), height: abs(f.y - p.y)).intersection(bounds) } }
  override func mouseDragged(with e: NSEvent) { if let b = box(e) { CATransaction.begin(); CATransaction.setDisableActions(true); marquee.path = CGPath(rect: b, transform: nil); CATransaction.commit() } }
  override func mouseUp(with e: NSEvent) {
    guard isCropping, let b = box(e) else { return }
    endCropping(); if b.width > 12, b.height > 12 { cropped(part(b)) }
  }
  /// From a box in this view to a part of the source, whichever way the picture is turned.
  func part(_ b: CGRect) -> CGRect {
    let r = picture.convert(b, from: layer).intersection(picture.bounds), s = picture.bounds.size, c = look.crop
    guard !r.isNull, s.width > 0, s.height > 0 else { return c }
    return CGRect(x: c.minX + r.minX / s.width * c.width, y: c.minY + r.minY / s.height * c.height, width: r.width / s.width * c.width, height: r.height / s.height * c.height)
  }
}
