import AppKit
import SunmillCore
import SunmillDesk
import SunmillHardware
import SwiftUI
import UniformTypeIdentifiers

/// Every setting of one display.
struct DisplayPage: View {
  let engine: DeskEngine
  let screen: Screen
  private var s: Screen { screen }
  private var extras: DisplayExtras { engine.extras(s.id) }
  private var real: [Screen] { engine.screens.filter { !$0.live.isVirtual } }
  private func edit(_ c: (inout DisplayExtras) -> Void) { engine.editExtras(s.id, c) }

  var body: some View {
    Form {
      light
      if !s.dials.isEmpty || s.volume != nil || s.colorPresets.count > 1 { monitor }
      if !s.live.isVirtual { image }
      SizeSection(engine: engine, screen: s)
      ColorSection(engine: engine, screen: s)
      if !s.live.isVirtual { connection; behavior }
      AboutSection(engine: engine, screen: s)
    }
  }

  private var light: some View {
    Section {
      let boost = s.canBoost
      LevelRow(title: "Brightness", value: LightScale.position(s.light, boost: boost), text: Look.level(s.light)) { engine.setLight(s, LightScale.level(at: $0, boost: boost)) }
      if real.count > 1, !s.live.isVirtual {
        Toggle("Moves with All Displays", isOn: Binding(get: { extras.followsDesk }, set: { v in edit { $0.followsDesk = v } }))
        if engine.desk?.curves[s.id]?.matchedByEye == true { LabeledContent("Matched by eye") { Button("Clear") { engine.clearMatch(s) } } }
      }
    } header: { Text("Light") } footer: { Text(s.lightSource == .software ? "This display reports no brightness control of its own, so Sunmill darkens the picture." : "This is the display's own backlight. Below 0, Sunmill darkens the picture further.") }
  }

  private var monitor: some View {
    Section {
      ForEach(DeskEngine.dialOrder.filter { s.dials[$0] != nil }, id: \.self) { c in
        let v = s.dials[c] ?? 0
        LevelRow(title: c.title, value: v, text: "\(Int((v * 100).rounded()))") { engine.setDial(s, c, $0) }
      }
      if let v = s.volume { LevelRow(title: "Volume", value: v, text: "\(Int((v * 100).rounded()))") { engine.setVolume(s, $0) } }
      if s.colorPresets.count > 1, let p = s.colorPreset {
        Picker("Color preset", selection: Binding(get: { p }, set: { engine.setColorPreset(s, $0) })) {
          if !s.colorPresets.contains(p) { Text(MonitorLink.presetName(p)).tag(p) }
          ForEach(s.colorPresets, id: \.self) { Text(MonitorLink.presetName($0)).tag($0) }
        }
      }
    } header: { Text("Set on the monitor") } footer: { Text("Sent over the cable, like pressing the buttons on the monitor. It keeps these when Sunmill quits. Only controls it answers to are listed.") }
  }

  private var image: some View {
    let p = extras.picture
    func row(_ t: String, _ k: WritableKeyPath<Tuning, Double>, _ r: ClosedRange<Double> = -1...1) -> some View {
      LevelRow(title: t, value: p[keyPath: k], range: r, text: Look.level(p[keyPath: k])) { v in var n = p; n[keyPath: k] = r.lowerBound < 0 && abs(v) < 0.03 ? 0 : v; engine.setPicture(s, n) }
    }
    return Section {
      if engine.canAdjustPicture(s) {
        row("Contrast", \.contrast); row("Midtones", \.midtones); row("Warmth", \.warmth); row("Red", \.red, 0.2...1); row("Green", \.green, 0.2...1); row("Blue", \.blue, 0.2...1)
        Toggle("Invert colors", isOn: Binding(get: { p.inverted }, set: { v in var n = p; n.inverted = v; engine.setPicture(s, n) }))
        HStack { Spacer(); if real.count > 1 { Button("Use on All Displays") { engine.copyPictureToAll(from: s) } }; Button("Reset") { engine.setPicture(s, Tuning()) }.disabled(p.isNeutral) }
      } else if let why = engine.whyNoPicture(s) { Text(why) }
    } header: { Text("Image, set by this Mac") } footer: { Text("Can never hide the picture. It ends when Sunmill quits.") }
  }

