import CoreGraphics
import Foundation
import Testing
@testable import SunmillCore

/// #expect cannot hold a mutating call, so these go through a plain function.
func check(_ ok: Bool, at: SourceLocation = #_sourceLocation) { #expect(ok, sourceLocation: at) }

let dellSize = SizeSpec(width: 3360, height: 1890, pixelWidth: 6720, pixelHeight: 3780, refresh: 120)
let edgeSize = SizeSpec(width: 2560, height: 720, pixelWidth: 2560, pixelHeight: 720, refresh: 60)

@Suite("Saved state") struct StoreTests {
  func temp() -> Store { Store(url: FileManager.default.temporaryDirectory.appending(path: "lw-\(UUID().uuidString)/desks.json")) }
  func sample() -> Library {
    var l = Library(); let k = KnownDisplay(fingerprint: Fingerprint(vendor: 1, product: 2, name: "A")); l.known = [k]
    var curve = LightCurve(); curve.learn(desk: 0.5, display: 0.6, byEye: true)
    l.desks = [Desk(name: "Home", members: [k.id], state: DeskState(displays: [k.id: DisplayState(origin: Spot(0, 0), size: dellSize, light: -0.25, volume: 0.5)], level: 0.4),
                    curves: [k.id: curve], scenes: [DeskScene(name: "Evening", state: .init())], lastSeen: Date(timeIntervalSince1970: 1_800_000_000))]
    return l
  }

  @Test func survivesARoundTrip() throws {
    let s = temp(); #expect(s.load().1 == .fresh)
    let l = sample()
    try s.save(l); let (back, how) = s.load()
    #expect(how == .ok); #expect(back == l)
  }
  @Test func aDamagedFileFallsBackToTheLastGoodCopy() throws {
    let s = temp(), l = sample(); try s.save(l); try s.save(l)
    try Data("{ half a fi".utf8).write(to: s.url)
    let (back, how) = s.load(); #expect(how == .recoveredFromBackup); #expect(back == l)
    try s.save(back); #expect(s.load().1 == .ok) // and a damaged file never overwrites the good backup
  }
  @Test func nothingReadableIsKeptAsideNotDeleted() throws {
    let s = temp(); try FileManager.default.createDirectory(at: s.url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data("nonsense".utf8).write(to: s.url)
    guard case .unreadable(let kept) = s.load().1 else { Issue.record("expected unreadable"); return }
    #expect(try Data(contentsOf: kept) == Data("nonsense".utf8))
  }
  @Test func aNewerFileIsLeftAlone() throws {
    let s = temp(); try s.save(sample())
    var t = try String(contentsOf: s.url, encoding: .utf8); t = t.replacing("\"version\" : 1", with: "\"version\" : 99")
    try Data(t.utf8).write(to: s.url); #expect(s.load().1 == .tooNew)
  }
}

@Suite("Restore") struct RestoreTests {
  let dell = UUID(), edge = UUID()
  func home() -> DeskState {
    DeskState(displays: [dell: DisplayState(origin: Spot(0, 0), size: dellSize, light: 0.88, volume: 0.5, colorProfile: "/a.icc"),
                         edge: DisplayState(origin: Spot(1040, 1890), size: edgeSize, light: 0.95)], level: 0.88)
  }
  func plan(_ now: DeskState, _ want: DeskState, trusted: Set<UUID>? = nil, offers: @escaping (UUID, SizeSpec) -> Bool = { _, _ in true }) -> RestorePlan {
    RestorePlanner.plan(now: now, want: want, trusted: trusted ?? [dell, edge], offers: offers)
  }

  @Test func anUntouchedDeskNeedsNothing() { #expect(plan(home(), home()).isEmpty) }

  @Test("After a wake that scrambled everything, one change puts sizes and positions back") func scrambled() {
    var now = home()
    now.displays[dell]!.size = SizeSpec(width: 1920, height: 1080, pixelWidth: 3840, pixelHeight: 2160, refresh: 60)
    now.displays[dell]!.origin = Spot(2560, 0); now.displays[edge]!.origin = Spot(0, 0); now.displays[dell]!.light = 0.5
    let p = plan(now, home())
    let arranges = p.steps.compactMap { if case .arrange(let a) = $0 { a } else { nil } }
    #expect(arranges.count == 1)
    #expect(arranges[0].first { $0.id == dell }?.size == dellSize); #expect(arranges[0].first { $0.id == edge }?.origin == Spot(1040, 1890))
    #expect(p.steps.contains(.light(dell, 0.88))); #expect(!p.steps.contains(.light(edge, 0.95)))
  }

  @Test func rateDriftIsNotAChange() {
    var now = home(); now.displays[edge]!.size.refresh = 59.95; #expect(plan(now, home()).isEmpty)
  }

  @Test("A twin nobody has identified is never moved") func untrusted() {
    var now = home(); now.displays[edge]!.origin = Spot(9, 9); now.displays[edge]!.light = 0.1
    #expect(plan(now, home(), trusted: [dell]).isEmpty)
  }

  @Test func aMissingSizeIsReportedAndPositionsAreNotForced() {
    var now = home(); now.displays[dell]!.size.width = 1920; now.displays[dell]!.origin = Spot(5, 5)
    let p = plan(now, home()) { id, _ in id != dell }
    #expect(p.unavailable == [dell]); #expect(!p.steps.contains { if case .arrange = $0 { true } else { false } })
  }

  @Test func fullSizeIsEnteredAfterTheArrangementAndLeftBeforeIt() {
    let full = SizeSpec(width: 3840, height: 2160, pixelWidth: 7680, pixelHeight: 4320, refresh: 120, viaVirtual: true)
    var want = home(); want.displays[dell]!.size = full
    let p = plan(home(), want) ; #expect(p.steps == [.enterVirtual(dell, full)])
    let back = plan(want, home()); #expect(back.steps.first == .leaveVirtual(dell))
    #expect(back.steps.contains { if case .arrange = $0 { true } else { false } })
  }

  @Test func colorAndVolumeComeBack() {
    var now = home(); now.displays[dell]!.colorProfile = "/b.icc"; now.displays[dell]!.volume = 0
    #expect(plan(now, home()).steps == [.color(dell, "/a.icc"), .volume(dell, 0.5)])
  }

  @Test func changesRightAfterAWakeAreUndoneAndLaterOnesLearned() {
    let t = Date(); var j = ChangeJudge(); #expect(j.verdict(at: t) == .learn)
    j.disturbance(at: t); #expect(j.verdict(at: t + 3) == .restore); #expect(j.verdict(at: t + 13) == .learn)
    j.disturbance(at: t + 20); j.settled(); #expect(j.verdict(at: t + 21) == .learn)
  }
}

@Suite("Automatic revert") struct TrialTests {
  let t = Date(timeIntervalSince1970: 0)
  @Test func doingNothingPutsItBackExactlyOnce() {
    var x = Trial(baseline: "old"); x.applied(at: t)
    check(x.tick(at: t + 11.9) == nil); check(x.tick(at: t + 12) == "old"); check(x.tick(at: t + 13) == nil); check(x.phase == .over(.ranOut))
  }
  @Test func keepingItStopsTheClock() {
    var x = Trial(baseline: "old"); x.applied(at: t); check(x.keep(at: t + 5)); check(x.tick(at: t + 60) == nil); check(x.putBack() == nil)
  }
  @Test func keepingItTooLateDoesNotCount() { var x = Trial(baseline: "old"); x.applied(at: t); check(!x.keep(at: t + 12)); check(x.tick(at: t + 12) == "old") }
  @Test func itCannotBeKeptBeforeItIsVisible() { var x = Trial(baseline: "old"); check(!x.keep(at: t)) }
  @Test func aSlowMonitorDoesNotEatTheTime() { var x = Trial(baseline: "old"); x.applied(at: t + 8); check(x.remaining(at: t + 8) == 12) }
  @Test func aFailedChangeGoesStraightBack() { var x = Trial(baseline: "old"); check(x.applyFailed() == "old"); check(x.phase == .over(.failed)) }
  @Test func putBackByHand() { var x = Trial(baseline: "old"); x.applied(at: t); check(x.putBack() == "old"); check(x.putBack() == nil) }
}

@Suite("Light") struct LightTests {
  @Test func theScaleIsSeamlessAtTheHardwareMinimum() {
    let a = LightScale.output(0, hasHardware: true), b = LightScale.output(-0.001, hasHardware: true)
    #expect(a.hardware == 0 && a.software == 1); #expect(b.hardware == 0 && b.software > 0.99)
    let c = LightScale.output(0.0001, hasHardware: false), d = LightScale.output(-0.0001, hasHardware: false); #expect(abs(c.software - d.software) < 0.001)
  }
  @Test func neverBlack() { for h in [true, false] { #expect(LightScale.output(-5, hasHardware: h).software >= LightScale.floor - 1e-9) } }
  @Test func boostNeedsHeadroom() { #expect(LightScale.output(2, hasHardware: true).boost == 1); #expect(LightScale.output(2, hasHardware: true, headroom: 1.6).boost == 1.6) }
  @Test func positionsRoundTrip() { for b in [false, true] { for l in stride(from: -1.0, through: b ? 2 : 1, by: 0.05) { #expect(abs(LightScale.level(at: LightScale.position(l, boost: b), boost: b) - l) < 1e-9) } } }

  @Test func anUntaughtDisplayFollowsTheDesk() { let c = LightCurve(); for d in stride(from: -1.0, through: 1, by: 0.1) { #expect(abs(c.display(atDesk: d) - d) < 1e-9) } }
  @Test func matchedDisplaysMeetTheirAnchorsAndTheEnds() {
    var c = LightCurve(); c.learn(desk: 0.3, display: 0.45, byEye: true); c.learn(desk: 0.8, display: 0.9, byEye: true)
    #expect(abs(c.display(atDesk: 0.3) - 0.45) < 1e-9); #expect(abs(c.display(atDesk: 0.8) - 0.9) < 1e-9); #expect(c.display(atDesk: 1) == 1); #expect(c.matchedByEye)
  }
  @Test("More desk light never makes a display darker") func rising() {
    var c = LightCurve()
    for (d, v) in [(0.9, 0.2), (0.2, 0.8), (0.5, 0.5), (0.1, 0.9), (0.7, 0.1)] { c.learn(desk: d, display: v)
      let s = stride(from: -1.0, through: 1, by: 0.02).map { c.display(atDesk: $0) }; for (a, b) in zip(s, s.dropFirst()) { #expect(b >= a - 1e-9) } }
  }
}

@Suite("Sizes") struct SizeTests {
  let dell = PanelFacts(nativeWidth: 3840, nativeHeight: 2160, widthMM: 700, heightMM: 390, maxRefresh: 120, directLimit: 6720)
  func m(_ w: Int, _ h: Int, _ k: Int, _ hz: Double = 120) -> SizeSpec { SizeSpec(width: w, height: h, pixelWidth: w * k, pixelHeight: h * k, refresh: hz) }
  var modes: [SizeSpec] { [m(3840, 2160, 1), m(3840, 2160, 1, 60), m(3360, 1890, 2), m(3360, 1890, 2, 60), m(3360, 1890, 1), m(3200, 1800, 2), m(3008, 1692, 2), m(2560, 1440, 2), m(2560, 1440, 1), m(2304, 1296, 2), m(1920, 1080, 2), m(1920, 1200, 1, 60), m(1680, 945, 2), m(1280, 720, 2)] }

  @Test func offersFullSizeSharpOnlyWhenItCanMirror() {
    let with = SizeLadder.choices(modes: modes, panel: dell, canMirror: true, current: m(3360, 1890, 2)), without = SizeLadder.choices(modes: modes, panel: dell, canMirror: false, current: nil)
    #expect(with.last?.spec.width == 3840 && with.last?.spec.viaVirtual == true && with.last?.text == .even)
    #expect(without.last?.spec.width == 3840 && without.last?.text == .exact)
  }
  @Test func theListIsShortHonestAndKeepsTheCurrentSize() {
    let c = SizeLadder.choices(modes: modes, panel: dell, canMirror: true, current: m(3360, 1890, 2))
    #expect(c.count <= 9); #expect(c.contains { $0.spec.width == 3360 }); #expect(c.map(\.spec.width) == c.map(\.spec.width).sorted())
    #expect(!c.contains { $0.spec.height == 1200 }); #expect(c.allSatisfy { $0.spec.refresh == 120 })
    #expect(c.first { $0.spec.width == 3360 }?.text == .resampled); #expect(c.first { $0.spec.width == 1920 }?.text == .exact)
    #expect(abs(c.first { $0.spec.width == 3360 }!.drawing - 3.0625) < 0.001)
  }
  @Test func aFalsePhysicalSizeIsCorrectedToTheShapeOfThePanel() {
    let e = PanelFacts(nativeWidth: 2560, nativeHeight: 720, widthMM: 340, heightMM: 200, maxRefresh: 60); #expect(e.widthMM == 340); #expect(abs(e.heightMM - 95.6) < 0.1)
  }
}

@Suite("Desk map") struct MapTests {
  @Test func theDellSitsAboveTheEdgeAtTrueScale() {
    let d = UUID(), e = UUID()
    let map = DeskMap([.init(id: d, points: CGRect(x: 0, y: 0, width: 3360, height: 1890), mm: CGSize(width: 700, height: 390)), .init(id: e, points: CGRect(x: 1040, y: 1890, width: 2560, height: 720), mm: CGSize(width: 340, height: 96))])
    #expect(map.frames[e]!.minY > map.frames[d]!.maxY); #expect(map.frames[e]!.size == CGSize(width: 340, height: 96))
    #expect(map.frames[e]!.midX > map.frames[d]!.midX)
  }
  @Test("No arrangement of up to six displays overlaps", arguments: 1...6) func noOverlap(_ n: Int) {
    var g = SystemRandomNumberGenerator()
    for _ in 0..<60 {
      let items = (0..<n).map { i in DeskMap.Item(id: UUID(), points: CGRect(x: Double(i % 3) * 2560, y: Double(i / 3) * 1440, width: 2560, height: 1440), mm: CGSize(width: Double.random(in: 200...1200, using: &g), height: Double.random(in: 90...700, using: &g))) }
      let f = Array(DeskMap(items).frames.values); #expect(f.count == n)
      for i in f.indices { for j in f.indices where j > i { #expect(!f[i].insetBy(dx: 1, dy: 1).intersects(f[j])) } }
    }
  }
}

@Suite("Which displays a rescue may switch on") struct WakeTests {
  @Test("A crash never wakes the panel under a closed lid") func crash() {
    #expect(WakeRule.displays(off: [1], bySunmill: [], builtin: 1, lidClosed: true, othersActive: true).isEmpty)
    #expect(WakeRule.displays(off: [1, 4], bySunmill: [4], builtin: 1, lidClosed: true, othersActive: true) == [4])
  }
  @Test("Asked for by hand, everything else comes on") func byHand() {
    #expect(WakeRule.displays(off: [1, 4], bySunmill: nil, builtin: 1, lidClosed: true, othersActive: true) == [4])
    #expect(WakeRule.displays(off: [1, 4], bySunmill: nil, builtin: 1, lidClosed: false, othersActive: true) == [1, 4])
  }
  @Test("The lid is ignored when nothing else is left to look at") func lastResort() {
    #expect(WakeRule.displays(off: [1], bySunmill: nil, builtin: 1, lidClosed: true, othersActive: false) == [1])
  }
}
