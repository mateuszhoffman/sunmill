import SunmillCore
import SunmillDesk
import SunmillHardware
import SwiftUI

/// The displays side by side, each with a fader for its light and one for its sound. Tied together, one fader carries them all.
struct Console: View {
  let engine: DeskEngine
  @Bindable var ui: PanelState
  let prefs: Preferences
  var focus: FocusState<String?>.Binding
  static let gap: CGFloat = 14, height: CGFloat = 208

  static func column(_ n: Int) -> CGFloat { n < 3 ? 161 : n == 3 ? 124 : n == 4 ? 108 : 100 }
  static func width(_ n: Int) -> CGFloat { max(Look.width, CGFloat(n) * column(n) + CGFloat(max(n - 1, 0)) * gap + 2 * Look.pad) }
  private var count: Int { engine.screens.count + engine.switchedOff.count }

  var body: some View {
    let draft = ui.drafts.first.flatMap { d in engine.screens.first { $0.id == d.key }.map { ($0, d.value) } }
    ZStack(alignment: .bottom) {
      VStack(spacing: 0) {
        if engine.linked.count > 1 { tie.padding(.bottom, 8) }
        HStack(alignment: .top, spacing: Self.gap) {
          ForEach(engine.screens) { s in Channel(engine: engine, ui: ui, prefs: prefs, screen: s, showsSound: count < 4, isPicked: s.id == (ui.picked.flatMap { p in engine.screens.contains { $0.id == p } ? p : nil } ?? engine.screens.first(where: \.live.isMain)?.id) && count > 1 && !ui.showsTools, focus: focus) }
          ForEach(engine.switchedOff) { o in off(o) }
        }
      }
      .padding(.horizontal, Look.pad).opacity(draft == nil ? 1 : 0).accessibilityHidden(draft != nil)
      if let draft { SizeSheet(screen: draft.0, choice: draft.1, here: engine.screens.first { $0.drawID == ui.here }).padding(.horizontal, Look.pad).padding(.bottom, 12).transition(.opacity) }
    }
    .animation(.linear(duration: 0.12), value: draft == nil)
  }

  /// The line over the faders says whether they move as one.
  private var tie: some View {
    HStack(spacing: 0) {
      Bracket(isLeading: true).stroke(Look.ink.opacity(prefs.together ? 0.75 : 0.2), style: StrokeStyle(lineWidth: 1.5, dash: prefs.together ? [] : [3, 3]))
      Button { prefs.together.toggle() } label: {
        HStack(spacing: 6) {
          Image(systemName: prefs.together ? "link" : "personalhotspot.slash").font(.system(size: 11, weight: .semibold))
          Text(prefs.together ? "Moving together" : "One at a time").font(.system(size: 12, weight: .medium))
        }.padding(.horizontal, 10).frame(height: 24).background(Capsule().fill(Look.ink.opacity(0.09))).contentShape(.capsule)
      }
      .buttonStyle(.plain).fixedSize().accessibilityLabel("Move displays together").accessibilityValue(prefs.together ? "On" : "Off")
      .help(prefs.together ? "Every display follows the one you move, in proportion. Hold Option to move only one." : "Each display moves on its own. Hold Option to move all of them.")
      Bracket(isLeading: false).stroke(Look.ink.opacity(prefs.together ? 0.75 : 0.2), style: StrokeStyle(lineWidth: 1.5, dash: prefs.together ? [] : [3, 3]))
    }
    .frame(height: 24).padding(.leading, half(engine.screens.first)).padding(.trailing, Self.column(count) - half(engine.screens.last) + CGFloat(engine.switchedOff.count) * (Self.column(count) + Self.gap))
    .opacity(ui.grip == nil || prefs.together ? 1 : 0.25)
  }

  /// From the edge of a column to the middle of its light.
  private func half(_ s: Screen?) -> CGFloat { (Self.column(count) - (count < 4 && s?.volume != nil && !prefs.hiddenItems.contains(PanelItem.volume.rawValue) ? 48 : 0)) / 2 }

