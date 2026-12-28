import AppKit
import SunmillCore
import SunmillDesk
import SunmillHardware
import os
import SwiftUI

@Observable final class PanelState {
  /// The display whose controls are on the shelf.
  var picked: UUID?
  /// Whether the shelf shows every control or only the usual ones.
  var showsAll = false
  /// The fader in hand. Everything else steps back while it moves.
  var grip: String?
  /// False for a moment when the menu opens, so the light can come up.
  var risen = true
  var showsTools = false
  /// Sizes being considered, before anything is applied.
  var drafts: [UUID: SizeChoice] = [:]
  var openImage: UUID?
  var isNamingScene = false
  /// Focus is only drawn once someone moves with the keyboard.
  var usesKeys = false
  /// Which display the panel is on, so life-size samples know how big a point is here.
  var here: CGDirectDisplayID = 0
  /// Asks the panel to put keyboard focus back on the first slider.
  var focusTick = 0
  /// How tall the list is, and how tall it may be on this screen.
  var contentHeight: CGFloat = 400
  var room: CGFloat = 700
  func startShort() { showsAll = false; openImage = nil; showsTools = false; grip = nil }
  func pick(_ id: UUID) { picked = id; showsTools = false; openImage = nil; drafts = [:] }
}

final class KeyPanel: NSPanel {
  override var canBecomeKey: Bool { true }
  override var canBecomeMain: Bool { false }
  var onCancel: (() -> Void)?
  var onKey: (() -> Void)?, onPointer: ((NSPoint) -> Void)?
  override func sendEvent(_ e: NSEvent) {
    if e.type == .keyDown { onKey?() } else if e.type == .leftMouseDown { onPointer?(e.locationInWindow) }
    super.sendEvent(e)
  }
  override func cancelOperation(_ sender: Any?) { onCancel?() }
}

/// Owns the menu bar item and the panel beneath it.
final class PanelController: NSObject {
  private let engine: DeskEngine, ui: PanelState
  private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
  let window: KeyPanel
  private let floating: FloatingGlass<PanelView>
  private var outside: Any?, inside: Any?, barScroll: Any?
  private(set) var isOpen = false
  static let signposts = OSSignposter(subsystem: "io.github.mateuszhoffman.sunmill", category: "panel")
  private(set) var lastOpen: Duration?

  init(engine: DeskEngine, ui: PanelState, prefs: Preferences) {
    self.engine = engine; self.ui = ui
    window = KeyPanel(contentRect: NSRect(x: 0, y: 0, width: Look.width, height: 540), styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView], backing: .buffered, defer: false)
    var shut: () -> Void = {}
    floating = FloatingGlass(PanelView(engine: engine, ui: ui, prefs: prefs, close: { shut() }), radius: 20)
    super.init()
    shut = { [weak self] in self?.close() }
    window.level = .popUpMenu; window.isOpaque = false; window.backgroundColor = .clear; window.hasShadow = false
    window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
    window.isReleasedWhenClosed = false; window.hidesOnDeactivate = false; window.animationBehavior = .none
    window.title = "Sunmill"; window.setAccessibilityLabel("Sunmill")
    window.onCancel = { [weak self] in self?.close() }
    window.onKey = { [ui] in if !ui.usesKeys { ui.usesKeys = true } }
    window.onPointer = { [weak self, ui] at in
      if let self, !floating.body.contains(floating.convert(at, from: nil)) { close() }
      if ui.usesKeys { ui.usesKeys = false }
    }

    window.contentView = floating

