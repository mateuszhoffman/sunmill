import AppKit
import SunmillCore
import SunmillDesk
import SunmillHardware
import ServiceManagement
import SwiftUI

enum SettingsPage: Hashable {
  case display(UUID), arrange, desks, groups, virtual, sharing, menu, keyboard, mac, general, console, diagnostics
  static let desk: [SettingsPage] = [.arrange, .desks, .groups, .virtual, .sharing], app: [SettingsPage] = [.menu, .keyboard, .mac, .general, .console, .diagnostics]
  var title: String {
    switch self {
    case .display: "Display"; case .arrange: "Arrangement"; case .desks: "Desks and Scenes"; case .groups: "Groups"; case .virtual: "Virtual Screens"; case .sharing: "Sharing and Pictures"
    case .menu: "Menu"; case .keyboard: "Keyboard"; case .mac: "This Mac"; case .general: "General"; case .console: "Console"; case .diagnostics: "Diagnostics"
    }
  }
  var icon: String {
    switch self {
    case .display: "sun.max"; case .arrange: "rectangle.3.group"; case .desks: "menucard"; case .groups: "square.on.square"; case .virtual: "rectangle.dashed"; case .sharing: "pip"
    case .menu: "list.bullet.rectangle"; case .keyboard: "keyboard"; case .mac: "switch.2"; case .general: "gearshape"; case .console: "terminal"; case .diagnostics: "stethoscope"
    }
  }
  init?(name: String) { guard let p = (Self.desk + Self.app).first(where: { $0.title == name }) else { return nil }; self = p }
}
@Observable final class SettingsNav { var page: SettingsPage? }

final class SettingsWindow {
  private let window: NSWindow, nav = SettingsNav(), engine: DeskEngine
  init(engine: DeskEngine, prefs: Preferences, brightnessKeys: BrightnessKeys) {
    self.engine = engine
    let size = NSSize(width: 860, height: 720)
    window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: true)
    window.title = "Sunmill"; window.isReleasedWhenClosed = false; window.contentMinSize = NSSize(width: 720, height: 460)
    window.contentViewController = NSHostingController(rootView: SettingsView(nav: nav, engine: engine, prefs: prefs, keys: brightnessKeys))
    window.setContentSize(size); window.center(); window.setFrameAutosaveName("Settings 2"); window.toolbarStyle = .unified
  }
  func show(_ p: SettingsPage?) {
    if let p { nav.page = p } else if nav.page == nil { nav.page = engine.screens.first.map { .display($0.id) } ?? .general }
    NSApp.activate(); window.makeKeyAndOrderFront(nil)
  }
  var nsWindow: NSWindow { window }
}

struct SettingsView: View {
  @Bindable var nav: SettingsNav
  let engine: DeskEngine
  @Bindable var prefs: Preferences
  let keys: BrightnessKeys
  private var page: SettingsPage { nav.page ?? .general }
  private var screen: Screen? { if case .display(let id) = page { engine.screens.first { $0.id == id } } else { nil } }

  var body: some View {
    NavigationSplitView {
      List(selection: $nav.page) {
        Section("Displays") {
          ForEach(engine.screens) { s in Label { Text(s.title) } icon: { LightMark(level: LightScale.position(s.light)) }.tag(SettingsPage.display(s.id)) }
        }
        Section("Desk") { ForEach(SettingsPage.desk, id: \.self) { Label($0.title, systemImage: $0.icon) } }
        Section("Sunmill") { ForEach(SettingsPage.app, id: \.self) { Label($0.title, systemImage: $0.icon) } }
      }.navigationSplitViewColumnWidth(210)
    } detail: {
      Group {
        switch page {
        case .display: if let screen { DisplayPage(engine: engine, screen: screen).id(screen.id) } else { ContentUnavailableView("Not connected", systemImage: "powerplug", description: Text("Its settings come back with the display.")) }
        case .arrange: ArrangePage(engine: engine)
        case .desks: DesksPage(engine: engine)
        case .groups: GroupsPage(engine: engine)
        case .virtual: VirtualPage(engine: engine)
        case .sharing: SharingPage(engine: engine)
        case .menu: MenuPage(prefs: prefs)
        case .keyboard: KeyboardPage(prefs: prefs, engine: engine)
        case .mac: MacPage(mac: SunmillApp.shared.mac)
        case .general: GeneralPage(engine: engine, prefs: prefs, keys: keys)
        case .console: ConsolePage()
        case .diagnostics: DiagnosticsPage(engine: engine)
        }
      }
      .formStyle(.grouped).navigationTitle(screen?.title ?? page.title)
      .safeAreaInset(edge: .bottom) {
        if let n = engine.notice, n.kind == .problem { Label(n.text, systemImage: "exclamationmark.triangle.fill").font(.callout).padding(10).frame(maxWidth: .infinity, alignment: .leading).background(.bar) }
      }
    }
  }
}

// MARK: Parts

/// A slider with its number beside it.
struct LevelRow: View {
  var title: String
  var value: Double
  var range: ClosedRange<Double> = 0...1
  var text: String
  var note: String?
  var done: () -> Void = {}
  var set: (Double) -> Void
  var body: some View {
    LabeledContent {
      HStack(spacing: 10) {
        Slider(value: Binding(get: { value }, set: { set($0) }), in: range) { Text(title) } onEditingChanged: { if !$0 { done() } }.labelsHidden().accessibilityValue(text)
        Text(text).monospacedDigit().frame(width: 46, alignment: .trailing).accessibilityHidden(true)
      }.frame(width: 320)
    } label: { Text(title); if let note { Text(note) } }
  }
}
struct NameField: View {
  var label = "Name"
  var name: String, prompt: String
  var commit: (String) -> Void
  @State private var text = ""
  @FocusState private var on: Bool
  var body: some View {
    TextField(label, text: $text, prompt: Text(prompt)).focused($on).onAppear { text = name }.onSubmit { commit(text) }.onChange(of: on) { if !on, text != name { commit(text) } }
  }
}

struct Recorder: View {
  let title: String
  @Binding var shortcut: Shortcut?
  @State private var monitor: Any?
  var body: some View {
    HStack(spacing: 6) {
      Button { monitor == nil ? listen() : stop() } label: { Text(monitor != nil ? "Press keys…" : shortcut?.label ?? "None").monospacedDigit().frame(minWidth: 86) }.accessibilityLabel(shortcut.map { "\(title), \($0.label)" } ?? "\(title), no shortcut")
      Button { shortcut = nil } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.plain).disabled(shortcut == nil).accessibilityLabel("Remove shortcut for \(title)")
    }.onDisappear(perform: stop)
  }
  private func listen() {
    monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in if e.keyCode == 53 { stop() } else if let s = Shortcut(e) { shortcut = s; stop() }; return nil }
  }
  private func stop() { if let m = monitor { NSEvent.removeMonitor(m) }; monitor = nil }
}

/// A display's light, as small as an icon: the fader from the menu.
struct LightMark: View {
  var level: Double
  var body: some View {
    GeometryReader { g in
      ZStack(alignment: .bottom) { Look.well; Look.light.frame(height: g.size.height * min(max(level, 0), 1)) }
    }.frame(width: 9, height: 16).clipShape(.rect(cornerRadius: 2)).overlay(RoundedRectangle(cornerRadius: 2).strokeBorder(Look.ink.opacity(0.35))).accessibilityHidden(true)
  }
}
