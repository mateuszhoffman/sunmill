import CoreGraphics
import Foundation
import SunmillCore
import SunmillHardware

// MARK: Light

public extension DeskEngine {
  /// Moves every display together. Each follows its own curve, so they stay matched.
  func setDesk(_ l: Double, byHand: Bool = true) {
    let l = min(max(l, LightScale.deepest), screens.contains(where: \.canBoost) ? 2 : 1)
    guard l != level else { return }
    level = l; if byHand { handMoved() }
    for s in screens where !s.live.isVirtual && extras(s.id).followsDesk {
      s.light = LightScale.clamp(desk?.curves[s.id]?.display(atDesk: l) ?? l, headroom: s.headroom)
      drive(s); wanted(s)
    }
    lightSettled()
  }

  /// Displays that move when one of them is moved together with the rest.
  var linked: [Screen] { screens.filter { !$0.live.isVirtual && extras($0.id).followsDesk } }

  /// Moves one display and takes the others along, each on its own curve, so they stay matched. Teaches nothing.
  func setTogether(_ s: Screen, _ l: Double) {
    let all = linked, l = LightScale.clamp(l, headroom: s.headroom)
    guard all.count > 1, all.contains(where: { $0.id == s.id }) else { setLight(s, l); return }
    guard l != s.light else { return }
    func curve(_ x: Screen) -> LightCurve { desk?.curves[x.id] ?? LightCurve() }
    let was = curve(s).desk(forDisplay: s.light), a = LightScale.position(s.light), b = LightScale.position(l)
    level = curve(s).desk(forDisplay: l); handMoved()
    for o in all where o.id != s.id {
      if abs(curve(o).display(atDesk: was) - o.light) < 0.03 { o.light = LightScale.clamp(curve(o).display(atDesk: level), headroom: o.headroom) } else {
        // Off its curve, for example dimmed on its own: move by the same share, never jump.
        let p = LightScale.position(o.light); o.light = LightScale.clamp(LightScale.level(at: b < a ? p * b / max(a, 0.001) : p + (1 - p) * (b - a) / max(1 - a, 0.001)), headroom: o.headroom)
      }
      drive(o); wanted(o)
    }
    s.light = l; drive(s); wanted(s)
    lightSettled()
  }

  /// Moves one display on its own, and teaches the desk that this is where it belongs next to the others.
  func setLight(_ s: Screen, _ l: Double) {
    let l = LightScale.clamp(l, headroom: s.headroom)
    guard l != s.light else { return }
    s.light = l; drive(s); wanted(s)
    if (0...1).contains(level), l >= 0, l <= 1 {
      if screens.filter({ !$0.live.isVirtual }).count == 1 { level = l; handMoved() } else { 
        // Taught at the very end, a display could never reach it again.
        level = min(max(level, 0.05), 0.95); editDesk { $0.curves[s.id, default: LightCurve()].learn(desk: level, display: l) }
      }
    }
    lightSettled()
  }

  /// A monitor that has not answered since the Mac woke would otherwise get its old light back.
  private func wanted(_ s: Screen) { if !s.checked, desk?.state.displays[s.id] != nil { editDesk { $0.state.displays[s.id]!.light = s.light } } }

  /// Shows a light without teaching the desk anything. For the Seam, which decides at the end.
  func showLight(_ s: Screen, _ l: Double) { s.light = LightScale.clamp(l, headroom: s.headroom); drive(s) }

  /// The desk at true physical scale, including displays that are switched off.
  var map: DeskMap {
    DeskMap(screens.filter { !$0.live.isVirtual }.map { .init(id: $0.id, points: $0.live.bounds, mm: CGSize(width: $0.live.panel.widthMM, height: $0.live.panel.heightMM)) }
      + switchedOff.map { .init(id: $0.id, points: $0.live.bounds, mm: CGSize(width: $0.live.panel.widthMM, height: $0.live.panel.heightMM)) })
  }

  /// Records a match made by eye on the Seam.
  func match(_ s: Screen, desk d: Double, display: Double) { editDesk { $0.curves[s.id, default: LightCurve()].learn(desk: d, display: display, byEye: true) } }
  func clearMatch(_ s: Screen) { editDesk { $0.curves[s.id] = nil } }
  var isMatchedByEye: Bool { desk?.curves.values.contains(where: \.matchedByEye) ?? false }

