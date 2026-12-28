import CoreGraphics
import Foundation
import SunmillCore
import SunmillHardware
import Observation
import os

/// The desk engine. One instance owns every change Sunmill makes to a display.
@MainActor @Observable public final class DeskEngine {
  public struct SwitchedOff: Identifiable, Equatable { public var id: UUID, display: CGDirectDisplayID, title: String, live: LiveDisplay }
  public struct Change { public var screen: UUID, title: String, headline: String }

  public private(set) var screens: [Screen] = []
  public private(set) var desk: Desk?
  public internal(set) var level: Double = 0.5
  public internal(set) var notice: Notice?
  public internal(set) var trial: Trial<DeskState>?
  public internal(set) var trialChange: Change?
  public private(set) var switchedOff: [SwitchedOff] = []
  /// Something is being applied right now. Controls that would collide wait.
  public private(set) var isBusy = false
  public private(set) var isReady = false
  public internal(set) var library: Library
  /// Where each group's own slider stands.
  public internal(set) var groupLevels: [UUID: Double] = [:]
  /// Called when a display joins a desk that was already running.
  @ObservationIgnored public var arrived: ((UUID) -> Void)?
  public private(set) var lastRestore: Date?

  @ObservationIgnored let hw: any DeskHardware
  @ObservationIgnored private let store: Store
  @ObservationIgnored let safety: any SafetyNetHolder
  @ObservationIgnored var judge = ChangeJudge()
  @ObservationIgnored let now: () -> Date
  @ObservationIgnored private var settleTask: Task<Void, Never>?
  @ObservationIgnored private var saveTask: Task<Void, Never>?
  @ObservationIgnored private var checkTask: Task<Void, Never>?
  /// Undoes what a restored desk alone would not, such as a color format.
  @ObservationIgnored var undo: (() -> Void)?
  @ObservationIgnored var trialTask: Task<Void, Never>?
  @ObservationIgnored var confirmTasks: [UUID: Task<Void, Never>] = [:]
  @ObservationIgnored var handTask: Task<Void, Never>?
  @ObservationIgnored var habitTask: Task<Void, Never>?
  @ObservationIgnored var fadeTask: Task<Void, Never>?
  /// After a change by hand, learned light keeps still for an hour.
  @ObservationIgnored var heldUntil: Date?
  /// How long a level must rest before it counts as a decision.
  @ObservationIgnored let habitDelay: Duration
  /// The screen an audience sees, while one is being shared.
  public internal(set) var sharedDisplay: CGDirectDisplayID?
  @ObservationIgnored var asleep = false
  @ObservationIgnored private var again = false
  /// Set after a wake: once the desk is back, move on to the light that suits the hour.
  @ObservationIgnored private var habitDue = true
  @ObservationIgnored private var deskWatched: UUID?
  @ObservationIgnored private var waits = 0
  @ObservationIgnored private var darkTries = 0
  /// Displays whose remembered size this dock or cable cannot carry, with the size they run at meanwhile.
  @ObservationIgnored private var stuckSizes: [UUID: SizeSpec] = [:]
  /// Displays told by Sunmill to repeat another one. Mirroring set up elsewhere is left alone.
  @ObservationIgnored var ourCopies: Set<UUID> = []
  @ObservationIgnored private var storeIsReadOnly = false
  /// Off for one launch after a crash, so a full-size screen can never cause a crash loop.
  @ObservationIgnored public var restoresFullSize = true
  @ObservationIgnored private var fullKeys: [UUID: UUID] = [:]
  @ObservationIgnored private var inputCache: [UUID: [MonitorLink.Input]] = [:]
  /// How long displays must stay quiet before acting. Docks bring screens up one by one.
  @ObservationIgnored let settleDelay: Duration
  @ObservationIgnored let recheckDelay: Duration
  /// Monitors wake and dock one after another, so half a desk is not a new desk until it has stayed that way.
  @ObservationIgnored let newDeskDelay: Duration
  @ObservationIgnored private var strangers: (members: Set<UUID>, since: ContinuousClock.Instant)?
  @ObservationIgnored let patience: TimeInterval
  @ObservationIgnored var dialPause = Duration.milliseconds(180)
  /// The input each monitor showed before Sunmill switched it, so there is a way back without a picture.
  @ObservationIgnored var inputHome: [UUID: Int] = [:]
  static let noHelper = "Sunmill could not start the part that restores your screens after a crash, so it changed nothing. Installing Sunmill again fixes that."
  static let log = Logger(subsystem: "io.github.mateuszhoffman.sunmill", category: "desk")

