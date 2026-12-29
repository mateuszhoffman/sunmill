import SunmillCore
import SunmillDesk
import SunmillHardware
import SwiftUI

/// The whole desk as one list: every display with its sliders and its controls, then what belongs to the Mac.
struct PanelView: View {
  let engine: DeskEngine
  @Bindable var ui: PanelState
  let prefs: Preferences
  var close: () -> Void
  @FocusState private var focus: String?
  @Environment(\.accessibilityReduceMotion) private var still

  private var real: [Screen] { engine.screens.filter { !$0.live.isVirtual } }

  private var picked: Screen? { engine.screens.first { $0.id == ui.picked } ?? engine.screens.first(where: \.live.isMain) ?? engine.screens.first }

  var body: some View {
    let n = engine.screens.count + engine.switchedOff.count
    VStack(spacing: 0) {
      header.padding(.leading, Look.pad).padding(.trailing, 12).frame(height: 50)
      ScrollView {
        VStack(spacing: 0) {
          Console(engine: engine, ui: ui, prefs: prefs, focus: $focus)
          if !engine.groups.isEmpty { together.padding(.horizontal, Look.pad).padding(.bottom, 12).opacity(back) }
          if let picked, !ui.showsTools || prefs.hidesTools { Shelf(engine: engine, ui: ui, prefs: prefs, screen: picked, focus: $focus, close: close).id(picked.id).opacity(back) }
          if ui.showsTools, !prefs.hidesTools { ToolGrid(engine: engine, ui: ui, columns: n > 4 ? 4 : 3, close: close).opacity(back) }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { ui.contentHeight = $0 }
      }
      .scrollIndicators(.never).scrollBounceBehavior(.basedOnSize)
      .frame(height: max(120, min(ui.contentHeight, ui.room)))
      Group {
        if !prefs.hidesScenes { ScenesRow(engine: engine, ui: ui).padding(.top, 14) }
        HStack(alignment: .firstTextBaseline, spacing: 16) {
          FooterNotice(engine: engine).frame(maxWidth: .infinity, alignment: .leading)
          foot("Quit") { NSApp.terminate(nil) }.accessibilityLabel("Quit Sunmill").help("Your displays go back to how macOS has them.")
        }.padding(.horizontal, Look.pad).padding(.top, 12).padding(.bottom, 14)
      }.opacity(back)
    }
    .frame(width: Console.width(n))
    .animation(.linear(duration: 0.12), value: ui.grip == nil)
    .surface(20)
    .environment(\.showsFocus, ui.usesKeys)
    .environment(\.settle, still ? .linear(duration: 0.08) : .spring(duration: 0.32, bounce: 0))
    .onChange(of: ui.focusTick, initial: true) { focus = (engine.screens.first(where: \.live.isMain) ?? engine.screens.first).map { "\($0.id) light" } }
    .onKeyPress(phases: .down, action: key)
  }
  /// Everything that is not in hand steps back while a fader moves.
  private var back: Double { ui.grip == nil ? 1 : 0.25 }
  private func foot(_ t: String, _ act: @escaping () -> Void) -> some View { Button(action: act) { Text(t).font(.system(size: 12, weight: .medium)).quiet().contentShape(.rect) }.buttonStyle(.plain) }

  private func key(_ k: KeyPress) -> KeyPress.Result {
    guard !ui.isNamingScene else { return .ignored }
    if k.modifiers.contains(.command) {
      if k.characters == "," { SunmillApp.shared.showSettings(); return .handled }
      if k.characters == "s" { ui.isNamingScene = true; return .handled }
      return .ignored
    }
    guard let n = Int(k.characters), engine.scenes.indices.contains(n - 1) else { return .ignored }
    SunmillApp.shared.recall(engine.scenes[n - 1]); return .handled
  }

  private var header: some View {
    HStack(spacing: 8) {
      Text(engine.desk?.name ?? "Desk").font(.system(size: 15, weight: .semibold)).lineLimit(1).accessibilityAddTraits(.isHeader)
      Spacer(minLength: 8)
      if !prefs.hidesTools { Button { ui.showsTools.toggle() } label: { Text("Tools").modifier(Chip(on: ui.showsTools)) }.buttonStyle(.plain).fixedSize().accessibilityLabel(ui.showsTools ? "Hide tools" : "Show tools") }
      let on = SunmillApp.shared.share.state.isOn
      Button { close(); if on { Task { await SunmillApp.shared.share.start() } } else { SunmillApp.shared.share.toggle() } } label: { Text(on ? "Sharing" : "Share a Screen").modifier(Chip(on: on)) }
        .buttonStyle(.plain).fixedSize().help(on ? "Show the shared screen" : "A screen for your audience, shown to you as a window (⌃⌥⌘P)")
      Button { SunmillApp.shared.showSettings(picked.map { .display($0.id) }) } label: { Image(systemName: "gearshape").font(.system(size: 14, weight: .medium)).frame(width: 28, height: 28).contentShape(.rect) }
        .buttonStyle(.plain).accessibilityLabel("Settings").help("Settings (⌘,)")
    }
  }

  /// Groups keep a slider of their own.
  private var together: some View {
    VStack(spacing: 5) {
      ForEach(engine.groups.filter { !engine.members($0).isEmpty }) { g in
        let l = engine.level(g)
        Bar(id: "\(g.id)", title: g.name, value: Look.level(l), position: LightScale.position(l), spoken: Look.spoken(l), focus: $focus) { engine.setGroup(g, LightScale.level(at: $0)) }
      }
    }
  }
}

/// What belongs to the Mac or to several displays, on the same kind of sheet as one display's controls.
struct ToolGrid: View {
  let engine: DeskEngine
  @Bindable var ui: PanelState
  var columns: Int
  var close: () -> Void
  private var mac: MacSwitches { SunmillApp.shared.mac }
  private var real: [Screen] { engine.screens.filter { !$0.live.isVirtual } }
  private enum Tool: Hashable { case dark, night, tone, awake, match, same, which, virtual, float, sleep, clean }
  private var tools: [Tool] {
    var t: [Tool] = []
    if real.count > 1 { t += [.match, .same, .which] }
    t += [.virtual, .float, .awake]
    if mac.canSetDark { t.append(.dark) }; if mac.nightShift != nil { t.append(.night) }; if mac.trueTone != nil { t.append(.tone) }
    return t + [.sleep, .clean]
  }