  internal func drive(_ s: Screen) {
    let o = LightScale.output(s.light, hasHardware: s.lightSource != .software || (!s.knowsSource && s.link != nil), headroom: s.headroom)
    if let h = o.hardware {
      if s.lightSource == .apple { hw.setAppleLight(s.live.id, max(h, LightScale.appleFloor)) } else { s.link?.write(.brightness, s.backlight(h)) }
    }
    hw.dim(s.live.id, o.software, extras(s.id).picture)
    if s.canBoost { hw.boost(s.live.id, o.boost) }
  }

  /// After the hand stops: save, and check that each monitor really took the value.
  internal func lightSettled() {
    for s in screens where s.lightSource == .monitor {
      confirmTasks[s.id]?.cancel()
      confirmTasks[s.id] = Task {
        try? await Task.sleep(for: .milliseconds(450))
        guard !Task.isCancelled, let link = s.link else { return }
        if await took(link, s) { s.complaint = nil; return }
        guard !Task.isCancelled else { return }
        // A display that just went through a mode change can come back on a new connection.
        await relink(s)
        let fresh = s.link ?? link
        fresh.forget(); fresh.write(.brightness, s.backlight(s.light))
        let ok = await took(fresh, s)
        if !ok { s.brightnessScale = nil }
        if !Task.isCancelled { s.complaint = ok ? nil : "\(s.title) did not accept the brightness" }
      }
    }
    learn()
  }

  /// True when the monitor shows the light it was given. Where it counts further than 100, this also finds out which numbers it takes.
  private func took(_ link: any MonitorDials, _ s: Screen) async -> Bool {
    let m = s.brightnessMax, v = min(max(s.light, 0), 1), sent = s.backlight(v)
    if m == 100 { return await link.confirm(.brightness, sent) }
    guard let r = await link.read(.brightness) else { return false }
    let near = max(2, Double(m) * 0.025)
    if abs(Double(r.value) - v * Double(m)) <= near {
      // Close to zero every scale looks the same, so nothing is learned from that.
      if abs(Double(m - 100)) * v > near { s.brightnessScale = s.brightnessScale ?? min(m, 100) }
      return true
    }
    if s.brightnessScale == nil, abs(r.value - sent) <= 1 { s.brightnessScale = max(m, 100) }
    return false
  }

  func setVolume(_ s: Screen, _ v: Double) {
    guard s.volume != nil else { return }
    let v = min(max(v, 0), 1); s.volume = v; s.muted = v == 0
    s.link?.write(.volume, Int((v * Double(s.volumeMax)).rounded())); learn()
  }

  /// Switches the monitor to another cable. The picture from this Mac may disappear, so nothing is remembered.
  func setInput(_ s: Screen, _ code: Int) {
    if inputHome[s.id] == code { inputHome[s.id] = nil } else if inputHome[s.id] == nil, let i = s.input, i != code { inputHome[s.id] = i }
    s.input = code; s.link?.write(.input, code)
  }

  /// Monitors have their own buttons. Called when the panel opens, so it never shows a stale number.
  func recheckMonitors() async {
    guard !isBusy, trial == nil else { return }
    for s in screens where s.checked {
      if let v = s.volume, let r = await s.link?.read(.volume), r.maximum > 0, s.volume == v { let n = Double(r.value) / Double(r.maximum); if abs(n - v) > 0.011 { s.volume = n; s.muted = n == 0; learn() } }
      if let i = s.input, let r = await s.link?.read(.input), s.input == i, s.inputs.contains(where: { $0.code == r.value & 0xFF }) { s.input = r.value & 0xFF }
    }
    for s in screens where s.lightSource == .apple && s.light >= 0 {
      // Moved by the brightness keys or by the room. That is where it is now, and says nothing about the other displays.
      guard let a = hw.appleLight(s.live.id), abs(a - s.light) > 0.011, max(a, s.light) > LightScale.appleFloor + 0.005 else { continue }
      s.light = a; if linked.count == 1, linked[0].id == s.id { level = a }
      learn()
    }
    // A monitor that kept quiet at first may have been slow, or its own menu may have had this switched off.
    for s in screens where s.checked && s.lightSource == .software {
      guard let b = await s.link?.read(.brightness), b.maximum > 0, !isBusy, trial == nil else { continue }
      s.checked = false; await read(s); drive(s); learn()
    }
    for s in screens where s.lightSource == .monitor && s.light >= 0 {
      let before = s.light
      guard let r = await s.link?.read(.brightness), r.maximum > 0 else { continue }
      // The answer is about the past. If a hand moved the light meanwhile, the hand is right.
      guard s.light == before, !isBusy, trial == nil else { continue }
      let v = Double(r.value) / Double(r.maximum)
      if abs(v - s.light) > 0.011 { setLight(s, v) }
    }
  }
}