  public init(hardware: any DeskHardware, store: Store = .standard(), safety: any SafetyNetHolder, settleDelay: Duration = .milliseconds(700),
              recheckDelay: Duration = .seconds(3), newDeskDelay: Duration = .seconds(10), habitDelay: Duration = .seconds(20), patience: TimeInterval = 12, now: @escaping () -> Date = Date.init) {
    hw = hardware; self.store = store; self.safety = safety; self.settleDelay = settleDelay; self.recheckDelay = recheckDelay; self.newDeskDelay = newDeskDelay; self.habitDelay = habitDelay
    self.patience = patience; self.now = now
    let (lib, how) = store.load()
    library = lib
    switch how {
    case .fresh, .ok: break
    case .recoveredFromBackup: notice = Notice(kind: .info, text: "Your saved desks were damaged. Sunmill used the last good copy.")
    case .unreadable: notice = Notice(kind: .problem, text: "Your saved desks could not be read. The file was kept, and Sunmill started fresh.")
    case .tooNew: storeIsReadOnly = true; notice = Notice(kind: .problem, text: "Your desks were saved by a newer Sunmill, so nothing new will be remembered.")
    }
  }

  public func start() async {
    hw.listen { [weak self] in self?.heard($0) }
    judge.disturbance(at: now())
    for v in library.virtualScreens where v.isOn { await bringUp(v) }
    await reconcile()
    isReady = true
  }

  // MARK: Listening

  func heard(_ e: HardwareEvent) {
    Self.log.info("event \(String(describing: e), privacy: .public), asleep \(self.asleep)")
    switch e {
    case .slept: asleep = true; settleTask?.cancel(); checkTask?.cancel()
    case .woke:
      asleep = false; habitDue = true; judge.disturbance(at: now())
      for s in screens { s.link?.forget(); s.checked = false; s.hasDials = false }
      settle()
    case .displaysChanged: if !asleep { settle() } else if !switchedOff.isEmpty { Task { await lightUpIfDark() } }
    }
  }

  private func settle(after delay: Duration? = nil) {
    settleTask?.cancel()
    settleTask = Task { [settleDelay] in
      try? await Task.sleep(for: delay ?? settleDelay)
      if !Task.isCancelled { await reconcile() }
    }
  }

  /// A display that was switched off comes back when the last lit one goes away, or the Mac would be left without a picture.
  private func lightUpIfDark() async {
    guard !switchedOff.isEmpty, await hw.unready().isEmpty, !(await hw.snapshot()).contains(where: { !$0.isVirtual }) else { darkTries = 0; return }
    Self.log.info("no display left, switching the others on")
    for o in switchedOff { do { try await hw.setConnected(o.display, true); switchedOff.removeAll { $0.id == o.id } } catch { Self.log.error("could not switch a display on") } }
    judge.disturbance(at: now()); darkTries += 1
    if !asleep, darkTries < 5 { settle(after: switchedOff.isEmpty ? nil : .seconds(2)) }
    updateSafety()
  }

