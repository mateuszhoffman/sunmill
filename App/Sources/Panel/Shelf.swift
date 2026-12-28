import SunmillCore
import SunmillDesk
import SunmillHardware
import SwiftUI

/// The controls of the display picked on the console: its text size, then everything else as a sheet of facts that can be changed.
struct Shelf: View {
  let engine: DeskEngine
  @Bindable var ui: PanelState
  let prefs: Preferences
  let screen: Screen
  var focus: FocusState<String?>.Binding
  var close: () -> Void
  @State private var colorModes: [ColorMode] = []
  private var s: Screen { screen }
  private func shows(_ i: PanelItem) -> Bool { !prefs.hiddenItems.contains(i.rawValue) }
  private var real: [Screen] { engine.screens.filter { !$0.live.isVirtual } }

  var body: some View {
    VStack(spacing: 0) {
      if ui.openImage == s.id { image } else {
        VStack(spacing: 2) {
          if let c = s.complaint { Label(c, systemImage: "exclamationmark.triangle.fill").font(.system(size: 12, weight: .medium)).frame(maxWidth: .infinity, alignment: .leading).frame(height: 26) }
          if shows(.size), s.choices.count > 1 { sizeBar }
          if engine.screens.count + engine.switchedOff.count > 3, shows(.volume), let v = s.volume { Bar(id: "\(s.id) volume", title: "Volume", value: "\(Int((v * 100).rounded()))", position: v, focus: focus) { engine.setVolume(s, $0) } }
          if shows(.contrast), let v = s.dials[.contrast] { dial(.contrast, v) }
        }.padding(.horizontal, Look.pad).padding(.top, 8).padding(.bottom, 6)
        sheet
      }
    }
    .frame(maxWidth: .infinity).background(Look.shelf).disabled(engine.trial != nil)
    .onAppear { colorModes = engine.colorModes(s) }.onChange(of: s.live) { colorModes = engine.colorModes(s) }
    .accessibilityElement(children: .contain).accessibilityLabel("Controls for \(s.title)")
  }

  // MARK: Size

  @ViewBuilder private var sizeBar: some View {
    let all = s.choices, now = ui.drafts[s.id] ?? s.currentChoice, i = all.firstIndex { $0.id == now.id } ?? 0
    Bar(id: "\(s.id) size", title: "Text size", value: "\(String(now.spec.width)) × \(String(now.spec.height))", position: Double(i) / Double(all.count - 1), step: 1 / Double(all.count - 1), focus: focus, ended: { apply() }) { p in
      let c = all[Int((p * Double(all.count - 1)).rounded())]; if c.id != now.id { ui.drafts = [s.id: c]; Haptic.edge() }
    }
    .onKeyPress(.return) { apply(); return .handled }.disabled(s.live.copies != nil)
  }
  private func apply() {
    guard let d = ui.drafts[s.id] else { return }
    ui.drafts = [:]
    if d.id != s.currentChoice.id { close(); Task { await engine.tryOut(d, on: s) } }
  }
  private func dial(_ c: MonitorLink.Control, _ v: Double) -> some View {
    Bar(id: "\(s.id) \(c.title)", title: c.title, value: "\(Int((v * 100).rounded()))", position: v, focus: focus) { engine.setDial(s, c, $0) }
  }

  // MARK: The sheet