  private func off(_ o: DeskEngine.SwitchedOff) -> some View {
    VStack(spacing: 0) {
      Button { Task { await engine.reconnect(o.id) } } label: {
        VStack(spacing: 8) { Image(systemName: "power").font(.system(size: 18, weight: .medium)); Text("Turn on").font(.system(size: 12, weight: .medium)) }
          .frame(maxWidth: .infinity).frame(height: Self.height).background(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Look.ink.opacity(0.3), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))).contentShape(.rect)
      }.buttonStyle(.plain).accessibilityLabel("Turn on \(o.title)")
      VStack(spacing: 1) { Text(o.title).font(.system(size: 13, weight: .semibold)).lineLimit(1); Text("Off").font(.system(size: 11)).quiet() }.frame(height: 48)
    }
  }
}

private nonisolated struct Bracket: Shape {
  var isLeading: Bool
  func path(in r: CGRect) -> Path {
    var p = Path(); let x = isLeading ? r.minX : r.maxX, end = isLeading ? r.maxX : r.minX, side: CGFloat = isLeading ? 1 : -1
    p.move(to: CGPoint(x: x + side, y: r.maxY + 4)); p.addLine(to: CGPoint(x: x + side, y: r.midY)); p.addLine(to: CGPoint(x: end, y: r.midY)); return p
  }
}

/// One display on the console.
private struct Channel: View {
  let engine: DeskEngine
  @Bindable var ui: PanelState
  let prefs: Preferences
  let screen: Screen
  var showsSound: Bool, isPicked: Bool
  var focus: FocusState<String?>.Binding
  @State private var over = false
  @State private var pointing: Task<Void, Never>?
  private var s: Screen { screen }

  var body: some View {
    VStack(spacing: 0) {
      HStack(spacing: 6) {
        light
        if showsSound, !prefs.hiddenItems.contains(PanelItem.volume.rawValue), let v = s.volume { sound(v) }
      }.frame(height: Console.height)
      Button { ui.pick(s.id) } label: {
        VStack(spacing: 1) {
          Text(s.title).font(.system(size: showsSound ? 13 : 12, weight: .semibold)).lineLimit(1).truncationMode(.middle).minimumScaleFactor(0.88)
          Text(facts).font(.system(size: 11)).monospacedDigit().lineLimit(1).quiet()
        }
        .frame(maxWidth: .infinity).frame(height: 48).contentShape(.rect)
        .background { if isPicked { UnevenRoundedRectangle(topLeadingRadius: 9, topTrailingRadius: 9).fill(Look.shelf).padding(.horizontal, -7).padding(.top, 5) } else if engine.screens.count > 1 { UnevenRoundedRectangle(topLeadingRadius: 9, topTrailingRadius: 9).fill(Look.ink.opacity(over ? 0.06 : 0.025)).padding(.horizontal, -7).padding(.top, 5) } }
      }
      .buttonStyle(.plain).accessibilityLabel("Controls for \(s.title)").accessibilityAddTraits(isPicked ? .isSelected : [])
      .onHover { on in
        over = on; pointing?.cancel()
        // Resting on a name lights up the edge of the display it belongs to.
        if on, engine.screens.count > 1 { pointing = Task { try? await Task.sleep(for: .milliseconds(300)); if !Task.isCancelled { SunmillApp.shared.edge.show(on: s.drawID) } } } else { SunmillApp.shared.edge.hide() }
      }
      .onDisappear { pointing?.cancel(); SunmillApp.shared.edge.hide() }
    }
    .accessibilityElement(children: .contain).accessibilityLabel(s.title)
  }
  private var facts: String {
    if let c = s.complaint { return c }
    let hz = "\(s.live.size.refresh.formatted(.number.precision(.fractionLength(0...2)))) Hz"
    return s.isBlack ? "Blacked out" : s.live.copies != nil ? "Mirroring" : s.live.isVirtual ? "Virtual" : s.live.isMain && engine.screens.count > 1 ? "Main, \(hz)" : hz
  }
  private var light: some View {
    let b = s.canBoost, g = engine.extras(s.id).picture.gains
    return Fader(id: "\(s.id) light", title: "\(s.title) brightness", icon: s.light < 0 ? "moon.fill" : "sun.max.fill", value: Look.level(s.light), spoken: Look.spoken(s.light), position: LightScale.position(s.light, boost: b),
                 // The fader is the color this display's white has right now.
                 fill: Color(red: 0.985 * g.red, green: 0.975 * g.green, blue: 0.95 * g.blue).opacity(s.light < 0 ? 0.55 : 1),
                 zero: LightScale.position(0, boost: b), full: b ? LightScale.position(1, boost: true) : nil, isLarge: true, isTight: !showsSound, ui: ui, focus: focus) { p in
      let was = s.light, l = LightScale.level(at: p, boost: b)
      if prefs.together != NSEvent.modifierFlags.contains(.option) { engine.setTogether(s, l) } else { engine.setLight(s, l) }
      if (was < 0) != (s.light < 0) { Haptic.edge() }
    }
    .opacity(ui.grip == nil || ui.grip == "\(s.id) light" || ui.grip?.hasSuffix("light") == true && prefs.together ? 1 : 0.25)
    .help(s.lightSource == .software ? "This display reports no brightness control, so Sunmill darkens the picture" : "Its own backlight. Below the line, Sunmill darkens the picture further")
  }
  /// Starts at the same line as the light beside it, so equal numbers stand equally high.
  private func sound(_ v: Double) -> some View {
    let low = LightScale.position(0); return
    Fader(id: "\(s.id) volume", title: "\(s.title) volume", icon: s.muted || v == 0 ? "speaker.slash.fill" : "speaker.wave.2.fill", value: "\(Int((v * 100).rounded()))", spoken: "\(Int((v * 100).rounded())) percent", position: low + v * (1 - low), fill: Look.sound, onFill: Look.onWell, zero: low, ui: ui, focus: focus) { engine.setVolume(s, max(0, ($0 - low) / (1 - low))) }
      .frame(width: 42).opacity(ui.grip == nil || ui.grip == "\(s.id) volume" ? 1 : 0.25)
  }
}