  /// Looks at what is connected, works out which desk this is, and either puts it back or learns from it.
  public func reconcile() async {
    if asleep { return }
    if isBusy || trial != nil { again = true; return }
    isBusy = true
    // Not ready is not gone. Ask again shortly, and give up after a while in case a display really is stuck.
    hw.reapplyDimming() // macOS drops color tables whenever displays change, so nothing should flash while the rest is worked out
    let waiting = await hw.unready()
    if waiting.isEmpty { if waits > 0 { judge.disturbance(at: now()) }; waits = 0 } else if waits < 40 {
      waits += 1; isBusy = false; again = false
      Self.log.info("waiting for \(waiting.count) displays to wake")
      return settle(after: max(settleDelay, .milliseconds(500)))
    }
    await lightUpIfDark()
    let before = Set(screens.map(\.id)), changed = await refresh()
    defer { if isReady { for s in screens where !before.contains(s.id) { arrived?(s.id) } } }
    if changed { for s in screens { dress(s) } }
    // While one display repeats another, places and sizes are not what this desk normally looks like.
    if isCopying {
      if changed || screens.contains(where: { !$0.checked }) { await readMonitors() }
      isBusy = false; if screens.contains(where: { !$0.checked && !$0.live.isVirtual }) { settle(after: max(settleDelay, .milliseconds(900))) }
      return
    }
    guard !screens.isEmpty else { isBusy = false; return }
    if changed { judge.disturbance(at: now()); await readMonitors() }
    else if screens.contains(where: { !$0.checked }) { await readMonitors() }

    let unanswered = screens.contains { !$0.checked && !$0.live.isVirtual }
    if unanswered, desk == nil || desk!.members != members, library.desk(for: members) == nil {
      // A desk is only learned once every monitor has said how bright it is.
    } else if desk == nil || desk!.members != members {
      if library.desk(for: members) != nil || library.desks.isEmpty || hasSettled(members) { strangers = nil; await enterDesk() }
    }
    else if judge.verdict(at: now()) == .restore { await putBack() }
    else { learn() }
    isBusy = false
    if desk != nil, deskWatched != desk!.id { deskWatched = desk!.id; watchHabit() }
    if habitDue, !unanswered, trial == nil { habitDue = false; followHabit(slowly: false) }
    if again { again = false; settle() } else if unanswered { settle(after: max(settleDelay, .milliseconds(900))) }
  }

  /// True once an unknown set of displays has stayed the same long enough. Looks again by itself when it is time.
  private func hasSettled(_ m: Set<UUID>) -> Bool {
    if strangers?.members != m { strangers = (m, .now) }
    let left = newDeskDelay - (ContinuousClock.now - strangers!.since)
    if left <= .zero { return true }
    checkTask?.cancel()
    checkTask = Task { try? await Task.sleep(for: left); if !Task.isCancelled, !asleep { await reconcile() } }
    return false
  }

  var members: Set<UUID> { Set(screens.filter { !$0.live.isVirtual }.map(\.id)).union(switchedOff.map(\.id)) }

  /// Re-reads the list of displays. Returns true when the set changed.
  @discardableResult func refresh() async -> Bool {
    let lives = await hw.snapshot()
    Self.log.info("sees \(lives.map { "\($0.id):\($0.output ?? -1)/\($0.modes.count)" }.joined(separator: " "), privacy: .public)")
    guard !lives.isEmpty else { return false }
    let matches = IdentityResolver.resolve(connected: lives.map(\.fingerprint), known: library.known)
    let before = Set(screens.map(\.id)), beforeIDs = Dictionary(uniqueKeysWithValues: screens.map { ($0.id, $0.live.id) })
    var next: [Screen] = []
    for (live, m) in zip(lives, matches) {
      if let i = library.known.firstIndex(where: { $0.id == m.known.id }) { if library.known[i] != m.known, m.certainty != .needsHelp { library.known[i] = m.known } }
      else { library.known.append(m.known) }
      let s = screens.first { $0.id == m.known.id } ?? Screen(id: m.known.id, live: live, title: m.known.title, certainty: m.certainty)
      if s.live != live { s.live = live }
      if s.certainty != m.certainty { s.certainty = m.certainty }
      let choices = SizeLadder.choices(modes: live.modes, panel: live.panel, canMirror: hw.canMirror && !live.isVirtual && !live.isRemote && !live.fingerprint.isBuiltin && live.rotation == 0, current: live.size, own: library.extras?[m.known.id]?.sizes ?? [])
      if s.choices != choices { s.choices = choices }
      s.headroom = hw.headroom(live.id)
      next.append(s)
    }
    // Largest first, then left to right: a stable order that does not depend on how macOS lists them.
    next.sort { ($0.live.panel.widthMM, -$0.live.bounds.minX, $0.id.uuidString) > ($1.live.panel.widthMM, -$1.live.bounds.minX, $1.id.uuidString) }
    if next.map(\.id) != screens.map(\.id) { screens = next }
    let online = Set(lives.map(\.id)); switchedOff.removeAll { online.contains($0.display) }
    nameScreens(next)
    let ids = Dictionary(uniqueKeysWithValues: next.map { ($0.id, $0.live.id) })
    return Set(next.map(\.id)) != before || ids != beforeIDs
  }