// MARK: Size, with automatic revert

public extension DeskEngine {
  func tryOut(_ choice: SizeChoice, on s: Screen) async {
    await tryOut(s, headline: "Keep this size?") {
      let rects = Dictionary(uniqueKeysWithValues: self.screens.map { ($0.id, $0.live.bounds) })
      let main = self.screens.first(where: \.live.isMain)?.id ?? s.id
      var sizes = self.liveState.displays.mapValues(\.size); sizes[s.id] = choice.spec
      let origins = self.desk?.layout(for: sizes) ?? Arrangement.resized(rects, s.id, to: CGSize(width: choice.spec.width, height: choice.spec.height), main: main)
      if choice.spec.viaVirtual { try await self.enterFull(s, choice.spec, origins: origins) }
      else {
        if s.live.mirrorOf != nil { try await self.leaveFull(s) }
        // The safety helper already knows the way back if Sunmill dies here.
        try await self.hw.arrange(self.screens.map { .init($0.drawID, size: $0.id == s.id ? choice.spec : nil, origin: origins[$0.id]) }, hold: .session)
      }
      await self.refresh()
      guard s.live.size.matches(choice.spec) else { throw DisplayError.notHeld("\(s.title) did not switch to that size.") }
    }
  }

  /// Refresh rates the display offers at the size it is running now, fastest first.
  func refreshRates(_ s: Screen) -> [Double] {
    guard s.live.mirrorOf == nil else { return [] }
    let z = s.live.size
    return Set(s.live.modes.filter { $0.width == z.width && $0.height == z.height && $0.pixelWidth == z.pixelWidth && $0.refresh > 0 }.map { ($0.refresh * 100).rounded() / 100 }).sorted(by: >)
  }
  func setRefresh(_ s: Screen, _ hz: Double) async {
    guard let m = s.live.modes.first(where: { $0.width == s.live.size.width && $0.height == s.live.size.height && $0.pixelWidth == s.live.size.pixelWidth && abs($0.refresh - hz) < 0.02 }) else { return }
    await tryOut(s, headline: "Keep \(Int(hz.rounded())) Hz?") {
      try await self.hw.arrange([.init(s.live.id, size: m)], hold: .session); await self.refresh()
      guard abs(s.live.size.refresh - m.refresh) < 0.6 else { throw DisplayError.notHeld("\(s.title) did not switch to that refresh rate.") }
    }
  }
  /// The main display holds the menu bar and new windows. macOS gives that to whichever screen sits at zero.
  func makeMain(_ s: Screen) async {
    let zero = s.live.bounds.origin
    await tryOut(s, headline: "Keep this as the main display?") {
      try await self.hw.arrange(self.screens.map { .init($0.drawID, origin: Spot(Int($0.live.bounds.minX - zero.x), Int($0.live.bounds.minY - zero.y))) }, hold: .session)
    }
  }
  func setColor(_ s: Screen, _ path: String) async {
    guard hw.setProfile(path, on: s.live.id) else { notice = Notice(kind: .problem, text: "macOS did not accept that color profile."); return }
    await refresh(); learn()
  }

  /// Applies a change, then waits to be told it is fine. Silence means no.
  internal func tryOut(_ s: Screen, headline: String, _ change: () async throws -> Void) async {
    guard trial == nil else { return }
    let base = liveState
    guard safety.hold(net(deadline: now().addingTimeInterval(patience + 6), baseline: base)) else { notice = Notice(kind: .problem, text: Self.noHelper); return }
    trial = Trial(baseline: base, patience: patience); trialChange = Change(screen: s.id, title: s.title, headline: headline)
    do {
      try await deliberately { try await change(); await refresh() }
      trial?.applied(at: now())
      trialTask = Task { [patience] in
        try? await Task.sleep(for: .seconds(patience))
        guard !Task.isCancelled, let base = self.trial?.tick(at: self.now().addingTimeInterval(0.05)) else { return }
        await self.endTrial(restoring: base, Notice(kind: .info, text: "Nobody answered, so \(s.title) went back"))
      }
    } catch {
      let base = trial?.applyFailed() ?? base
      await endTrial(restoring: base, Notice(kind: .problem, text: error.localizedDescription))
    }
  }