  private var connection: some View {
    Section("Connection") {
      LabeledContent("Connected to", value: s.live.portLabel ?? (s.live.fingerprint.isBuiltin ? "Built in" : "Unknown"))
      if s.inputs.count > 1 {
        Picker("Input", selection: Binding(get: { s.input ?? -1 }, set: { engine.setInput(s, $0) })) { if s.input == nil { Text("Unknown").tag(-1) }; ForEach(engine.shownInputs(s)) { Text(engine.inputName(s, $0)).tag($0.code) } }
        DisclosureGroup("Input names") {
          ForEach(s.inputs) { i in
            HStack {
              NameField(label: i.name, name: extras.inputNames[i.code] ?? "", prompt: i.name) { n in edit { $0.inputNames[i.code] = n.isEmpty ? nil : n } }
              Toggle("Show", isOn: Binding(get: { !extras.hiddenInputs.contains(i.code) }, set: { on in edit { if on { $0.hiddenInputs.remove(i.code) } else { $0.hiddenInputs.insert(i.code) } } })).toggleStyle(.checkbox)
            }
          }
        }
      }
      if engine.screens.count > 1 {
        LabeledContent("Main display") { if s.live.isMain { Text("Yes") } else { Button("Make Main") { Task { await engine.makeMain(s) } } } }
        Picker("Repeat another display", selection: Binding(get: { s.live.copies ?? 0 }, set: { v in Task { if let o = engine.screens.first(where: { $0.drawID == v }) { await engine.copy(o, onto: s) } else { await engine.stopCopying(s) } } })) {
          Text("Off").tag(CGDirectDisplayID(0)); ForEach(engine.screens.filter { $0.id != s.id }) { Text($0.title).tag($0.drawID) }
        }
      }
      if real.count > 1 {
        LabeledContent { Button("Turn Off") { Task { await engine.setConnected(s, false) } } } label: { Text("Turn off without unplugging"); Text("macOS then treats it as disconnected") }
        if s.canStandBy { LabeledContent { HStack { Button("Standby") { engine.standBy(s) }; Button("Wake") { engine.wake(s) } } } label: { Text("Monitor power"); Text("Some monitors only wake from their own button") } }
      }
    }.disabled(engine.trial != nil)
  }

  private var behavior: some View {
    Section("Behavior") {
      Toggle("Keep the Mac awake while connected", isOn: Binding(get: { extras.staysAwake }, set: { v in edit { $0.staysAwake = v } }))
      Picker("When connected, recall", selection: Binding(get: { extras.arrival.scene }, set: { v in edit { $0.arrival.scene = v } })) { Text("Nothing").tag(UUID?.none); ForEach(engine.scenes) { Text($0.name).tag(UUID?.some($0.id)) } }
      NameField(label: "When connected, run shortcut", name: extras.arrival.shortcut ?? "", prompt: "Name in the Shortcuts app") { n in edit { $0.arrival.shortcut = n.isEmpty ? nil : n } }
      LevelRow(title: "Rounded corners", value: extras.corners, range: 0...60, text: extras.corners < 1 ? "Off" : "\(Int(extras.corners))") { engine.setCorners(s, $0) }
      LabeledContent { Button(s.isBlack ? "Show Again" : "Black Out") { engine.setBlack(s, !s.isBlack) } } label: { Text("Black screen"); Text("Stays connected. Click the black screen to bring it back") }
    }
  }
}

private struct SizeSection: View {
  let engine: DeskEngine
  let screen: Screen
  @State private var width = ""
  @State private var problem: String?
  private var s: Screen { screen }
  private func title(_ z: SizeSpec) -> String { "\(String(z.width)) × \(String(z.height))" }