  /// Twins sharing a name get a position to tell them apart.
  private func nameScreens(_ all: [Screen]) {
    for (name, same) in Dictionary(grouping: all, by: { s in library.known.first { $0.id == s.id }?.title ?? s.live.fingerprint.name }) {
      let sorted = same.sorted { ($0.live.bounds.minX, $0.live.bounds.minY) < ($1.live.bounds.minX, $1.live.bounds.minY) }
      for (i, s) in sorted.enumerated() {
        let title = same.count == 1 ? name : "\(name) \(same.count == 2 ? (i == 0 ? "left" : "right") : "\(i + 1)")"
        if s.title != title { s.title = title }
      }
    }
  }

  /// Asks each monitor for its brightness, volume and input. All at once, since each has its own cable.
  func readMonitors() async {
    let links = await hw.links()
    await withTaskGroup(of: Void.self) { group in
      for s in screens {
        s.link = s.live.isVirtual ? nil : s.live.output.flatMap { links[$0] }
        group.addTask { await self.read(s) }
      }
    }
  }

  func relink(_ s: Screen) async {
    guard !s.live.isVirtual, let o = s.live.output, let l = await hw.links()[o] else { return }
    s.link = l
  }

  func read(_ s: Screen) async {
    let dimmed = s.light < 0 && s.checked == false && desk?.state.displays[s.id]?.light.map { $0 < 0 } == true
    if let a = hw.appleLight(s.live.id) { s.lightSource = .apple; if !dimmed { s.light = a } }
    else if let link = s.link, let b = await link.read(.brightness), b.maximum > 0 {
      s.lightSource = .monitor; s.silent = 0
      if s.brightnessMax != b.maximum { s.brightnessMax = b.maximum; s.brightnessScale = nil }
      if !(dimmed && b.value == 0) { s.light = min(1, Double(b.value) / Double(b.maximum)) }
      if let v = await link.read(.volume), v.maximum > 0 { s.volumeMax = v.maximum; s.volume = min(1, Double(v.value) / Double(v.maximum)) } else { s.volume = nil }
      // Some monitors put extra data in the high byte; the input itself is the low one.
      s.input = await link.read(.input).map { $0.value & 0xFF }
      if let cached = inputCache[s.id] { s.inputs = cached } else {
        Task { let found = await link.inputs(); if !found.isEmpty { self.inputCache[s.id] = found; s.inputs = found } }
      }
    } else if s.link != nil, s.silent < 5 {
      // Monitors ignore questions for a few seconds after they wake. That says nothing about what they can do.
      s.silent += 1; return
    } else { s.silent = 0; s.lightSource = .software; s.volume = nil; s.input = nil; s.inputs = []; if !s.checked, !dimmed { s.light = 1 } }
    s.checked = true; s.knowsSource = true
    if s.lightSource == .monitor, !s.hasDials { s.hasDials = true; Task { await readDials(s) } }
  }

  // MARK: Desks

  private func enterDesk() async {
    if let known = library.desk(for: members) {
      desk = known; level = known.state.level
      if !restoresFullSize, let direct = known.direct, known.state.displays.values.contains(where: \.size.viaVirtual) {
        // Full size was on when Sunmill last disappeared. It may be why, so come back to something plain.
        desk!.state = direct; level = direct.level; notice = Notice(kind: .info, text: "Sunmill stopped unexpectedly, so full size was left off.")
      }
      Self.log.info("known desk \(known.name, privacy: .private)")
      await putBack()
    } else {
      let lead = screens[0]
      level = min(max(lead.light, -1), 1)
      var d = Desk(name: freshName(), members: members)
      // Take the desk exactly as it is: whoever set these monitors already balanced them.
      for s in screens where s.id != lead.id && (0.05...0.98).contains(level) { var c = LightCurve(); c.learn(desk: level, display: s.light); d.curves[s.id] = c }
      desk = d; learn(); greet()
      Self.log.info("new desk with \(self.screens.count) displays")
    }
  }