    if let b = item.button {
      b.image = Glyph.menuBar(); b.toolTip = "Sunmill"; b.setAccessibilityLabel("Sunmill")
    }
    // macOS 27 tells the app when to show its window, so highlighting, keyboard navigation and overflow all behave.
    if #available(macOS 27.0, *) { item.expandedInterfaceDelegate = self }
    else { item.button?.target = self; item.button?.action = #selector(clicked); item.button?.sendAction(on: .leftMouseDown) }
    whenever({ [ui] in ui.contentHeight }) { [weak self] _ in if self?.isOpen == true { self?.place(); self?.window.displayIfNeeded() } }
    barScroll = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] e in self?.scrolled(e) ?? e }
    NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: window, queue: .main) { _ in
      MainActor.assumeIsolated { let me = SunmillApp.shared.panel; if me?.isOpen == true, NSApp.keyWindow == nil, me?.keepsOpen == false { me?.close() } }
    }
  }
  /// Set while something else takes focus on purpose (screenshots).
  var keepsOpen = false

  /// Lays the panel out once at launch, so the first click only has to show it.
  func prepare() {
    window.contentView?.layoutSubtreeIfNeeded(); place(); window.displayIfNeeded()
  }

  @objc private func clicked() { toggle() }
  func toggle() { isOpen ? close() : open() }

  func open(at t0: ContinuousClock.Instant = .now) {
    guard !isOpen else { return }
    let sign = Self.signposts.beginInterval("open")
    isOpen = true; ui.usesKeys = false; ui.drafts = [:]; ui.isNamingScene = false; ui.startShort(); ui.risen = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion; SunmillApp.shared.mac.refresh()
    floating.host.layoutSubtreeIfNeeded(); place()
    // Pictures and checks open the menu too. Those must not catch what someone is typing.
    window.becomesKeyOnlyIfNeeded = keepsOpen
    if keepsOpen { window.orderFrontRegardless() } else { window.makeKeyAndOrderFront(nil) }
    window.displayIfNeeded()
    ui.focusTick += 1
    CATransaction.flush()
    if !ui.risen { withAnimation(.spring(duration: 0.42, bounce: 0)) { ui.risen = true } }
    lastOpen = ContinuousClock.now - t0
    Self.signposts.endInterval("open", sign)
    if #unavailable(macOS 27.0) { item.button?.highlight(true) }
    outside = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in MainActor.assumeIsolated { if self?.keepsOpen == false { self?.close() } } }
    Task { await engine.recheckMonitors() }
  }

  func close() {
    guard isOpen else { return }
    isOpen = false; window.orderOut(nil); ui.startShort(); SunmillApp.shared.edge.hide(); engine.noticeRead()
    [outside, inside].compactMap { $0 }.forEach(NSEvent.removeMonitor); outside = nil; inside = nil
    if #available(macOS 27.0, *) { item.expandedInterfaceSession?.cancel() } else { item.button?.highlight(false) }
  }

  var itemFrame: NSRect? { item.button?.window?.frame }
  func place() {
    // Menu bar managers can hide the item, and then it has no place of its own. The pointer or the corner stands in.
    let shown = item.button?.window.map { w in w.convertToScreen(item.button!.convert(item.button!.bounds, to: nil)) }.flatMap { r in r.height > 4 && NSScreen.screens.contains { $0.frame.intersects(r) } && r.midY > 40 ? r : nil }
    let mouse = NSEvent.mouseLocation
    let screen = NSScreen.screens.first { shown.map($0.frame.intersects) ?? $0.frame.contains(mouse) } ?? NSScreen.main ?? NSScreen.screens.first
    guard let screen, case let v = screen.visibleFrame else { return } // no display at all, for a moment while one is unplugged
    let middle = shown?.midX ?? (mouse.y >= v.maxY ? mouse.x : v.maxX)
    // Header, scenes and footer take about this much. The list gets the rest and scrolls when it needs more.
    let room = (min(shown?.minY ?? v.maxY, v.maxY) - 6 - v.minY - 8 - 150).rounded()
    if ui.room != room { ui.room = room; floating.host.layoutSubtreeIfNeeded() }
    let size = floating.host.fittingSize
    let x = min(max(middle - size.width / 2, v.minX + 8), v.maxX - size.width - 8)
    let top = min(shown?.minY ?? v.maxY, v.maxY) - 6
    window.setFrame(FloatingGlass<PanelView>.frame(for: NSRect(x: x.rounded(), y: (top - size.height).rounded(), width: size.width, height: size.height)), display: false)
    ui.here = screen.displayID
  }

  /// Scrolling over the menu bar mark moves the whole desk without opening anything.
  private func scrolled(_ e: NSEvent) -> NSEvent? {
    guard e.window === item.button?.window else { return e }
    let step = (e.isDirectionInvertedFromDevice ? -1 : 1) * e.scrollingDeltaY + (e.isDirectionInvertedFromDevice ? 1 : -1) * e.scrollingDeltaX
    guard step != 0 else { return e }
    let b = engine.screens.contains(where: \.canBoost), by = Double(step) * (e.hasPreciseScrollingDeltas ? 1 / 420 : 1 / 40)
    engine.setDesk(LightScale.level(at: LightScale.position(engine.level, boost: b) + by, boost: b))
    if !isOpen { SunmillApp.shared.hud.show() }
    return nil
  }
}

@available(macOS 27.0, *) extension PanelController: NSStatusItemExpandedInterfaceDelegate {
  func statusItem(_ statusItem: NSStatusItem, didBegin session: NSStatusItemExpandedInterfaceSession) { open() }
  func statusItemDidEndExpandedInterfaceSession(_ statusItem: NSStatusItem, animated: Bool) { close() }
}