  var body: some View {
    let all = tools, blanks = (columns - all.count % columns) % columns
    VStack(spacing: 0) {
      LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: columns), spacing: 0) {
        ForEach(Array(all.enumerated()), id: \.element) { i, t in cell(t).modifier(Ruled(i: i, columns: columns)) }
        ForEach(0..<blanks, id: \.self) { i in Color.clear.frame(height: 48).modifier(Ruled(i: all.count + i, columns: columns)).accessibilityHidden(true) }
      }
      // The way back gets a line of its own, and says what it does.
      ActionRow(title: "Bring All Back", value: "Every display on and bright") { Task { await SunmillApp.shared.rescue() } }.modifier(Ruled(i: 0, columns: 1))
    }.background(Look.shelf)
  }
  @ViewBuilder private func cell(_ t: Tool) -> some View {
    switch t {
    case .dark: SwitchRow(title: "Dark Mode", isOn: mac.isDark, isLoud: false) { mac.setDark($0) }
    case .night: SwitchRow(title: "Night Shift", isOn: mac.nightShift == true) { mac.setNightShift($0) }
    case .tone: SwitchRow(title: "True Tone", isOn: mac.trueTone == true, isLoud: false) { mac.setTrueTone($0) }
    case .awake: SwitchRow(title: "Keep Awake", isOn: mac.isAwake) { mac.setAwake($0) }
    case .match:
      if real.count == 2 { ActionRow(title: "Match by Eye", value: engine.isMatchedByEye ? "Matched" : "Not matched") { SunmillApp.shared.startSeam(real[0], real[1]) }.help("Make two displays equally bright by looking at both") }
      else { MenuRow(title: "Match by Eye", value: engine.isMatchedByEye ? "Matched" : "Pick two") { ForEach(pairs, id: \.id) { p in Button("\(p.a.title) and \(p.b.title)") { SunmillApp.shared.startSeam(p.a, p.b) } } } }
    case .same: MenuRow(title: "Same Text Size", value: "Choose") { ForEach(real) { s in Button("As on \(s.title)") { close(); Task { await engine.matchTextSize(to: s) } } } }
    case .which: ActionRow(title: "Which Is Which", value: "Show names") { SunmillApp.shared.showIdentify() }
    case .virtual:
      let on = engine.library.virtualScreens.count(where: \.isOn)
      MenuRow(title: "Virtual Screens", value: on == 0 ? "None" : "\(on) on") {
        ForEach(engine.library.virtualScreens) { v in Pick(v.name, v.isOn) { Task { await engine.setVirtual(v.id, on: !v.isOn) } } }
        Divider(); Button("New Virtual Screen…") { SunmillApp.shared.showSettings(.virtual) }
      }
    case .float:
      MenuRow(title: "Float a Window", value: SunmillApp.shared.copies.hasWindows ? "On" : "Choose") {
        Button("Choose a Window…") { close(); SunmillApp.shared.copies.pick() }
        if SunmillApp.shared.copies.hasWindows { Button("Stop All") { SunmillApp.shared.copies.stopAll() } }
      }
    case .sleep: ActionRow(title: "Sleep Displays", value: "Now") { close(); mac.sleepDisplays() }
    case .clean: ActionRow(title: "Cleaning Mode", value: "Black, keys off") { SunmillApp.shared.clean() }.help("Every screen goes black and the keyboard, mouse and trackpad do nothing, for cleaning or for the night. The Mac keeps working. Press ⌘ five times to come back.")
    }
  }
  private struct Pair { var id: String, a: Screen, b: Screen }
  private var pairs: [Pair] { real.indices.flatMap { i in real.indices.filter { $0 > i }.map { Pair(id: "\(i)-\($0)", a: real[i], b: real[$0]) } } }
}