  private func freshName() -> String {
    let base = screens.count == 1 && screens[0].live.fingerprint.isBuiltin && hw.hasLid ? "Laptop alone" : "Desk"
    let taken = Set(library.desks.map(\.name))
    return taken.contains(base) ? (2...).lazy.map { "\(base) \($0)" }.first { !taken.contains($0) }! : base
  }

  var liveState: DeskState { DeskState(displays: Dictionary(uniqueKeysWithValues: screens.map { ($0.id, $0.state) }), level: level) }

  /// Remembers the desk as it is now.
  func learn() {
    guard var d = desk, d.members == members, !isCopying else { return }
    var state = liveState
    for s in screens where s.certainty == .needsHelp { state.displays[s.id] = d.state.displays[s.id] }
    for (id, old) in d.state.displays {
      if state.displays[id] == nil { state.displays[id] = old; continue } // switched off, still part of the desk
      if state.displays[id]!.light == nil { state.displays[id]!.light = old.light }
      if state.displays[id]!.volume == nil { state.displays[id]!.volume = old.volume }
      // The usual size waits for a cable that carries it. A size chosen by hand meanwhile replaces it.
      if let z = stuckSizes[id] { if state.displays[id]!.size.matches(z) { state.displays[id]!.size = old.size } else { stuckSizes[id] = nil } }
    }
    d.remember(state); d.lastSeen = now()
    if d.state != desk!.state || library.desk(for: d.members) == nil { desk = d; file(d); saveSoon() }
  }

  /// The library always holds the latest desk; only writing it to disk waits.
  private func file(_ d: Desk) {
    if let i = library.desks.firstIndex(where: { $0.id == d.id }) { library.desks[i] = d } else { library.desks.append(d) }
  }

  private func putBack() async {
    guard var want = desk?.state else { return }
    // macOS looks after Apple's own screens: the brightness keys and the room's light move them. Only a display that lost its light gets it back.
    for s in screens where s.lightSource == .apple && s.checked && s.light >= 0 { if let l = want.displays[s.id]?.light, l >= 0 { want.displays[s.id]!.light = s.light } }
    checkTask?.cancel()
    let fixed = await apply(want)
    hw.reapplyDimming()
    let help = screens.filter { $0.certainty == .needsHelp }
    if !help.isEmpty { notice = Notice(kind: .problem, text: "Two identical screens moved. Which is which?", action: .whichIsWhich) }
    if fixed > 0 { lastRestore = now(); if help.isEmpty, notice?.kind != .problem { notice = Notice(kind: .good, text: "Put your desk back") } }
    // macOS often shuffles again a moment later, so look once more. One look, not a loop.
    checkTask = Task { [recheckDelay] in
      try? await Task.sleep(for: recheckDelay)
      if !Task.isCancelled, !asleep { await reconcile() }
    }
  }

