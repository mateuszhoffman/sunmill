import AppKit
import SunmillCore
import SunmillDesk
import SwiftUI

/// The Seam: one band of light across two real screens, running through the gap between them.
/// Drag until the join disappears, and the two are matched. Done once bright and once dim, it gives both ends of the curve.
@Observable final class SeamModel {
  enum Step { case bright, dim, proof }
  let still: Screen, moving: Screen
  let engine: DeskEngine
  var step = Step.bright
  /// Sideways nudge of the band in millimetres, for desks where the screens are not quite where macOS thinks.
  var nudge = 0.0
  var isShown = false
  init(engine: DeskEngine, still: Screen, moving: Screen) { self.engine = engine; self.still = still; self.moving = moving }
  var level: Double { step == .bright ? 0.75 : 0.2 }

  /// Where the band sits on one display, in that window's own points, top-left origin.
  func band(on s: Screen) -> CGRect {
    let map = engine.map
    guard let me = map.frames[s.id], let other = map.frames[s.id == still.id ? moving.id : still.id] else { return .zero }
    let k = s.live.bounds.width / s.live.panel.widthMM, w = s.live.bounds.width, h = s.live.bounds.height
    let stacked = other.minY >= me.maxY - 1 || other.maxY <= me.minY + 1
    if stacked {
      let lo = max(me.minX, other.minX), hi = min(me.maxX, other.maxX), wide = min(90, (hi - lo) * 0.5)
      let x = ((lo + hi) / 2 + (s.id == still.id ? nudge : -nudge) / 2 - me.minX - wide / 2) * k, long = min(130 * k, h * 0.8)
      return CGRect(x: x, y: other.minY >= me.maxY - 1 ? h - long : 0, width: wide * k, height: long)
    }
    let lo = max(me.minY, other.minY), hi = min(me.maxY, other.maxY), wide = min(90, (hi - lo) * 0.5)
    let y = ((lo + hi) / 2 + (s.id == still.id ? nudge : -nudge) / 2 - me.minY - wide / 2) * k, long = min(200 * k, w * 0.4)
    return CGRect(x: other.minX >= me.maxX - 1 ? w - long : 0, y: y, width: long, height: wide * k)
  }
}

final class SeamController {
  private let model: SeamModel, engine: DeskEngine, done: () -> Void
  private var windows: [KeyPanel] = []
  private let before: [(Screen, Double)], beforeLevel: Double
  private var bright: (Double, Double)?
  private var proof: Task<Void, Never>?

  init(engine: DeskEngine, _ a: Screen, _ b: Screen, done: @escaping () -> Void) {
    let big = a.live.panel.widthMM * a.live.panel.heightMM >= b.live.panel.widthMM * b.live.panel.heightMM ? a : b
    model = SeamModel(engine: engine, still: big, moving: big.id == a.id ? b : a)
    self.engine = engine; self.done = done; before = engine.screens.map { ($0, $0.light) }; beforeLevel = engine.level
    for s in [model.moving, model.still] {
      guard let ns = NSScreen.screens.first(where: { $0.displayID == s.drawID }) else { continue }
      let w = KeyPanel(contentRect: ns.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
      w.level = .screenSaver; w.isOpaque = true; w.backgroundColor = .black; w.isReleasedWhenClosed = false; w.title = "Match by eye"
      w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
      w.contentView = NSHostingView(rootView: SeamView(model: model, screen: s, next: { [weak self] in self?.next() }, cancel: { [weak self] in self?.cancel() }))
      w.onCancel = { [weak self] in self?.cancel() }
      w.setFrame(ns.frame, display: true); w.makeKeyAndOrderFront(nil); windows.append(w)
    }
    enter(.bright); model.isShown = true
  }

  private func enter(_ s: SeamModel.Step) {
    model.step = s
    let l = model.level, c = engine.desk?.curves
    engine.showLight(model.still, c?[model.still.id]?.display(atDesk: l) ?? l); engine.showLight(model.moving, c?[model.moving.id]?.display(atDesk: l) ?? l)
  }

  func press() { next() }
  private func next() {
    switch model.step {
    case .bright: bright = (model.level, model.moving.light); enter(.dim)
    case .dim:
      if let b = bright { engine.clearMatch(model.moving); engine.match(model.moving, desk: b.0, display: b.1); engine.match(model.moving, desk: model.level, display: model.moving.light) }
      model.step = .proof; prove()
    case .proof: finish()
    }
  }

  /// The payoff: both screens rise together as one light, then settle where the desk was.
  private func prove() {
    let still = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, end = min(max(beforeLevel, -1), 1)
    proof = Task {
      if !still {
        let start = Date(), span = 2.6
        while !Task.isCancelled {
          let t = Date().timeIntervalSince(start) / span; if t >= 1 { break }
          let up = 0.2 + 0.75 * (0.5 - 0.5 * cos(min(t / 0.62, 1) * .pi)), l = t < 0.62 ? up : up + (end - 0.95) * (0.5 - 0.5 * cos((t - 0.62) / 0.38 * .pi))
          engine.setDesk(l, byHand: false); try? await Task.sleep(for: .milliseconds(16))
        }
      }
      guard !Task.isCancelled else { return }
      engine.setDesk(end + 0.001, byHand: false); engine.setDesk(end, byHand: false)
      try? await Task.sleep(for: .milliseconds(900)); if !Task.isCancelled { finish() }
    }
  }
  private func cancel() {
    if model.step == .proof { finish(); return }
    for (s, l) in before { engine.showLight(s, l) }
    close()
  }
  private func finish() { proof?.cancel(); engine.setDesk(beforeLevel + 0.001, byHand: false); engine.setDesk(beforeLevel, byHand: false); close() }
  private func close() { windows.forEach { $0.orderOut(nil) }; windows = []; done() }
}

struct SeamView: View {
  let model: SeamModel
  let screen: Screen
  var next: () -> Void, cancel: () -> Void
  @State private var from: Double?
  @State private var dragging = false
  @FocusState private var focused: Bool
  @Environment(\.accessibilityReduceMotion) private var still