/// One line that says how the desk is doing. Problems and questions appear here, never as pop-ups.
struct FooterNotice: View {
  let engine: DeskEngine
  var body: some View {
    HStack(spacing: 6) {
      if let n = engine.notice {
        Image(systemName: n.kind == .good ? "checkmark.circle.fill" : n.kind == .info ? "info.circle" : "exclamationmark.triangle.fill").font(.system(size: 12, weight: .semibold))
        Text(n.text).font(.system(size: 12, weight: .medium)).lineLimit(2).fixedSize(horizontal: false, vertical: true).help(n.text)
        if let a = n.action {
          Button(a.title) {
            switch a { case .whichIsWhich: SunmillApp.shared.showIdentify(); case .reconnect(let id): Task { await engine.reconnect(id) }
            case .useHabit: engine.useHabit(true)
            case .allowKeys: SunmillApp.shared.panel.close(); SunmillApp.shared.brightnessKeys.start(askIfNeeded: true)
            case .improve(let id): if let s = engine.screens.first(where: { $0.id == id }) { SunmillApp.shared.panel.close(); Task { await engine.improve(s) } }
            }
          }.buttonStyle(.plain).font(.system(size: 12, weight: .semibold)).underline()
        }
      } else if let v = SunmillApp.shared.updater.available {
        Text("Sunmill \(v) is out").font(.system(size: 12, weight: .medium))
        Button("Update…") { SunmillApp.shared.panel.close(); SunmillApp.shared.updater.check() }.buttonStyle(.plain).font(.system(size: 12, weight: .semibold)).underline()
      } else if engine.isReady, engine.desk != nil {
        Text("Remembering this desk").font(.system(size: 12, weight: .medium))
      } else { Text("Looking at your desk…").font(.system(size: 12, weight: .medium)) }
    }
    .quiet()
    .accessibilityElement(children: .combine)
  }
}