  /// Moves the desk toward a state, verifying after each round. Returns how many things were changed.
  @discardableResult func apply(_ want: DeskState) async -> Int {
    var fixed = 0
    for round in 0..<3 {
      let trusted = Set(screens.filter { $0.certainty != .needsHelp }.map(\.id))
      var plan = RestorePlanner.plan(now: liveState, want: want, trusted: trusted) { id, size in
        self.screens.first { $0.id == id }?.live.modes.contains { $0.matches(size) } ?? false
      }
      let news = screens.filter { plan.unavailable.contains($0.id) && stuckSizes[$0.id] == nil }
      for s in screens { if plan.unavailable.contains(s.id) { stuckSizes[s.id] = s.live.size } else if want.displays[s.id]?.size.matches(s.live.size) == true { stuckSizes[s.id] = nil } }
      if let s = news.first {
        notice = Notice(kind: .problem, text: "\(s.title) no longer offers its usual size, so it kept the one macOS chose. The dock or cable may be the reason.")
      }
      if !restoresFullSize { plan.steps.removeAll { if case .enterVirtual = $0 { true } else { false } } }
      if plan.isEmpty { break }
      Self.log.info("round \(round): \(plan.steps.count) steps")
      safety.hold(net(deadline: now().addingTimeInterval(20)))
      for step in plan.steps {
        do { try await run(step); fixed += 1 }
        catch { Self.log.error("step failed: \(error.localizedDescription, privacy: .private)"); notice = Notice(kind: .problem, text: error.localizedDescription) }
      }
      await refresh()
      if plan.steps.allSatisfy({ if case .light = $0 { true } else if case .volume = $0 { true } else if case .color = $0 { true } else { false } }) { break }
    }
    updateSafety()
    return fixed
  }

  private func run(_ step: RestoreStep) async throws {
    func screen(_ id: UUID) throws -> Screen { if let s = screens.first(where: { $0.id == id }) { return s }; throw DisplayError.notHeld("A display went away while Sunmill was working.") }
    switch step {
    case .leaveVirtual(let id): try await leaveFull(try screen(id))
    case .rotate(let id, let d): try await hw.rotate(try screen(id).live.id, d); await refresh()
    case .arrange(let ps): try await hw.arrange(ps.compactMap { p in screens.first { $0.id == p.id }.map { .init($0.drawID, size: p.size, origin: p.origin) } }, hold: .permanent)
    case .enterVirtual(let id, let size): try await enterFull(try screen(id), size, origins: desk?.state.displays.mapValues(\.origin))
    case .color(let id, let path): if !hw.setProfile(path, on: try screen(id).live.id) { throw DisplayError.refused("The color profile for \(try screen(id).title) is missing.") }
    case .light(let id, let l): let s = try screen(id); s.light = l; drive(s)
    case .volume(let id, let v): let s = try screen(id); s.volume = v; s.link?.write(.volume, Int((v * Double(s.volumeMax)).rounded()))
    }
  }

  // MARK: Full size through a hidden screen

  func enterFull(_ s: Screen, _ size: SizeSpec, origins: [UUID: Spot]?) async throws {
    if s.live.mirrorOf != nil { try await leaveFull(s) }
    // Always the same key for one panel: macOS keeps a color profile per screen it has ever seen, and a new key would leave another file behind each time.
    let key = s.id, panel = s.live.panel
    // Named after the panel, so System Settings shows something a person recognises.
    let v = try await hw.makeScreen(key, name: s.live.fingerprint.name, size: size, mm: CGSize(width: panel.widthMM, height: panel.heightMM), hidden: true)
    do { try await hw.mirror(s.live.id, onto: v) } catch { hw.dropScreen(key); throw error }
    fullKeys[s.id] = key
    await refresh()
    if let origins { try await hw.arrange(screens.compactMap { x in origins[x.id].map { .init(x.drawID, origin: $0) } }, hold: .session); await refresh() }
    await relink(s); drive(s)
  }

  func leaveFull(_ s: Screen) async throws {
    try await hw.mirror(s.live.id, onto: nil)
    if let k = fullKeys.removeValue(forKey: s.id) { hw.dropScreen(k) }
    await refresh(); await relink(s); drive(s)
  }

  // MARK: Doing something on purpose

  /// Runs one deliberate change. System events that arrive meanwhile are the change itself, so they are learned after it.
  func deliberately(_ work: () async throws -> Void) async throws {
    while isBusy { try await Task.sleep(for: .milliseconds(40)) }
    isBusy = true; defer { isBusy = false; if again { again = false; settle() } }
    try await work()
  }

