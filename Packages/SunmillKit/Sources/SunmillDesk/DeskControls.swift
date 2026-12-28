import CoreGraphics
import Foundation
import SunmillCore
import SunmillHardware

// MARK: What someone chose for one display

public extension DeskEngine {
  /// A problem worth telling, from outside the engine.
  /// Called when the menu closes. What was said has been read; only a question stays.
  func noticeRead() { if let n = notice, n.action == nil { notice = nil } }
  func say(_ text: String) { notice = Notice(kind: .problem, text: text) }
  /// Something only the person can do. It stays until it is done.
  func ask(_ text: String, _ action: Notice.Action) { notice = Notice(kind: .info, text: text, action: action) }
  func answered(_ action: Notice.Action) { if notice?.action == action { notice = nil } }
  func extras(_ id: UUID) -> DisplayExtras { library.extras?[id] ?? DisplayExtras() }
  func editExtras(_ id: UUID, _ change: (inout DisplayExtras) -> Void) {
    var e = extras(id); change(&e)
    if e != extras(id) { library.extras = (library.extras ?? [:]).merging([id: e]) { $1 }; saveSoon() }
  }

  /// Contrast, midtones, warmth and color, made by the Mac.
  func setPicture(_ s: Screen, _ p: Tuning) { editExtras(s.id) { $0.picture = p.safe }; drive(s) }
  func copyPictureToAll(from s: Screen) { let p = extras(s.id).picture; for o in screens where o.id != s.id && !o.live.isVirtual { setPicture(o, p) } }
  /// At full size the panel shows a hidden screen, and macOS gives those no color table.
  func canAdjustPicture(_ s: Screen) -> Bool { s.live.mirrorOf == nil && s.live.copies == nil && hw.canTint(s.live.id) }
  /// Why there are no picture controls, in words for whoever is looking for them.
  func whyNoPicture(_ s: Screen) -> String? {
    if canAdjustPicture(s) { return nil }
    if s.live.copies != nil { return "\(s.title) repeats another display, so its picture follows that one." }
    if s.live.mirrorOf != nil { return "Not available while this display runs at a full size of its own." }
    return s.live.isRemote ? "macOS sends this picture on by itself and takes no color changes for it." : "macOS ignores color changes for this display on Macs with this chip. Dimming still works."
  }

  func setCorners(_ s: Screen, _ r: Double) { editExtras(s.id) { $0.corners = min(max(r, 0), 60) }; hw.corners(s.drawID, extras(s.id).corners) }
  func setBlack(_ s: Screen, _ on: Bool) {
    s.isBlack = on; hw.black(s.drawID, on) { [weak self, weak s] in if let self, let s { setBlack(s, false) } }
  }
  internal func dress(_ s: Screen) {
    drive(s); let r = extras(s.id).corners
    if r > 0 { hw.corners(s.drawID, r) }
    if s.isBlack { setBlack(s, true) }
  }

  func shownInputs(_ s: Screen) -> [MonitorLink.Input] { let h = extras(s.id).hiddenInputs; return s.inputs.filter { !h.contains($0.code) || $0.code == s.input } }
  func inputName(_ s: Screen, _ i: MonitorLink.Input) -> String { extras(s.id).inputNames[i.code] ?? i.name }

  /// Adds a size by its width. The height follows the panel's shape.
  func addSize(_ s: Screen, width: Int) async -> String? {
    guard hw.canMirror, !s.live.fingerprint.isBuiltin, !s.live.isVirtual, !s.live.isRemote else { return "This display cannot take sizes of its own." }
    let w = width / 8 * 8
    guard w >= 640, w * 2 <= 8192 else { return "Give a width between 640 and 4096." }
    if !s.choices.contains(where: { $0.spec.width == w }) { editExtras(s.id) { $0.sizes.append(w); $0.sizes.sort() }; await refresh() }
    return nil
  }
  func removeSize(_ s: Screen, width: Int) async { editExtras(s.id) { $0.sizes.removeAll { $0 == width } }; await refresh() }
}

// MARK: The monitor's own dials

public extension DeskEngine {
  static let dialOrder: [MonitorLink.Control] = [.contrast, .sharpness, .red, .green, .blue]