  func keep() async {
    guard trial?.keep(at: now()) == true else { return }
    trialTask?.cancel()
    try? await deliberately {
      // Now make it stay the way System Settings would. Full size cannot: it lives as long as Sunmill does.
      let direct = screens.filter { $0.live.mirrorOf == nil && !$0.live.isVirtual }
      if !screens.contains(where: { $0.live.mirrorOf != nil }) {
        try await hw.arrange(direct.map { .init($0.live.id, size: $0.live.size, origin: $0.state.origin) }, hold: .permanent)
      }
      await refresh()
    }
    undo = nil; trial = nil; trialChange = nil; learn(); updateSafety()
  }

  func putTrialBack() async {
    guard let base = trial?.putBack() else { return }
    trialTask?.cancel()
    await endTrial(restoring: base, nil)
  }

  private func endTrial(restoring base: DeskState, _ n: Notice?) async {
    try? await deliberately { undo?(); undo = nil; await refresh(); await apply(base) }
    trial = nil; trialChange = nil
    if let n { notice = n }
    learn(); updateSafety()
  }
}

// MARK: Scenes

public extension DeskEngine {
  var scenes: [DeskScene] { desk?.scenes ?? [] }

  @discardableResult func saveScene(_ name: String) -> DeskScene {
    let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
    var scene = DeskScene(name: clean.isEmpty ? "Scene \(scenes.count + 1)" : clean, state: liveState)
    for id in scene.state.displays.keys { scene.state.displays[id]!.picture = extras(id).picture }
    if let old = scenes.first(where: { $0.name.localizedCaseInsensitiveCompare(scene.name) == .orderedSame }) { scene.id = old.id }
    editDesk { d in if let i = d.scenes.firstIndex(where: { $0.id == scene.id }) { d.scenes[i] = scene } else { d.scenes.append(scene) } }
    return scene
  }
  func recall(_ scene: DeskScene) async {
    guard trial == nil else { return }
    try? await deliberately { level = scene.state.level; for (id, w) in scene.state.displays { if let p = w.picture { editExtras(id) { $0.picture = p } } }; for s in screens { drive(s) }; await refresh(); await apply(scene.state) }
    learn(); updateSafety()
  }
  func deleteScene(_ id: UUID) { editDesk { $0.scenes.removeAll { $0.id == id } } }
  func renameScene(_ id: UUID, _ name: String) { editDesk { d in if let i = d.scenes.firstIndex(where: { $0.id == id }) { d.scenes[i].name = name } } }
  /// The scene the desk is in right now, if any.
  var currentScene: UUID? {
    scenes.first { sc in
      sc.state.displays.allSatisfy { id, w in
        guard let s = screens.first(where: { $0.id == id }) else { return true }
        return s.live.size.matches(w.size) && w.origin == Spot(Int(s.live.bounds.minX), Int(s.live.bounds.minY)) && w.rotation == s.live.rotation && (w.colorProfile == nil || w.colorProfile == s.live.colorProfile) && (w.light.map { abs($0 - s.light) < 0.012 } ?? true) && (w.picture == nil || w.picture == extras(id).picture) && (w.volume == nil || s.volume.map { abs($0 - w.volume!) < 0.012 } ?? true)
      }
    }?.id
  }
}

// MARK: Command line and shortcuts