  func net(deadline: Date? = nil, baseline: DeskState? = nil) -> SafetyNet {
    var base = baseline ?? desk?.state ?? liveState
    // The helper cannot make hidden screens, so it is always given a desk without them.
    if base.displays.values.contains(where: \.size.viaVirtual), let d = desk?.direct { base = d }
    return SafetyNet(displays: screens.filter { !$0.live.isVirtual }.compactMap { s in
      guard let d = base.displays[s.id] else { return nil }
      return .init(vendor: s.live.fingerprint.vendor, product: s.live.fingerprint.product, serial: s.live.fingerprint.serial, origin: d.origin, size: d.size)
    }, disconnected: switchedOff.map(\.display), deadline: deadline)
  }

  /// The helper process only runs while something would need undoing.
  func updateSafety() {
    if trial != nil { return }
    if !switchedOff.isEmpty || screens.contains(where: { $0.live.mirrorOf != nil || ($0.live.copies != nil && ourCopies.contains($0.id)) }) { safety.hold(net()) } else { safety.release() }
  }

  public func setConnected(_ s: Screen, _ on: Bool) async {
    do {
      try await deliberately {
        guard safety.hold(SafetyNet(displays: net().displays, disconnected: switchedOff.map(\.display) + [s.live.id])) else { throw DisplayError.refused(Self.noHelper) }
        if s.live.mirrorOf != nil { try await leaveFull(s) }
        let off = SwitchedOff(id: s.id, display: s.live.id, title: s.title, live: s.live)
        try await hw.setConnected(s.live.id, on)
        if !on { switchedOff.append(off) }
        await refresh()
      }
      notice = Notice(kind: .info, text: "\(s.title) is off", action: .reconnect(s.id))
    } catch { notice = Notice(kind: .problem, text: error.localizedDescription) }
    updateSafety()
  }

  public func reconnect(_ id: UUID) async {
    guard let off = switchedOff.first(where: { $0.id == id }) else { return }
    do {
      try await deliberately { try await hw.setConnected(off.display, true); switchedOff.removeAll { $0.id == id } }
      notice = nil; judge.disturbance(at: now()); settle()
    } catch { notice = Notice(kind: .problem, text: error.localizedDescription) }
  }

  public func rotate(_ s: Screen, _ degrees: Int) async { await tryOut(s, headline: "Keep this rotation?") { try await self.hw.rotate(s.live.id, degrees) } }

  /// Back to something visible, whatever state things are in.
  public func rescue() async {
    ourCopies = []
    trialTask?.cancel(); undo?(); undo = nil; let base = trial?.putBack(); trial = nil; trialChange = nil
    hw.clearDimming()
    for s in screens { s.isBlack = false; editExtras(s.id) { $0.picture = Tuning() }; if s.live.copies != nil { try? await hw.mirror(s.live.id, onto: nil) } }
    for (id, code) in inputHome { if let s = screens.first(where: { $0.id == id }) { s.input = code; s.link?.write(.input, code) } }
    inputHome = [:]
    for s in screens { if s.live.mirrorOf != nil { try? await leaveFull(s) }; if s.light < 0.3 { s.light = 0.6; drive(s) } }
    for o in switchedOff { try? await hw.setConnected(o.display, true) }
    switchedOff.removeAll(); level = max(level, 0.6)
    judge.disturbance(at: now()); await refresh()
    // A question was still open, so the size it was about may be the very thing nobody can see.
    if var base { for s in screens { base.displays[s.id]?.light = s.light }; await apply(base) }
    updateSafety()
    notice = Notice(kind: .good, text: "All screens on and bright"); learn(); settle()
  }

  /// Leaves the Mac the way macOS would have it: no dimming, no hidden screens, everything switched on.
  public func shutDown() async {
    settleTask?.cancel(); checkTask?.cancel(); habitTask?.cancel(); fadeTask?.cancel(); handTask?.cancel(); stopShared()
    if var t = trial { if let base = t.putBack() { trial = nil; await apply(base) } }
    learn(); saveNow()
    if !ourCopies.isEmpty { for s in screens where s.live.copies != nil && ourCopies.contains(s.id) { try? await hw.mirror(s.live.id, onto: nil) }; await refresh(); if let want = desk?.state { await apply(want) } }
    hw.clearDimming()
    if screens.contains(where: { $0.live.mirrorOf != nil }) {
      for s in screens where s.live.mirrorOf != nil { try? await leaveFull(s) }
      if let d = desk?.direct { try? await hw.arrange(screens.compactMap { s in d.displays[s.id].map { .init(s.live.id, size: $0.size, origin: $0.origin) } }, hold: .permanent) }
    }
    for o in switchedOff { try? await hw.setConnected(o.display, true) }
    for v in library.virtualScreens { hw.dropScreen(v.id) }
    switchedOff.removeAll(); safety.release()
  }