  /// The usual ones first. The rest wait behind More.
  private static let order: [PanelItem] = [.refresh, .input, .image, .position, .black, .mirror, .profile, .window, .mode, .colorMode, .preset, .hdr, .rotation, .main]
  private var sheet: some View {
    let columns = engine.screens.count + engine.switchedOff.count > 4 ? 4 : 3, room = columns * 2
    let items = Self.order.filter { shows($0) && has($0) }, all = items.count + (canDisconnect ? 1 : 0), short = all > room && !ui.showsAll
    let few = short ? Array(items.prefix(room - 1)) : items, used = short ? room : all, blanks = (columns - used % columns) % columns
    return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: columns), spacing: 0) {
      ForEach(Array(few.enumerated()), id: \.element) { i, item in cell(item).modifier(Ruled(i: i, columns: columns)) }
      if short { ActionRow(title: "More", value: "\(all - few.count) controls", opens: true) { ui.showsAll = true }.modifier(Ruled(i: few.count, columns: columns)) }
      else if canDisconnect { SwitchRow(title: "Connected", isOn: true, isLoud: false) { _ in disconnect() }.help("Switch this display off without unplugging it").modifier(Ruled(i: few.count, columns: columns)) }
      ForEach(0..<blanks, id: \.self) { i in Color.clear.frame(height: 48).modifier(Ruled(i: used + i, columns: columns)).accessibilityHidden(true) }
    }
  }

  private var virtualID: UUID? { s.live.isVirtual ? engine.library.virtualScreens.first { $0.isOn && $0.name == s.live.fingerprint.name }?.id : nil }
  private var canDisconnect: Bool { s.live.isVirtual ? virtualID != nil : real.count > 1 }
  private func disconnect() { Task { if let v = virtualID { await engine.setVirtual(v, on: false) } else { await engine.setConnected(s, false) } } }

  private func has(_ i: PanelItem) -> Bool {
    switch i {
    case .size, .contrast, .volume: false
    case .refresh: engine.refreshRates(s).count > 1
    case .input: s.inputs.count > 1
    case .image, .black: !s.live.isVirtual
    case .preset: s.colorPresets.count > 1 && s.colorPreset != nil
    case .colorMode: colorModes.count > 1
    case .hdr: s.live.hdrSupported == true
    case .rotation: !s.live.isVirtual && s.live.mirrorOf == nil
    case .position: engine.screens.count > 1
    case .mirror: engine.screens.count > 1 && !s.live.isVirtual
    case .main: engine.screens.count > 1 && !s.live.isMain
    case .mode, .profile, .window: true
    }
  }
  @ViewBuilder private func cell(_ i: PanelItem) -> some View {
    switch i {
    case .size, .contrast, .volume: EmptyView()
    case .mode: modeRow
    case .refresh: refreshRow
    case .input: inputRow
    case .image: let p = engine.extras(s.id).picture; ActionRow(title: "Image", value: p.isNeutral ? "Neutral" : "Adjusted", opens: true) { ui.openImage = s.id }.accessibilityHint("Opens the image controls")
    case .preset: MenuRow(title: "Color preset", value: s.colorPreset.map(MonitorLink.presetName) ?? "Unknown") { ForEach(s.colorPresets, id: \.self) { v in Pick(MonitorLink.presetName(v), v == s.colorPreset) { engine.setColorPreset(s, v) } } }
    case .profile: profileRow
    case .colorMode: MenuRow(title: "Color mode", value: colorModes.first(where: \.isCurrent)?.name ?? "Automatic") { ForEach(colorModes) { m in Pick(m.name, m.isCurrent) { close(); Task { await engine.setColorMode(s, m) } } } }
    case .hdr: SwitchRow(title: "HDR", isOn: s.live.hdrOn == true) { on in close(); Task { await engine.setHDR(s, on) } }
    case .rotation: MenuRow(title: "Rotation", value: s.live.rotation == 0 ? "Standard" : "\(s.live.rotation)°") { ForEach([0, 90, 180, 270], id: \.self) { d in Pick(d == 0 ? "Standard" : "\(d)°", d == s.live.rotation) { close(); Task { await engine.rotate(s, d) } } } }
    case .position: positionRow
    case .mirror: mirrorRow
    case .window: windowRow
    case .main: ActionRow(title: "Main display", value: "Make main") { close(); Task { await engine.makeMain(s) } }
    case .black: SwitchRow(title: "Black out", isOn: s.isBlack) { engine.setBlack(s, $0) }
    }
  }

  private var modeRow: some View {
    let z = s.live.size, all = engine.allModes(s)
    return MenuRow(title: "Display mode", value: z.viaVirtual ? "Full size, sharp" : z.isSharp ? "Sharp" : "Standard") {
      Section("Sharp") { ForEach(all.filter(\.isSharp), id: \.self) { m in mode(m, z) } }
      Section("Standard") { ForEach(all.filter { !$0.isSharp }.prefix(24), id: \.self) { m in mode(m, z) } }
    }
  }
  private func mode(_ m: SizeSpec, _ now: SizeSpec) -> some View {
    Pick("\(String(m.width)) × \(String(m.height))", !now.viaVirtual && m.width == now.width && m.height == now.height && m.pixelWidth == now.pixelWidth) { close(); Task { await engine.setMode(s, m) } }
  }
  private var refreshRow: some View {
    let rates = engine.refreshRates(s), now = s.live.size.refresh
    return MenuRow(title: "Refresh rate", value: "\(now.formatted(.number.precision(.fractionLength(0...2)))) Hz") {
      ForEach(rates, id: \.self) { r in Pick("\(r.formatted(.number.precision(.fractionLength(0...2)))) Hz", abs(r - now) < 0.02) { close(); Task { await engine.setRefresh(s, r) } } }
    }
  }
  private var inputRow: some View {
    let now = s.inputs.first { $0.code == s.input }
    return MenuRow(title: "Input", value: now.map { engine.inputName(s, $0) } ?? "Unknown") {
      Section((prefs.shortcuts[.rescue] ?? nil).map { "Shows another computer. \($0.label) brings this one back" } ?? "Shows another computer") {
        ForEach(engine.shownInputs(s)) { i in Pick(engine.inputName(s, i), i.code == s.input) { engine.setInput(s, i.code) } }
      }
    }
  }
  private var positionRow: some View {
    MenuRow(title: "Position", value: place) {
      ForEach(engine.screens.filter { $0.id != s.id }) { o in Section(o.title) { ForEach(Side.allCases, id: \.self) { side in Button("\(side.rawValue) \(o.title)") { Task { await engine.place(s, side, of: o) } } } } }
      Divider()
      if !s.live.isMain { Button("Make This the Main Display") { close(); Task { await engine.makeMain(s) } } }
      Button("Arrange by Dragging…") { SunmillApp.shared.showSettings(.arrange) }
    }.disabled(engine.isCopying)
  }
  /// Where it sits next to its nearest neighbour, in words.
  private var place: String {
    let r = s.live.bounds
    guard let o = engine.screens.filter({ $0.id != s.id }).min(by: { hypot($0.live.bounds.midX - r.midX, $0.live.bounds.midY - r.midY) < hypot($1.live.bounds.midX - r.midX, $1.live.bounds.midY - r.midY) }) else { return "" }
    let b = o.live.bounds, side: Side = r.maxX <= b.minX + 1 ? .left : r.minX >= b.maxX - 1 ? .right : r.maxY <= b.minY + 1 ? .above : .below
    return engine.screens.count == 2 ? side.rawValue.replacingOccurrences(of: " of", with: "") : "\(side.rawValue) \(o.title)"
  }
  private var mirrorRow: some View {
    MenuRow(title: "Mirror", value: s.live.copies.flatMap { c in engine.screens.first { $0.drawID == c }?.title } ?? "Off") {
      Pick("Off", s.live.copies == nil) { Task { await engine.stopCopying(s) } }
      ForEach(engine.screens.filter { $0.id != s.id && $0.live.copies == nil }) { o in Pick("Repeat \(o.title) here", s.live.copies == o.drawID) { Task { await engine.copy(o, onto: s) } } }
    }
  }
  private var windowRow: some View {
    let copies = SunmillApp.shared.copies!
    return MenuRow(title: "Picture in picture", value: copies.isShowing(s.drawID) ? "On" : "Off") {
      Button("In a Window") { close(); copies.show(.display(s.drawID, s.title), on: nil) }
      ForEach(engine.screens.filter { $0.id != s.id }) { o in Button("Full Screen on \(o.title)") { close(); copies.show(.display(s.drawID, s.title), on: o.drawID) } }
      if copies.isShowing(s.drawID) { Divider(); Button("Stop") { copies.stop(s.drawID) } }
    }
  }
  private var profileRow: some View {
    let now = s.live.colorProfile, stars = engine.extras(s.id).favoriteProfiles
    return MenuRow(title: "Color profile", value: now.flatMap(ColorProfiles.name) ?? "Unknown") {
      let all = ColorProfiles.installed(), first = all.filter { stars.contains($0.path) }
      if !first.isEmpty { Section("Favorites") { ForEach(first, id: \.path) { p in Pick(p.name, p.path == now) { Task { await engine.setColor(s, p.path) } } } } }
      Section { ForEach(all.filter { !stars.contains($0.path) }, id: \.path) { p in Pick(p.name, p.path == now) { Task { await engine.setColor(s, p.path) } } } }
    }
  }

  // MARK: Image

  private var image: some View {
    let p = engine.extras(s.id).picture, own = DeskEngine.dialOrder.filter { $0 != .contrast && s.dials[$0] != nil }
    return VStack(alignment: .leading, spacing: 0) {
      HStack {
        Button { ui.openImage = nil } label: { HStack(spacing: 6) { Image(systemName: "chevron.left").font(.system(size: 11, weight: .bold)); Text("Image").font(.system(size: 13, weight: .semibold)) }.frame(height: 32).contentShape(.rect) }.buttonStyle(.plain).accessibilityLabel("Close the image controls")
        Spacer()
        if engine.canAdjustPicture(s), !p.isNeutral { Button { engine.setPicture(s, Tuning()) } label: { Text("Reset").font(.system(size: 12, weight: .medium)).contentShape(.rect) }.buttonStyle(.plain) }
      }
      if !own.isEmpty { caption("On the monitor"); ForEach(own, id: \.self) { c in dial(c, s.dials[c]!) } }
      caption("By this Mac")
      if engine.canAdjustPicture(s) {
        tune("Contrast", p.contrast) { v in var n = p; n.contrast = v; engine.setPicture(s, n) }
        tune("Midtones", p.midtones) { v in var n = p; n.midtones = v; engine.setPicture(s, n) }
        tune("Warmth", p.warmth) { v in var n = p; n.warmth = v; engine.setPicture(s, n) }
        HStack(spacing: 6) {
          chip("Invert", p.inverted) { var n = p; n.inverted.toggle(); engine.setPicture(s, n) }
          if real.count > 1 { chip("Use on all") { engine.copyPictureToAll(from: s) } }
        }.padding(.top, 6)
      } else if let why = engine.whyNoPicture(s) { Text(why).font(.system(size: 12)).quiet().fixedSize(horizontal: false, vertical: true) }
    }.padding(.horizontal, Look.pad).padding(.top, 4).padding(.bottom, 14)
  }
  private func caption(_ t: String) -> some View { Text(t).font(.system(size: 11)).quiet().padding(.top, 6) }
  private func chip(_ t: String, _ on: Bool = false, _ act: @escaping () -> Void) -> some View { Button(action: act) { Text(t).modifier(Chip(on: on)) }.buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : []) }
  private func tune(_ t: String, _ v: Double, _ set: @escaping (Double) -> Void) -> some View {
    Bar(id: "\(s.id) mac \(t)", title: t, value: Look.level(v), position: (v + 1) / 2, notch: 0.5, focus: focus) { p in let n = p * 2 - 1; set(abs(n) < 0.03 ? 0 : n) }
  }
}