public extension DeskEngine {
  func find(_ name: String) -> Screen? {
    screens.first { $0.title.localizedCaseInsensitiveCompare(name) == .orderedSame } ?? screens.first { $0.title.localizedCaseInsensitiveContains(name) }
  }
  func answer(_ r: Request) async -> Reply {
    guard r.isUsable else { return Reply(ok: false, text: "That number is out of range.") }
    func percent(_ l: Double) -> String { l < 0 ? "\(Int((l * 100).rounded())) (software)" : "\(Int((l * 100).rounded()))" }
    switch r.verb {
    case .status:
      var lines = ["Desk: \(desk?.name ?? "unknown")", "Light: \(percent(level))"]
      for s in screens {
        let z = s.live.size
        lines.append("  \(s.title): light \(percent(s.light)), \(z.width)x\(z.height)\(z.isSharp ? " sharp" : "")\(z.viaVirtual ? " via virtual screen" : "") at \(Int(z.refresh.rounded())) Hz" + (s.volume.map { ", volume \(percent($0))" } ?? ""))
      }
      for o in switchedOff { lines.append("  \(o.title): switched off") }
      return Reply(ok: true, text: lines.joined(separator: "\n"))
    case .light:
      guard let v = r.value else { return Reply(ok: false, text: "Give a number from -100 to 100.") }
      if let t = r.target { guard let s = find(t) else { return Reply(ok: false, text: "No display called \(t).") }; setLight(s, v / 100); return Reply(ok: true, text: "\(s.title): \(percent(s.light))") }
      setDesk(v / 100); return Reply(ok: true, text: "Desk: \(percent(level))")
    case .scenes: return Reply(ok: true, text: scenes.isEmpty ? "No scenes yet." : scenes.map(\.name).joined(separator: "\n"))
    case .scene:
      guard let s = scenes.first(where: { $0.name.localizedCaseInsensitiveCompare(r.target ?? "") == .orderedSame }) else { return Reply(ok: false, text: "No scene called \(r.target ?? "that") on this desk.") }
      await recall(s); return Reply(ok: true, text: s.name)
    case .saveScene: return Reply(ok: true, text: "Saved \(saveScene(r.target ?? "").name)")
    case .size:
      guard let t = r.target, let s = find(t), let w = r.value.map({ Int($0) }) else { return Reply(ok: false, text: "Give a display and a width, for example: size Dell 2560") }
      guard let c = s.choices.first(where: { $0.spec.width == w }) else { return Reply(ok: false, text: "\(s.title) offers: " + s.choices.map { String($0.spec.width) }.joined(separator: ", ")) }
      await tryOut(c, on: s)
      return trial == nil ? Reply(ok: false, text: notice?.text ?? "That did not work.") : Reply(ok: true, text: "Switched. It goes back in \(Int(patience)) seconds unless you run: sunmill keep")
    case .off:
      guard let s = r.target.flatMap(find) else { return Reply(ok: false, text: "No display called \(r.target ?? "that").") }
      await setConnected(s, false); let off = switchedOff.contains { $0.id == s.id }; return Reply(ok: off, text: off ? "\(s.title) is off. Turn it on with: sunmill on" : notice?.text ?? "That did not work.")
    case .on:
      let all = switchedOff; guard !all.isEmpty else { return Reply(ok: true, text: "Every display is on.") }
      for o in all where r.target.map({ o.title.localizedCaseInsensitiveContains($0) }) ?? true { await reconnect(o.id) }
      return Reply(ok: switchedOff.isEmpty, text: switchedOff.isEmpty ? "On." : notice?.text ?? "Some displays are still off.")
    case .rotate, .main:
      guard let s = r.target.flatMap(find) else { return Reply(ok: false, text: "No display called \(r.target ?? "that").") }
      if r.verb == .main { await makeMain(s) } else {
        guard let d = r.value.map({ Int($0) }), [0, 90, 180, 270].contains(d) else { return Reply(ok: false, text: "Rotation is 0, 90, 180 or 270.") }
        await rotate(s, d)
      }
      return trial == nil ? Reply(ok: false, text: notice?.text ?? "That did not work.") : Reply(ok: true, text: "Switched. It goes back in \(Int(patience)) seconds unless you run: sunmill keep")
    case .keep: let had = trial != nil; await keep(); return Reply(ok: had, text: had ? "Kept." : "Nothing is waiting.")
    case .putBack: let had = trial != nil; await putTrialBack(); return Reply(ok: had, text: had ? "Put back." : "Nothing is waiting.")
    case .group:
      guard let g = groups.first(where: { $0.name.localizedCaseInsensitiveCompare(r.target ?? "") == .orderedSame }), let v = r.value else { return Reply(ok: false, text: groups.isEmpty ? "There are no groups yet. Make one in Settings." : "Groups: " + groups.map(\.name).joined(separator: ", ")) }
      setGroup(g, v / 100); return Reply(ok: true, text: "\(g.name): \(percent(level(g)))")
    case .refresh:
      guard let s = r.target.flatMap(find), let v = r.value else { return Reply(ok: false, text: "No display called \(r.target ?? "that").") }
      let all = refreshRates(s)
      guard let hz = all.min(by: { abs($0 - v) < abs($1 - v) }), abs(hz - v) < 1 else { return Reply(ok: false, text: "\(s.title) offers: " + all.map { $0.formatted() }.joined(separator: ", ")) }
      await setRefresh(s, hz)
      return trial == nil ? Reply(ok: false, text: notice?.text ?? "That did not work.") : Reply(ok: true, text: "Switched. It goes back in \(Int(patience)) seconds unless you run: sunmill keep")
    case .hdr:
      guard let s = r.target.flatMap(find) else { return Reply(ok: false, text: "No display called \(r.target ?? "that").") }
      guard s.live.hdrSupported == true else { return Reply(ok: false, text: "\(s.title) does not offer HDR right now.") }
      await setHDR(s, r.value == 1)
      return trial == nil ? Reply(ok: false, text: notice?.text ?? "That did not work.") : Reply(ok: true, text: "Switched. It goes back in \(Int(patience)) seconds unless you run: sunmill keep")
    case .black:
      guard let s = r.target.flatMap(find) else { return Reply(ok: false, text: "No display called \(r.target ?? "that").") }
      setBlack(s, r.value == 1); return Reply(ok: true, text: s.isBlack ? "\(s.title) is black. Click it to bring it back." : "\(s.title) is visible.")
    case .mirror:
      guard let s = r.target.flatMap(find) else { return Reply(ok: false, text: "No display called \(r.target ?? "that").") }
      if r.key?.lowercased() == "off" { await stopCopying(s) } else {
        guard let o = r.key.flatMap(find), o.id != s.id else { return Reply(ok: false, text: "No display called \(r.key ?? "that").") }
        await copy(o, onto: s)
      }
      let on = s.live.copies != nil; return Reply(ok: on == (r.key?.lowercased() != "off"), text: on ? "\(s.title) repeats another display." : "\(s.title) shows its own picture.")
    case .set:
      guard let s = r.target.flatMap(find) else { return Reply(ok: false, text: "No display called \(r.target ?? "that").") }
      guard let v = r.value else { return Reply(ok: false, text: "Give a number.") }
      return set(s, r.key ?? "", v)
    case .dark, .night, .awake, .copy, .share, .clean: return Reply(ok: false, text: "Only the app itself can do that.")
    case .rescue: await rescue(); return Reply(ok: true, text: "All screens on and bright.")
    }
  }