  // MARK: Editing what is remembered

  public func renameDesk(_ id: UUID, _ name: String) { edit(id) { $0.name = name } }
  public func forgetDesk(_ id: UUID) { library.desks.removeAll { $0.id == id }; if desk?.id == id { desk = nil; Task { await reconcile() } }; saveSoon() }
  public func rename(_ id: UUID, _ name: String) {
    guard let i = library.known.firstIndex(where: { $0.id == id }) else { return }
    library.known[i].nickname = name.isEmpty ? nil : name
    nameScreens(screens)
    saveSoon()
  }
  func edit(_ id: UUID, _ change: (inout Desk) -> Void) {
    if desk?.id == id { change(&desk!) }
    if let i = library.desks.firstIndex(where: { $0.id == id }) { change(&library.desks[i]) }
    saveSoon()
  }
  func editDesk(_ change: (inout Desk) -> Void) { if let id = desk?.id { edit(id, change) } }

  /// Someone looked and said the twins are the wrong way round (or are fine).
  public func settleTwins(swap: Bool) async {
    let twins = screens.filter { $0.certainty == .needsHelp }
    for t in twins { if let i = library.known.firstIndex(where: { $0.id == t.id }) { library.known[i].fingerprint.port = t.live.fingerprint.port } }
    if swap, twins.count == 2 { library.swapIdentities(twins[0].id, twins[1].id) }
    notice = nil; judge.disturbance(at: now()); saveSoon()
    screens.removeAll { t in twins.contains { $0.id == t.id } }
    await reconcile()
  }

  // MARK: Virtual screens

  public func addVirtual(_ v: VirtualScreen) async { library.virtualScreens.append(v); saveSoon(); if v.isOn { await bringUp(v) } }
  public func setVirtual(_ id: UUID, on: Bool) async {
    guard let i = library.virtualScreens.firstIndex(where: { $0.id == id }) else { return }
    library.virtualScreens[i].isOn = on; saveSoon()
    if on { await bringUp(library.virtualScreens[i]) } else { hw.dropScreen(id) }
  }
  public func removeVirtual(_ id: UUID) { hw.dropScreen(id); library.virtualScreens.removeAll { $0.id == id }; saveSoon() }
  private func bringUp(_ v: VirtualScreen) async {
    let k = v.sharp ? 2 : 1
    let size = SizeSpec(width: v.width, height: v.height, pixelWidth: v.width * k, pixelHeight: v.height * k, refresh: v.refresh)
    do { _ = try await hw.makeScreen(v.id, name: v.name, size: size, mm: CGSize(width: Double(v.width) / 109 * 25.4, height: Double(v.height) / 109 * 25.4), hidden: false) }
    catch {
      notice = Notice(kind: .problem, text: error.localizedDescription)
      if let i = library.virtualScreens.firstIndex(where: { $0.id == v.id }) { library.virtualScreens[i].isOn = false }
    }
  }

  // MARK: Saving

  func saveSoon() {
    saveTask?.cancel()
    saveTask = Task { try? await Task.sleep(for: .milliseconds(600)); if !Task.isCancelled { saveNow() } }
  }
  public func saveNow() {
    saveTask?.cancel()
    if let d = desk { file(d) }
    guard !storeIsReadOnly else { return }
    do { try store.save(library) } catch { notice = Notice(kind: .problem, text: "Your desk could not be saved: \(error.localizedDescription)") }
  }
}

/// Holds what must be undone if this process disappears.
@MainActor public protocol SafetyNetHolder: AnyObject {
  /// False when the helper could not be started, so nothing risky should happen.
  @discardableResult func hold(_ net: SafetyNet) -> Bool
  func release()
}