  var body: some View {
    let own = engine.extras(s.id).sizes, now = s.live.size
    Section {
      if s.choices.count > 1 {
        Picker("Looks like", selection: Binding(get: { s.currentChoice.id }, set: { id in if let c = s.choices.first(where: { $0.id == id }) { Task { await engine.tryOut(c, on: s) } } })) {
          if !s.choices.contains(where: { $0.id == s.currentChoice.id }) { Text(title(now)).tag(s.currentChoice.id) }
          ForEach(s.choices) { c in Text(title(c.spec) + (c.text == .exact ? ", pixel for pixel" : c.text == .stretched ? ", blurry" : c.losesRefresh ? ", \(Int(c.spec.refresh.rounded())) Hz" : "")).tag(c.id) }
        }
      }
      if let g = engine.suggested(s), g.id != s.currentChoice.id { LabeledContent("Suggested") { HStack { Text(title(g.spec)).monospacedDigit(); Button("Try It") { Task { await engine.tryOut(g, on: s) } } } } }
      let all = engine.allModes(s)
      if all.count > 1 {
        Picker("Every mode macOS lists", selection: Binding(get: { now.viaVirtual ? nil : all.first { $0.width == now.width && $0.height == now.height && $0.pixelWidth == now.pixelWidth } }, set: { m in if let m { Task { await engine.setMode(s, m) } } })) {
          if now.viaVirtual { Text("Through a hidden screen").tag(SizeSpec?.none) }
          ForEach(all, id: \.self) { m in Text(title(m) + (m.isSharp ? ", sharp" : "")).tag(SizeSpec?.some(m)) }
        }
      }
      let rates = engine.refreshRates(s)
      if rates.count > 1 {
        Picker("Refresh rate", selection: Binding(get: { rates.min { abs($0 - now.refresh) < abs($1 - now.refresh) } ?? 0 }, set: { hz in Task { await engine.setRefresh(s, hz) } })) { ForEach(rates, id: \.self) { Text($0.formatted(.number.precision(.fractionLength(0...2))) + " Hz").tag($0) } }
      } else { LabeledContent("Refresh rate", value: now.refresh.formatted(.number.precision(.fractionLength(0...2))) + " Hz") }
      if !s.live.isVirtual {
        Picker("Rotation", selection: Binding(get: { s.live.rotation }, set: { r in Task { await engine.rotate(s, r) } })) { ForEach([0, 90, 180, 270], id: \.self) { Text($0 == 0 ? "Standard" : "\($0)°").tag($0) } }.disabled(s.live.mirrorOf != nil)
      }
      LabeledContent("Drawn at", value: "\(now.pixelWidth) × \(now.pixelHeight)\(now.viaVirtual ? ", through a hidden screen" : "")")
      if !s.live.fingerprint.isBuiltin, !s.live.isVirtual {
        ForEach(own, id: \.self) { w in LabeledContent("Your size, \(String(w)) wide") { Button("Remove") { Task { await engine.removeSize(s, width: w) } } } }
        LabeledContent {
          HStack { TextField("Width", text: $width).labelsHidden().textFieldStyle(.roundedBorder).frame(width: 80).onSubmit(add); Button("Add", action: add).disabled(Int(width) == nil) }
        } label: { Text("Add a size"); Text(problem ?? "Type a width. It appears on the Size slider") }
      }
    } header: { Text("Size") } footer: { Text("A new size, rate or rotation goes back by itself after 12 seconds unless you keep it.") }.disabled(engine.trial != nil)
  }
  private func add() { guard let w = Int(width) else { return }; Task { problem = await engine.addSize(s, width: w); if problem == nil { width = "" } } }
}

private struct ColorSection: View {
  let engine: DeskEngine
  let screen: Screen
  @State private var all: [(name: String, path: String)] = []
  @State private var modes: [ColorMode] = []
  @State private var presets: (names: [String], active: Int) = ([], 0)
  private var s: Screen { screen }

