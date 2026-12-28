import AppKit
import SunmillCore
import SunmillDesk
import SunmillHardware
import ServiceManagement
import SwiftUI

struct MenuPage: View {
  @Bindable var prefs: Preferences
  var body: some View {
    Form {
      Section {
        ForEach(PanelItem.allCases) { i in
          Toggle(isOn: Binding(get: { !prefs.hiddenItems.contains(i.rawValue) }, set: { on in if on { prefs.hiddenItems.remove(i.rawValue) } else { prefs.hiddenItems.insert(i.rawValue) } })) { Text(i.title) }
        }
      } header: { Text("Shown for each display") } footer: { Text("Brightness is always there. Two rows of controls show at once, the rest opens with More. A control a display does not have is never shown, whatever is set here. Everything stays available in Settings.") }
      Section("Below the displays") {
        Toggle("Tools", isOn: Binding(get: { !prefs.hidesTools }, set: { prefs.hidesTools = !$0 })); Toggle("Scenes", isOn: Binding(get: { !prefs.hidesScenes }, set: { prefs.hidesScenes = !$0 }))
      }
      Section { Picker("Brightness and volume read-out", selection: $prefs.hud) { ForEach(Preferences.HUDPlace.allCases) { Text($0.rawValue).tag($0) } } } footer: { Text("Appears on each display for a moment when you change a level from the keyboard.") }
      Section { Button("Short Menu") { prefs.hiddenItems = Preferences.shortMenu; prefs.hidesTools = false; prefs.hidesScenes = false }; Button("Show Everything") { prefs.hiddenItems = []; prefs.hidesTools = false; prefs.hidesScenes = false } }
    }
  }
}

struct MacPage: View {
  let mac: MacSwitches
  var body: some View {
    Form {
      Section {
        if mac.canSetDark { Toggle("Dark Mode", isOn: Binding(get: { mac.isDark }, set: { mac.setDark($0) })) }
        if let n = mac.nightShift {
          Toggle("Night Shift", isOn: Binding(get: { n }, set: { mac.setNightShift($0) }))
          LevelRow(title: "Night Shift warmth", value: mac.warmth, text: "\(Int((mac.warmth * 100).rounded()))") { mac.setWarmth($0) }
        } else { LabeledContent("Night Shift", value: "Not available on this Mac") }
        if let t = mac.trueTone { Toggle("True Tone", isOn: Binding(get: { t }, set: { mac.setTrueTone($0) })) } else { LabeledContent("True Tone", value: "Not available with the displays connected now") }
      } footer: { Text("These are macOS's own settings, the same ones as in System Settings.") }
      Section {
        Toggle("Keep the displays on", isOn: Binding(get: { mac.isAwake }, set: { mac.setAwake($0) }))
        LabeledContent("Sleep displays now") { Button("Sleep") { mac.sleepDisplays() } }
      } footer: { Text("Keeping the displays on ends when Sunmill quits. A single display can ask for it while it is connected, on its own page.") }
    }.onAppear { mac.refresh() }
  }
}

struct KeyboardPage: View {
  @Bindable var prefs: Preferences
  let engine: DeskEngine
  var body: some View {
    Form {
      Section { ForEach(ShortcutAction.desk, id: \.self) { row($0, $0.title) } } header: { Text("Desk") } footer: { Text("These work in any app.") }
      Section("This Mac") { ForEach(ShortcutAction.mac, id: \.self) { row($0, $0.title) } }
      Section("Scenes") { ForEach(1...9, id: \.self) { n in row(.scene(n), engine.scenes.indices.contains(n - 1) ? engine.scenes[n - 1].name : "Scene \(n)") } }
      Section { Button("Restore Defaults") { prefs.shortcuts = Shortcut.defaults } }
    }
  }
  private func row(_ a: ShortcutAction, _ title: String) -> some View {
    LabeledContent { Recorder(title: title, shortcut: Binding(get: { prefs.shortcuts[a] ?? nil }, set: { prefs.shortcuts[a] = .some($0) })) } label: { Text(title); if ShortcutCenter.taken.contains(a) { Text("Another app uses this shortcut") } }
  }
}

/// The same words the command line takes, answered here.
struct ConsolePage: View {
  @State private var line = ""
  @State private var log = "Type help to see every command.\n"
  @FocusState private var typing: Bool
  var body: some View {
    VStack(spacing: 0) {
      ScrollView { Text(log).font(.system(size: 12).monospaced()).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(16) }.defaultScrollAnchor(.bottom, for: .sizeChanges)
      Divider()
      TextField("Command", text: $line, prompt: Text("light 60")).labelsHidden().textFieldStyle(.plain).font(.system(size: 13).monospaced()).padding(14).focused($typing).onSubmit(run)
    }.onAppear { typing = true }
  }
  private func run() {
    let t = line.trimmingCharacters(in: .whitespaces); guard !t.isEmpty else { return }
    line = ""; log += "\n> \(t)\n"
    var words = t.split(separator: " ").map(String.init); if words.first == "sunmill" { words.removeFirst() }
    if words.first == "help" || words.isEmpty { log += Command.help + "\n"; return }
    guard let r = Command.parse(words) else { log += "Not a command. Type help to see every command.\n"; return }
    Task { let a = await SunmillApp.shared.answer(r); log += a.text + "\n" }
  }
}