/// A tall well that fills from the bottom. Its number rides on the surface and changes color as the light passes over it.
struct Fader: View {
  var id: String, title: String, icon: String, value: String, spoken: String
  var position: Double
  var fill: Color, onFill = Look.onLight
  /// Where the backlight ends and software begins, and where ordinary white ends.
  var zero: Double?, full: Double?
  var isLarge = false, isTight = false
  @Bindable var ui: PanelState
  var focus: FocusState<String?>.Binding
  var set: (Double) -> Void
  @State private var start: Double?
  @Environment(\.settle) private var settle

  var body: some View {
    GeometryReader { g in
      Pool(position: ui.risen ? position : 0, value: value, icon: icon, fill: fill, onFill: onFill, zero: zero, full: full, size: isLarge ? (isTight ? 30 : 44) : 15)
        .animation(ui.grip == id ? nil : settle, value: position)
        .contentShape(.rect)
        .gesture(DragGesture(minimumDistance: 0).onChanged { d in
          let h = max(g.size.height, 1)
          if start == nil { ui.grip = id; set(min(max(1 - d.startLocation.y / h, 0), 1)); start = 1 - d.startLocation.y / h }
          guard d.translation != .zero else { return }
          set(min(max(start! - d.translation.height / h, 0), 1))
        }.onEnded { _ in start = nil; ui.grip = nil })
    }
    .ring(focus.wrappedValue == id, radius: 7, gap: 2)
    .focusable(interactions: .edit).focused(focus, equals: id).focusEffectDisabled()
    .onKeyPress(keys: [.upArrow, .downArrow, .leftArrow, .rightArrow], phases: [.down, .repeat]) { k in
      let up = k.key == .upArrow || k.key == .rightArrow, step = k.modifiers.contains(.shift) ? 0.01 : 0.05
      set(min(max(position + (up ? step : -step), 0), 1)); return .handled
    }
    .spokenSlider(title, position, step: 0.05, says: spoken) { set($0) }
  }

}

/// The well itself: a level of light, its number on the surface, and a scale of tenths.
struct Pool: View, Animatable {
    var position: Double
    var value: String, icon: String
    var fill = Look.light, onFill = Look.onLight
    var zero: Double?, full: Double?
    var size: CGFloat
    @Environment(\.colorSchemeContrast) private var contrast
    var animatableData: Double { get { position } set { position = newValue } }