extension Notice.Action {
  var title: String { switch self { case .whichIsWhich: "Show me"; case .reconnect: "Turn on"; case .useHabit: "Use it"; case .improve: "Improve"; case .allowKeys: "Allow" } }
}

/// Saved states of the whole desk. One tap each.
struct ScenesRow: View {
  let engine: DeskEngine
  @Bindable var ui: PanelState
  @State private var name = ""
  @State private var renaming: UUID?
  @FocusState private var typing: Bool

  var body: some View {
    ScrollView(.horizontal) {
      HStack(spacing: 6) {
        let now = engine.currentScene
        ForEach(Array(engine.scenes.enumerated()), id: \.element.id) { i, s in
          if renaming == s.id { field { engine.renameScene(s.id, $0) } } else {
            Button { SunmillApp.shared.recall(s) } label: {
              HStack(spacing: 5) {
                if now == s.id { Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)) }
                Text(s.name).lineLimit(1)
              }.modifier(Chip(on: now == s.id))
            }
            .buttonStyle(.plain).help(i < 9 ? "Press \(i + 1)" : "")
            .accessibilityAddTraits(now == s.id ? .isSelected : []).accessibilityLabel("Scene \(s.name)")
            .contextMenu {
              Button("Update to How the Desk Is Now") { engine.saveScene(s.name) }
              Button("Rename") { name = s.name; renaming = s.id }
              Divider()
              Button("Delete", role: .destructive) { engine.deleteScene(s.id) }
            }
          }
        }
        if ui.isNamingScene { field { engine.saveScene($0) } } else {
          Button { name = ""; ui.isNamingScene = true } label: {
            HStack(spacing: 5) { Image(systemName: "plus").font(.system(size: 10, weight: .bold)); if engine.scenes.isEmpty { Text("Save this desk as a scene") } }.modifier(Chip(on: false))
          }.buttonStyle(.plain).accessibilityLabel("Save the desk as a scene").help("Save the desk as a scene (⌘S)")
        }
      }.padding(.horizontal, Look.pad)
    }
    .scrollIndicators(.never).frame(height: 30)
  }

  private func field(_ done: @escaping (String) -> Void) -> some View {
    TextField("Name this scene", text: $name).textFieldStyle(.plain).font(.system(size: 12, weight: .medium)).frame(width: 130).padding(.horizontal, 11).frame(height: 28)
      .background(Capsule().strokeBorder(Color.accentColor, lineWidth: 2)).focused($typing).onAppear { typing = true }
      .onSubmit { if !name.trimmingCharacters(in: .whitespaces).isEmpty { done(name) }; end() }.onExitCommand { end() }
  }
  private func end() { ui.isNamingScene = false; renaming = nil; ui.focusTick += 1 }
}

struct Chip: ViewModifier {
  var on: Bool
  @State private var over = false
  @Environment(\.colorSchemeContrast) private var contrast
  func body(content: Content) -> some View {
    content.font(.system(size: 12, weight: .medium)).padding(.horizontal, 11).frame(height: 28)
      .foregroundStyle(on ? Look.ground : Look.ink)
      .background(Capsule().fill(on ? AnyShapeStyle(.primary) : AnyShapeStyle(.primary.opacity(over ? 0.16 : 0.09))))
      .overlay { if contrast == .increased, !on { Capsule().strokeBorder(Look.ink, lineWidth: 1) } }
      .contentShape(.capsule).onHover { over = $0 }
  }
}