struct GeneralPage: View {
  let engine: DeskEngine
  @Bindable var prefs: Preferences
  let keys: BrightnessKeys
  private var updater: Updater { SunmillApp.shared.updater }
  var body: some View {
    Form {
      Section {
        Toggle("Open at login", isOn: $prefs.opensAtLogin)
        if prefs.loginNeedsApproval { LabeledContent("macOS is waiting for your approval") { Button("Open Login Items") { SMAppService.openSystemSettingsLoginItems() } } }
      } footer: { Text("Sunmill has to be running to put your desk back after a restart.") }
      Section {
        Toggle("Brightness and volume keys control external displays", isOn: Binding(get: { prefs.brightnessKeys }, set: { on in
          prefs.brightnessKeys = on; if on { keys.start(askIfNeeded: true) } else { keys.stop() }
        }))
        if prefs.brightnessKeys, !keys.isRunning {
          LabeledContent { Button("Open Accessibility") { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!) } } label: { Text("Waiting for permission"); Text("Switch Sunmill on in that list. If it is on already, remove it with the minus button and add it again.") }
        }
      } footer: { Text("macOS asks for Accessibility access, because these keys normally go straight to the system. macOS then shows Sunmill every key you press. It acts on brightness and volume keys and passes the rest on, and keeps none of them. Everything else works without this.") }
      Section {
        Toggle("Set the light by itself", isOn: Binding(get: { engine.habit.isOn }, set: { engine.useHabit($0) }))
        LabeledContent("Learned from") { HStack { Text(engine.habit.samples.isEmpty ? "Nothing yet" : "\(engine.habit.samples.count) times you set it on this desk"); if !engine.habit.samples.isEmpty { Button("Forget") { engine.forgetHabit() } } } }
      } footer: { Text("Sunmill remembers what you choose at each time of day, and in each room light if the lid is open. When you change the light yourself, it keeps still for an hour. What it learns stays on this Mac.") }
      Section {
        LabeledContent("Version") { HStack(spacing: 10) { Text(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""); Button("Check for Updates…") { updater.check() } } }
        Toggle("Check for updates once a day", isOn: Binding(get: { updater.isAutomatic }, set: { updater.setAutomatic($0) }))
        LabeledContent("Free and open source, MIT License") {
          HStack { Link("Source Code", destination: URL(string: "https://github.com/mateuszhoffman/sunmill")!); if let u = Bundle.main.url(forResource: "Licenses", withExtension: "txt") { Button("Licenses") { NSWorkspace.shared.open(u) } } }
        }
      } footer: { Text("No account and no telemetry. Sunmill uses the network for one thing: asking GitHub whether there is a newer version.") }
    }
    .onAppear { updater.refresh() }
  }
}

struct DiagnosticsPage: View {
  let engine: DeskEngine
  var body: some View {
    Form {
      Section("What this Mac allows") {
        ForEach(PrivateAPI.report, id: \.feature) { r in
          LabeledContent { Label(r.available ? "Available" : "Missing", systemImage: r.available ? "checkmark" : "xmark").labelStyle(.titleAndIcon) } label: { Text(r.feature); if !r.available { Text(r.without) } }
        }
      }
      ForEach(engine.screens) { s in
        Section(s.title) {
          LabeledContent("Told apart by", value: s.live.fingerprint.serialKey != nil ? "Its serial number" : "Its connector, because the serial number is a placeholder")
          LabeledContent("Connector", value: s.live.fingerprint.port ?? "Unknown")
          LabeledContent("Light", value: s.lightSource == .software ? "Software only" : "Set on the display")
          LabeledContent("Widest direct picture", value: s.live.panel.directLimit.map { "\($0) pixels" } ?? "Not reported")
          if let l = s.live.panel.directLimit, l < s.live.panel.nativeWidth * 2 {
            Text("Full size at double sharpness needs \(s.live.panel.nativeWidth * 2) pixels, more than this Mac sends directly. Sunmill reaches it through a hidden screen.").font(.callout)
          }
        }
      }
      Section {
        Button("Copy Report") {
          let r = PrivateAPI.report.map { "\($0.feature): \($0.available ? "yes" : "no")" } + engine.screens.map { "\($0.live.fingerprint.name): \($0.live.size.width)x\($0.live.size.height)/\($0.live.size.pixelWidth) @\($0.live.size.refresh), native \($0.live.panel.nativeWidth), limit \($0.live.panel.directLimit ?? 0), connector \($0.live.fingerprint.port ?? "?"), light \($0.lightSource)" }
          NSPasteboard.general.clearContents(); NSPasteboard.general.setString("macOS \(ProcessInfo.processInfo.operatingSystemVersionString)\n" + r.joined(separator: "\n"), forType: .string)
        }
      } footer: { Text("The report has no serial numbers.") }
    }
  }
}