    var body: some View {
      GeometryReader { g in
        let w = g.size.width, h = g.size.height, top = h * (1 - min(max(position, 0), 1))
        ZStack(alignment: .top) {
          Look.deep
          face(w, h, top).foregroundStyle(Look.onWell)
          ZStack(alignment: .top) { fill; face(w, h, top).foregroundStyle(onFill) }
            .frame(width: w, height: h).frame(width: w, height: h - top, alignment: .bottom).clipped().frame(width: w, height: h, alignment: .bottom)
        }
      }
      .clipShape(.rect(cornerRadius: 7, style: .continuous))
      .overlay { RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(contrast == .increased ? Look.ink : .white.opacity(0.13), lineWidth: 1) }
    }
    private func face(_ w: CGFloat, _ h: CGFloat, _ top: CGFloat) -> some View {
      ZStack(alignment: .topLeading) {
        // Tenths, so two displays can be compared by eye.
        if let zero, size < 20 { Rectangle().frame(width: w, height: 1).opacity(0.3).offset(y: h * (1 - zero)) }
        if let zero, size > 20 {
          let one = full ?? 1
          ForEach(1..<10) { i in Rectangle().frame(width: i == 5 ? 11 : 6, height: 1).opacity(0.38).offset(x: 0, y: h * (1 - (zero + (one - zero) * Double(i) / 10))) }
          Rectangle().frame(width: w, height: 1).opacity(0.38).offset(y: h * (1 - zero))
          if let full { Rectangle().frame(width: w, height: 1).opacity(0.38).offset(y: h * (1 - full)) }
        }
        Text(value).font(.system(size: size, weight: .semibold).width(size > 20 ? .compressed : .standard)).monospacedDigit().lineLimit(1).fixedSize()
          .frame(width: w).offset(y: min(top + (size > 20 ? 5 : 8), h - size * 1.2 - 28))
        Image(systemName: icon).font(.system(size: 12, weight: .semibold)).frame(width: w, height: 18).offset(y: h - 25)
      }.frame(width: w, height: h, alignment: .topLeading)
    }
}

/// While a size is being chosen: what text looks like now and what it will look like, both at life size.
private struct SizeSheet: View {
  let screen: Screen, choice: SizeChoice
  let here: Screen?
  var body: some View {
    let perMM = here.map { Double($0.live.size.width) / $0.live.panel.widthMM } ?? 4.3
    HStack(alignment: .top, spacing: Console.gap) {
      sample("Now", screen.currentChoice, perMM, quiet: true)
      sample("New", choice, perMM, quiet: false)
    }.frame(height: Console.height + 68)
  }
  private func sample(_ t: String, _ c: SizeChoice, _ perMM: Double, quiet: Bool) -> some View {
    let pt = max(5, c.textMM * perMM)
    return VStack(alignment: .leading, spacing: 6) {
      Text(t).font(.system(size: 11)).opacity(0.75)
      VStack(alignment: .leading, spacing: pt * 0.55) {
        Text("Tuesday").font(.system(size: pt * 1.7, weight: .bold))
        Text("Lunch at half past twelve, by the river. Bring the blue notebook and the keys to the boat.").font(.system(size: pt)).lineSpacing(pt * 0.2)
        Text("Ferry times, last updated 08:40").font(.system(size: pt * 0.85)).opacity(0.75)
      }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).clipped()
      VStack(alignment: .leading, spacing: 1) {
        Text("\(String(c.spec.width)) × \(String(c.spec.height))").font(.system(size: 13, weight: .semibold)).monospacedDigit()
        Text(note(c)).font(.system(size: 11)).opacity(0.75).lineLimit(1)
      }
    }
    .padding(12).frame(maxWidth: .infinity, maxHeight: .infinity)
    .foregroundStyle(quiet ? Look.onWell : Look.onLight)
    .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(quiet ? Look.deep : Look.light))
    .accessibilityElement(children: .combine)
  }
  private func note(_ c: SizeChoice) -> String {
    let sharp = switch c.text { case .exact: "Pixel for pixel"; case .even: "Perfectly sharp"; case .resampled: "Slightly soft"; case .stretched: "Blurry" }
    return c.losesRefresh ? "\(sharp), \(Int(c.spec.refresh.rounded())) Hz" : sharp
  }
}