  internal func readDials(_ s: Screen) async {
    guard let link = s.link else { return }
    for c in Self.dialOrder {
      guard let r = await link.read(c), r.maximum > 0 else { s.dials[c] = nil; continue }
      s.dialMax[c] = r.maximum; s.dials[c] = min(1, Double(r.value) / Double(r.maximum))
    }
    s.canStandBy = await link.read(.power) != nil
    s.colorPreset = await link.read(.preset)?.value
    s.colorPresets = s.colorPreset == nil ? [] : await link.listed(.preset)
  }
  func setDial(_ s: Screen, _ c: MonitorLink.Control, _ v: Double) {
    guard s.dials[c] != nil, let m = s.dialMax[c] else { return }
    s.dials[c] = min(max(v, 0), 1)
    if let k = m == 100 ? 100 : s.dialScale[c] { s.link?.write(c, Int((s.dials[c]! * Double(k)).rounded())); return }
    // Until it is known what the monitor accepts, one careful write at a time. The newest value goes out at the end.
    if s.dialsLearning.insert(c).inserted { Task { await learnScale(s, c, m); s.dialsLearning.remove(c) } }
  }
  /// Finds out whether a dial takes the numbers it reports. The smaller guess goes first, because too much is worse than too little.
  internal func learnScale(_ s: Screen, _ c: MonitorLink.Control, _ m: Int) async {
    guard let link = s.link, let start = await link.read(c) else { return }
    let v = s.dials[c] ?? 0, want = v * Double(m), near = max(2, Double(m) * 0.02)
    for k in [min(m, 100), max(m, 100)] {
      let x = Int((v * Double(k)).rounded()); link.write(c, x)
      for _ in 0..<6 {
        try? await Task.sleep(for: dialPause)
        guard let r = await link.read(c) else { continue }
        if abs(Double(r.value) - want) <= near {
          // Near zero both scales look the same, so nothing is learned from that.
          if abs(Double(m - 100)) * v > near { s.dialScale[c] = k }
          if let now = s.dials[c], now != v { if s.dialScale[c] != nil { setDial(s, c, now) } else { await learnScale(s, c, m) } }
          return
        }
        if r.value == x, x != start.value { break }
      }
    }
    if let r = await link.read(c) { s.dials[c] = min(1, Double(r.value) / Double(m)) }
    notice = Notice(kind: .problem, text: "\(s.title) did not take that \(c.name).")
  }
  func setColorPreset(_ s: Screen, _ v: Int) {
    s.colorPreset = v; s.link?.write(.preset, v)
    // A preset moves the color channels too.
    Task { try? await Task.sleep(for: .seconds(1)); await readDials(s) }
  }
  /// Puts the monitor itself to sleep. Never the last one that is on.
  func standBy(_ s: Screen) {
    guard screens.filter({ !$0.live.isVirtual && !$0.isBlack }).count > 1 else { notice = Notice(kind: .problem, text: "This is the only screen left on, so it stays on."); return }
    s.link?.write(.power, 4); notice = Notice(kind: .info, text: "\(s.title) is on standby. Its own button wakes it.")
  }
  func wake(_ s: Screen) { s.link?.write(code: MonitorLink.Control.power.rawValue, 1) }
  func dataSheet(_ s: Screen) async -> Data? { await s.link?.dataSheet() }
  func readCode(_ s: Screen, _ c: UInt8) async -> MonitorLink.Reading? { await s.link?.read(code: c) }
  func writeCode(_ s: Screen, _ c: UInt8, _ v: Int) { s.link?.write(code: c, v) }
}

// MARK: Modes, HDR and color formats

public extension DeskEngine {
  /// Everything macOS lists for a display, including blurry sizes and other shapes.
  func allModes(_ s: Screen) -> [SizeSpec] {
    var best: [String: SizeSpec] = [:]
    for m in s.live.modes { let k = "\(m.width)x\(m.height)/\(m.pixelWidth)"; if (best[k]?.refresh ?? -1) < m.refresh { best[k] = m } }
    return best.values.sorted { ($0.width, $0.height, $0.pixelWidth) > ($1.width, $1.height, $1.pixelWidth) }
  }
  func setMode(_ s: Screen, _ m: SizeSpec) async { await tryOut(SizeLadder.describe(m, panel: s.live.panel), on: s) }

  /// Gives every other display the size whose text comes out closest to this one's.
  func matchTextSize(to s: Screen) async {
    let mm = s.currentChoice.textMM
    var want: [UUID: SizeSpec] = [:]
    for o in screens where o.id != s.id && !o.live.isVirtual && o.live.mirrorOf == nil {
      if let c = SizeLadder.matching(mm, in: o.choices.filter { !$0.spec.viaVirtual }), c.id != o.currentChoice.id { want[o.id] = c.spec }
    }
    guard !want.isEmpty else { notice = Notice(kind: .info, text: "Text is already as close in size as these displays allow"); return }
    var rects = Dictionary(uniqueKeysWithValues: screens.map { ($0.id, $0.live.bounds) }), origins: [UUID: Spot] = [:]
    let main = screens.first(where: \.live.isMain)?.id ?? s.id
    for (id, z) in want {
      origins = Arrangement.resized(rects, id, to: CGSize(width: z.width, height: z.height), main: main)
      for (k, o) in origins { rects[k]?.origin = CGPoint(x: o.x, y: o.y) }
      rects[id]?.size = CGSize(width: z.width, height: z.height)
    }
    await tryOut(s, headline: "Keep these sizes?") { try await self.hw.arrange(self.screens.map { .init($0.drawID, size: want[$0.id], origin: origins[$0.id]) }, hold: .session) }
  }