  private func set(_ s: Screen, _ key: String, _ v: Double) -> Reply {
    let part = v / 100, dials: [String: MonitorLink.Control] = ["contrast": .contrast, "sharpness": .sharpness, "red": .red, "green": .green, "blue": .blue]
    if let c = dials[key] {
      guard s.dials[c] != nil else { return Reply(ok: false, text: "\(s.title) has no \(key) control. Try warmth, midtones or tone.") }
      setDial(s, c, part); return Reply(ok: true, text: "\(s.title): \(key) \(Int((s.dials[c]! * 100).rounded()))")
    }
    var p = extras(s.id).picture
    if ["warmth", "midtones", "tone"].contains(key), let why = whyNoPicture(s) { return Reply(ok: false, text: why) }
    switch key {
    case "volume": guard s.volume != nil else { return Reply(ok: false, text: "\(s.title) has no volume control.") }; setVolume(s, part)
    case "input": guard s.inputs.contains(where: { $0.code == Int(v) }) else { return Reply(ok: false, text: "\(s.title) has: " + s.inputs.map { "\($0.code) \(inputName(s, $0))" }.joined(separator: ", ")) }; setInput(s, Int(v))
    case "preset": guard s.colorPresets.contains(Int(v)) else { return Reply(ok: false, text: "\(s.title) has: " + s.colorPresets.map { "\($0) \(MonitorLink.presetName($0))" }.joined(separator: ", ")) }; setColorPreset(s, Int(v))
    case "warmth": p.warmth = part; setPicture(s, p)
    case "midtones": p.midtones = part; setPicture(s, p)
    case "tone": p.contrast = part; setPicture(s, p)
    case "corners": setCorners(s, v)
    default: return Reply(ok: false, text: "Use contrast, sharpness, red, green, blue, volume, input, preset, warmth, midtones, tone or corners.")
    }
    return Reply(ok: true, text: "\(s.title): \(key) \(Int(v))")
  }
}