  private var leads: Bool { screen.id == model.still.id }

  var body: some View {
    GeometryReader { g in
      let r = model.band(on: screen), proof = model.step == .proof
      ZStack(alignment: .topLeading) {
        Color(white: 0.045)
        Rectangle().fill(Look.light)
          .frame(width: proof ? g.size.width : r.width, height: proof ? g.size.height : r.height).offset(x: proof ? 0 : r.minX, y: proof ? 0 : r.minY)
          .animation(still ? .linear(duration: 0.15) : .spring(duration: 0.7, bounce: 0), value: proof)
          .gesture(DragGesture().onChanged { v in
            if from == nil { from = model.nudge }
            let k = screen.live.bounds.width / screen.live.panel.widthMM, d = r.height > r.width || r.minY > 0 || r.maxY >= g.size.height ? v.translation.width : v.translation.height
            model.nudge = from! + d / k * 2 * (leads ? 1 : -1)
          }.onEnded { _ in from = nil })
          .accessibilityHidden(true)
        if leads { controls.position(x: g.size.width / 2, y: place(r, g.size)).opacity(proof ? 0 : 1).animation(.linear(duration: 0.15), value: proof) }
        if proof, leads { Text("One light.").font(.system(size: 44, weight: .semibold)).foregroundStyle(Look.onLight).position(x: g.size.width / 2, y: g.size.height / 2).transition(.opacity) }
      }
    }
    .ignoresSafeArea()
    .focusable(interactions: .edit).focused($focused).focusEffectDisabled().onAppear { focused = true }
    .onKeyPress(keys: [.leftArrow, .rightArrow, .return], phases: [.down, .repeat]) { k in
      if k.key == .return { if k.phase == .down { next() } } else if model.step != .proof { nudge(k.key == .rightArrow ? 1 : -1) }
      return .handled
    }
  }
  private func place(_ r: CGRect, _ s: CGSize) -> CGFloat { r.minY > s.height * 0.4 ? s.height * 0.36 : r.minY < 1 && r.height < s.height * 0.6 ? s.height * 0.64 : s.height * 0.8 }
  private func nudge(_ d: Double) { model.engine.showLight(model.moving, min(max(model.moving.light + d / 100, 0), 1)) }