  var body: some View {
    let now = s.live.colorProfile, stars = engine.extras(s.id).favoriteProfiles
    Section("Color") {
      HStack {
        Picker("Color profile", selection: Binding(get: { now ?? "" }, set: { p in Task { await engine.setColor(s, p) } })) {
          if let now, !all.contains(where: { $0.path == now }) { Text(ColorProfiles.name(now) ?? (now as NSString).lastPathComponent).tag(now) }
          if now == nil { Text("Unknown").tag("") }
          ForEach(all.sorted { (stars.contains($0.path) ? 0 : 1, $0.name) < (stars.contains($1.path) ? 0 : 1, $1.name) }, id: \.path) { p in Text((stars.contains(p.path) ? "★ " : "") + p.name).tag(p.path) }
        }
        if let now {
          let on = stars.contains(now)
          Button { engine.editExtras(s.id) { if on { $0.favoriteProfiles.removeAll { $0 == now } } else { $0.favoriteProfiles.append(now) } } } label: { Image(systemName: on ? "star.fill" : "star") }.buttonStyle(.borderless).help("Keep this profile at the top of the list").accessibilityLabel(on ? "Remove from favorites" : "Add to favorites")
        }
      }
      if modes.count > 1 {
        Picker("Color mode", selection: Binding(get: { modes.first(where: \.isCurrent)?.id ?? -1 }, set: { id in if let m = modes.first(where: { $0.id == id }) { Task { await engine.setColorMode(s, m) } } })) {
          if !modes.contains(where: \.isCurrent) { Text("Automatic").tag(-1) }
          ForEach(modes) { Text($0.name).tag($0.id) }
        }.disabled(engine.trial != nil)
      }
      if s.live.hdrSupported == true { Toggle("HDR", isOn: Binding(get: { s.live.hdrOn == true }, set: { v in Task { await engine.setHDR(s, v) } })).disabled(engine.trial != nil) }
      else { LabeledContent("HDR", value: s.live.hdrSupported == nil ? "Unknown" : "Not offered by this display right now") }
      if presets.names.count > 1 { Picker("Apple display preset", selection: Binding(get: { presets.active }, set: { engine.setPreset(s, $0); presets = engine.presets(s) })) { ForEach(presets.names.indices, id: \.self) { Text(presets.names[$0]).tag($0) } } }
    }
    .onAppear { all = ColorProfiles.installed(); read() }.onChange(of: s.live) { read() }
  }
  private func read() { modes = engine.colorModes(s); presets = engine.presets(s) }
}

private struct AboutSection: View {
  let engine: DeskEngine
  let screen: Screen
  @State private var code = ""
  @State private var value = ""
  @State private var answer = "Type a code such as 10 (brightness) and press Read"
  @State private var asking = false
  private var s: Screen { screen }
  private var number: UInt8? { UInt8(code.replacingOccurrences(of: "0x", with: ""), radix: 16) }

  var body: some View {
    Section("About this display") {
      NameField(name: engine.library.known.first { $0.id == s.id }?.title ?? s.title, prompt: s.live.fingerprint.name) { engine.rename(s.id, $0 == s.live.fingerprint.name ? "" : $0) }
      LabeledContent("Screen", value: "\(s.live.isVirtual ? "" : s.live.panel.plainName + ", ")\(String(s.live.panel.nativeWidth)) × \(String(s.live.panel.nativeHeight)), up to \(Int(s.live.panel.maxRefresh.rounded())) Hz")
      if s.lightSource == .monitor {
        LabeledContent { Button("Save…", action: save) } label: { Text("Data sheet (EDID)"); Text("What the monitor tells the Mac about itself, serial number included") }
        DisclosureGroup("Monitor codes") {
          LabeledContent {
            HStack {
              TextField("Code", text: $code).labelsHidden().textFieldStyle(.roundedBorder).frame(width: 60).onSubmit(read); Button("Read", action: read).disabled(number == nil)
              TextField("Value", text: $value).labelsHidden().textFieldStyle(.roundedBorder).frame(width: 60); Button("Write…") { asking = true }.disabled(number == nil || Int(value) == nil)
            }.font(.body.monospaced())
          } label: { Text("Code in hex, value"); Text(answer) }
        }
      }
    }
    .confirmationDialog("Write \(value) to code \(code)?", isPresented: $asking) { Button("Write") { if let n = number, let v = Int(value) { engine.writeCode(s, n, v); Task { try? await Task.sleep(for: .milliseconds(300)); read() } } } } message: { Text("A wrong code can switch the monitor off, change its input or reset it. Its own buttons bring it back.") }
  }
  private func read() {
    guard let n = number else { return }
    Task { let r = await engine.readCode(s, n); answer = r.map { "\($0.value) of \($0.maximum)" } ?? "This monitor does not answer to that code" }
  }
  private func save() {
    Task {
      guard let d = await engine.dataSheet(s) else { engine.say("\(s.title) did not hand over its data sheet."); return }
      let p = NSSavePanel(); p.nameFieldStringValue = s.live.fingerprint.name.replacingOccurrences(of: "/", with: "-") + ".edid"; p.allowedContentTypes = [UTType(filenameExtension: "edid") ?? .data]
      if p.runModal() == .OK, let u = p.url { do { try d.write(to: u) } catch { engine.say(error.localizedDescription) } }
    }
  }
}