  func setHDR(_ s: Screen, _ on: Bool) async {
    await tryOut(s, headline: on ? "Keep HDR on?" : "Keep HDR off?") {
      self.hw.setHDR(s.live.id, on); try await Task.sleep(for: .seconds(1)); await self.refresh()
      if let now = s.live.hdrOn, now != on { throw DisplayError.notHeld("\(s.title) did not switch HDR.") }
    }
  }
  func presets(_ s: Screen) -> (names: [String], active: Int) { hw.presets(s.live.id) }
  func setPreset(_ s: Screen, _ i: Int) { if !hw.setPreset(s.live.id, i) { notice = Notice(kind: .problem, text: "macOS did not accept that preset.") } }

  func colorModes(_ s: Screen) -> [ColorMode] { s.live.isVirtual || s.live.mirrorOf != nil ? [] : hw.colorModes(s.live.id) }
  func setColorMode(_ s: Screen, _ m: ColorMode) async {
    let was = colorModes(s).first(where: \.isCurrent)
    await tryOut(s, headline: "Keep this color mode?") {
      guard self.hw.setColorMode(s.live.id, m.id) else { throw DisplayError.refused("macOS kept its own color mode for \(s.title).") }
      self.undo = { if let was { _ = self.hw.setColorMode(s.live.id, was.id) } }
    }
  }
}

// MARK: Places, mirroring, groups

public extension DeskEngine {
  private var rects: [UUID: CGRect] { Dictionary(uniqueKeysWithValues: screens.map { ($0.id, $0.live.bounds) }) }
  private var mainID: UUID? { screens.first(where: \.live.isMain)?.id }

  func place(_ s: Screen, _ side: Side, of o: Screen) async { await settle(Arrangement.beside(rects, s.id, side, of: o.id, main: mainID ?? o.id)) }
  func drop(_ s: Screen, at p: CGPoint) async { await settle(Arrangement.dropped(rects, s.id, at: p, main: mainID ?? s.id)) }
  private func settle(_ o: [UUID: Spot]) async {
    guard trial == nil, !isCopying else { return }
    do { try await deliberately { try await hw.arrange(screens.map { .init($0.drawID, origin: o[$0.id]) }, hold: .permanent); await refresh() }; learn() }
    catch { notice = Notice(kind: .problem, text: error.localizedDescription) }
  }

  var isCopying: Bool { screens.contains { $0.live.copies != nil } }
  /// Shows one display's picture on another. Ends when asked, or when Sunmill quits.
  func copy(_ source: Screen, onto s: Screen) async {
    guard trial == nil, source.id != s.id else { return }
    guard safety.hold(net()) else { notice = Notice(kind: .problem, text: Self.noHelper); return }
    do { try await deliberately { if s.live.mirrorOf != nil { try await leaveFull(s) }; try await hw.mirror(s.live.id, onto: source.drawID); ourCopies.insert(s.id); await refresh() } }
    catch { notice = Notice(kind: .problem, text: error.localizedDescription) }
    updateSafety()
  }
  func stopCopying(_ s: Screen) async {
    do {
      try await deliberately {
        try await hw.mirror(s.live.id, onto: nil); ourCopies.remove(s.id); await refresh()
        if !isCopying, let want = desk?.state { await apply(want) }
      }
    } catch { notice = Notice(kind: .problem, text: error.localizedDescription) }
    updateSafety()
  }

  var groups: [DisplayGroup] { library.groups ?? [] }
  func saveGroup(_ g: DisplayGroup) {
    var all = groups; if let i = all.firstIndex(where: { $0.id == g.id }) { all[i] = g } else { all.append(g) }
    library.groups = all; saveSoon()
  }
  func deleteGroup(_ id: UUID) { library.groups = groups.filter { $0.id != id }; groupLevels[id] = nil; saveSoon() }
  func members(_ g: DisplayGroup) -> [Screen] { screens.filter { g.members.contains($0.id) && !$0.live.isVirtual } }
  func level(_ g: DisplayGroup) -> Double {
    if let l = groupLevels[g.id] { return l }
    let m = members(g); return m.isEmpty ? 0 : m.map(\.light).reduce(0, +) / Double(m.count)
  }
  /// Moves a group together, each display on its own curve.
  func setGroup(_ g: DisplayGroup, _ l: Double) {
    let l = min(max(l, LightScale.deepest), 1); groupLevels[g.id] = l
    for s in members(g) { s.light = LightScale.clamp(desk?.curves[s.id]?.display(atDesk: l) ?? l, headroom: s.headroom); drive(s) }
    lightSettled()
  }
}