  private var controls: some View {
    VStack(alignment: .leading, spacing: 16) {
      VStack(alignment: .leading, spacing: 5) {
        Text("Drag until the join disappears").font(.system(size: 22, weight: .semibold))
        Text(model.step == .bright ? "Look at the band where the two screens meet. First, in bright light." : "Once more, in low light.").font(.system(size: 14, weight: .medium)).foregroundStyle(.white.opacity(0.8))
      }
      GeometryReader { g in
        Well(position: model.moving.light, radius: 12) {
          HStack { Text(model.moving.title).font(.system(size: 13, weight: .semibold)); Spacer(); Text(Look.level(model.moving.light)).font(Look.number(20)) }.padding(.horizontal, 14)
        }
        .modifier(LevelDrag(width: g.size.width * 2, jumps: false, position: { model.moving.light }, set: { model.engine.showLight(model.moving, $0) }, isDragging: $dragging))
      }
      .frame(height: 46)
      .spokenSlider("\(model.moving.title) light", model.moving.light, step: 0.01, says: Look.spoken(model.moving.light)) { model.engine.showLight(model.moving, $0) }
      HStack {
        Text("\(model.step == .bright ? 1 : 2) of 2").font(.system(size: 13, weight: .medium).monospacedDigit()).foregroundStyle(.white.opacity(0.8))
        Spacer()
        Button(action: cancel) { Text("Cancel").frame(width: 90, height: 34).background(Capsule().fill(.white.opacity(0.14))).contentShape(.capsule) }
        Button(action: next) { Text(model.step == .bright ? "It's gone" : "Done").foregroundStyle(Look.onLight).frame(width: 110, height: 34).background(Capsule().fill(Look.light)).contentShape(.capsule) }
      }.buttonStyle(.plain).font(.system(size: 13, weight: .semibold))
      Text("Not lined up? Drag the band itself.").font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.75))
    }
    .foregroundStyle(.white).padding(24).frame(width: 460).background(Color(white: 0.13), in: .rect(cornerRadius: 22, style: .continuous))
  }
}

/// Asks which identical screen is which, on the screens themselves.
final class IdentifyWindows {
  private var windows: [KeyPanel] = []
  private let done: () -> Void
  init(engine: DeskEngine, done: @escaping () -> Void) {
    self.done = done
    let twins = engine.screens.filter { $0.certainty == .needsHelp }
    for (i, s) in twins.enumerated() {
      guard let ns = NSScreen.screens.first(where: { $0.displayID == s.drawID }) else { continue }
      let w = KeyPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
      w.level = .screenSaver; w.isOpaque = false; w.backgroundColor = .clear; w.isReleasedWhenClosed = false; w.title = "Which screen is this?"
      w.onCancel = { [weak self] in self?.close() }
      let remembered = engine.desk?.state.displays[s.id]
      let h = FloatingGlass(IdentifyView(title: s.title, spot: spot(of: s, among: twins, engine), light: remembered?.light, count: twins.count) { [weak self] swap in self?.close(); Task { await engine.settleTwins(swap: swap) } }, radius: 24)
      w.contentView = h
      let size = h.host.fittingSize; w.setFrame(NSRect(x: ns.frame.midX - size.width / 2, y: ns.frame.midY - size.height / 2, width: size.width, height: size.height).insetBy(dx: -36, dy: -36), display: true)
      if i == 0 { w.makeKeyAndOrderFront(nil) } else { w.orderFrontRegardless() }
      windows.append(w)
    }
  }
  private func spot(of s: Screen, among t: [Screen], _ e: DeskEngine) -> String {
    let x = t.compactMap { e.desk?.state.displays[$0.id]?.origin.x }, me = e.desk?.state.displays[s.id]?.origin.x
    guard let me, x.count == t.count, Set(x).count == x.count else { return "one of the pair" }
    return me == x.min() ? "the left one" : me == x.max() ? "the right one" : "a middle one"
  }
  private func close() { windows.forEach { $0.orderOut(nil) }; windows = []; done() }
}

struct IdentifyView: View {
  var title: String, spot: String, light: Double?, count: Int
  var answer: (Bool) -> Void
  var body: some View {
    VStack(spacing: 14) {
      VStack(spacing: 4) {
        Text("Is this \(spot)?").font(.system(size: 24, weight: .semibold))
        Text("Two identical screens came back on different connectors.").font(.system(size: 13, weight: .medium)).quiet()
      }
      HStack(spacing: 8) {
        if count == 2 { Button { answer(true) } label: { Text("No, swap them").frame(width: 140, height: 34).background(Capsule().fill(.primary.opacity(0.1))).contentShape(.capsule) } }
        Button { answer(false) } label: { Text("Yes").foregroundStyle(Look.ground).frame(width: 140, height: 34).background(Capsule().fill(.primary)).contentShape(.capsule) }.keyboardShortcut(.defaultAction)
      }.buttonStyle(.plain).font(.system(size: 13, weight: .semibold))
    }.padding(24).surface(24)
  }
}
