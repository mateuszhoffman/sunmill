import CoreGraphics
import Foundation
@testable import SunmillCore
import Testing

@Suite("Learned light") struct HabitTests {
  let day0 = Date(timeIntervalSince1970: 1_800_000_000)
  func filled(_ s: [(day: Int, minute: Int, lux: Double?, level: Double)]) -> LightHabit {
    var h = LightHabit()
    for x in s { h.learn(level: x.level, minute: x.minute, lux: x.lux, at: day0.addingTimeInterval(Double(x.day) * 86_400 + Double(x.minute) * 60)) }
    return h
  }
  var later: Date { day0.addingTimeInterval(4 * 86_400) }

  @Test func saysNothingUntilItKnows() {
    #expect(filled([(0, 540, nil, 0.8), (1, 545, nil, 0.8)]).guess(minute: 540, lux: nil, at: later) == nil)
    #expect(filled([(0, 540, nil, 0.8), (0, 600, nil, 0.8), (0, 660, nil, 0.8)]).guess(minute: 600, lux: nil, at: later) == nil, "one day is not a habit")
  }
  @Test func tellsMorningFromEvening() {
    let h = filled([(0, 540, nil, 0.8), (1, 550, nil, 0.84), (2, 530, nil, 0.82), (0, 1290, nil, 0.3), (1, 1300, nil, 0.34), (2, 1280, nil, 0.32)])
    #expect(abs(h.guess(minute: 540, lux: nil, at: later)!.level - 0.82) < 0.02); #expect(abs(h.guess(minute: 1290, lux: nil, at: later)!.level - 0.32) < 0.02)
    #expect(h.guess(minute: 900, lux: nil, at: later) == nil, "it has never seen an afternoon")
  }
  @Test func midnightIsNotAWall() { #expect(filled([(0, 1430, nil, 0.2), (1, 1435, nil, 0.2), (3, 5, nil, 0.2)]).guess(minute: 0, lux: nil, at: later) != nil) }
  @Test func theRoomCountsMoreThanTheClock() {
    let h = filled([(0, 600, 800, 0.9), (1, 600, 900, 0.9), (2, 600, 850, 0.9), (0, 700, 20, 0.4), (1, 700, 25, 0.4), (2, 700, 22, 0.4)])
    #expect(abs(h.guess(minute: 650, lux: 850, at: later)!.level - 0.9) < 0.03); #expect(abs(h.guess(minute: 650, lux: 21, at: later)!.level - 0.4) < 0.03)
  }
  @Test func aChangeOfMindReplacesTheFirstThought() {
    let h = filled([(0, 540, nil, 0.2), (0, 550, nil, 0.8)]); #expect(h.samples.count == 1); #expect(h.samples[0].level == 0.8)
  }
  @Test func newHabitsBeatOldOnes() {
    var h = filled([(0, 540, nil, 0.3), (1, 540, nil, 0.3), (2, 540, nil, 0.3)])
    for d in 90..<93 { h.learn(level: 0.8, minute: 540, lux: nil, at: day0.addingTimeInterval(Double(d) * 86_400)) }
    #expect(h.guess(minute: 540, lux: nil, at: day0.addingTimeInterval(93 * 86_400))!.level > 0.75)
  }
}

@Suite("Knowing the monitor") struct AdviceTests {
  func ladder(_ n: (Int, Int), _ mm: (Double, Double), _ widths: [Int], hz: Double = 60) -> ([SizeChoice], PanelFacts) {
    let p = PanelFacts(nativeWidth: n.0, nativeHeight: n.1, widthMM: mm.0, heightMM: mm.1, maxRefresh: hz)
    var modes = widths.map { SizeSpec(width: $0, height: $0 * n.1 / n.0, pixelWidth: $0 * 2, pixelHeight: $0 * n.1 / n.0 * 2, refresh: hz) }
    modes.append(SizeSpec(width: n.0, height: n.1, pixelWidth: n.0, pixelHeight: n.1, refresh: hz))
    return (modes.map { SizeLadder.describe($0, panel: p) }, p)
  }
  @Test func suggestsWhatPeoplePick() {
    let (a, p) = ladder((3840, 2160), (597, 336), [1920, 2304, 2560, 3008]); #expect(p.plainName == "27-inch 4K"); #expect(Advisor.suggested(a, panel: p)?.spec.width == 2560)
    let (b, q) = ladder((3840, 2160), (699, 390), [1920, 2560, 3008, 3360]); #expect(q.plainName == "32-inch 4K"); #expect(Advisor.suggested(b, panel: q)?.spec.width == 3008)
    let (c, r) = ladder((5120, 2880), (597, 336), [2048, 2560, 3200]); #expect(r.plainName == "27-inch 5K"); #expect(Advisor.suggested(c, panel: r)?.spec.width == 2560)
    let (d, t) = ladder((3840, 2160), (1430, 800), [1920, 2560, 3008]); #expect(Advisor.suggested(d, panel: t)!.spec.width <= 2560, "a television is read from across the room")
  }
  @Test func onlySpeaksUpAboutRealProblems() {
    let (a, p) = ladder((3840, 2160), (699, 390), [2560, 3360], hz: 120); var now = a[1].spec
    #expect(Advisor.problem(size: now, modes: a.map(\.spec), choices: a, panel: p) == nil)
    now.refresh = 60; #expect(Advisor.problem(size: now, modes: a.map(\.spec), choices: a, panel: p) == .slow(now: 60, best: 120))
    let low = SizeSpec(width: 2560, height: 1440, pixelWidth: 2560, pixelHeight: 1440, refresh: 120); #expect(Advisor.problem(size: low, modes: [low], choices: a, panel: p) == .blurry)
  }
}

@Suite("Private details") struct PrivateTextTests {
  func found(_ t: String) -> [String] { PrivateText.find(in: t).map { String(t[$0.range]) } }
  @Test func coversWhatItShould() {
    #expect(found("Card 4242 4242 4242 4242 exp 04/29") == ["4242 4242 4242 4242"])
    #expect(found("Password: correct-horse") == ["correct-horse"]); #expect(found("Hasło: Zima2026!") == ["Zima2026!"])
    #expect(found("export KEY=sk-test-" + String(repeating: "a1B2", count: 8)).count == 1); #expect(found("AKIAIOSFODNN7EXAMPLE") == ["AKIAIOSFODNN7EXAMPLE"])
    #expect(found("ghp_abcdefghijklmnopqrstuvwxyz0123456789").count == 1); #expect(found("PL61 1090 1014 0000 0712 1981 2874").count == 1)
  }
  @Test func leavesOrdinaryTextAlone() {
    for t in ["Order 1234 5678 9012 3456", "Call +48 600 700 800", "Q3 revenue 4,200,000 USD", "Reset your password in Settings", "Meeting 28.12.2026 15:30", "Pinned: 12 items", "skeleton-loading-placeholder", "0000 0000 0000 0000", "2560 1440 3840 2160 120"] { #expect(found(t).isEmpty, "\(t)") }
  }
}

@Suite("The pointer and the shared screen") struct FenceTests {
  let area = CGRect(x: -1920, y: 0, width: 1920, height: 1080)
  @Test func wanderingInIsUndone() {
    var f = PointerFence(area: area); #expect(f.moved(to: CGPoint(x: 5, y: 300), delta: .init(dx: -4, dy: 0), dragging: false) == .none)
    #expect(f.moved(to: CGPoint(x: -3, y: 300), delta: .init(dx: -8, dy: 0), dragging: false) == .putBack(CGPoint(x: 5, y: 300))); #expect(!f.isInside)
  }
  @Test func aDraggedWindowMayPass() {
    var f = PointerFence(area: area); _ = f.moved(to: CGPoint(x: 5, y: 300), delta: .zero, dragging: true)
    #expect(f.moved(to: CGPoint(x: -30, y: 300), delta: .init(dx: -35, dy: 0), dragging: true) == .none); #expect(f.isInside)
  }
  @Test func touchingTheMenuBarIsNotLeaving() {
    var f = PointerFence(area: area); f.enter()
    #expect(f.moved(to: CGPoint(x: -900, y: 0), delta: .init(dx: 0, dy: -90), dragging: false) == .none)
    #expect(f.moved(to: CGPoint(x: -880, y: 0), delta: .init(dx: 20, dy: 0), dragging: false) == .none); #expect(f.isInside)
    #expect(f.moved(to: CGPoint(x: -880, y: 0), delta: .init(dx: 0, dy: -90), dragging: false) == .none)
    #expect(f.moved(to: CGPoint(x: -880, y: 0), delta: .init(dx: 0, dy: -90), dragging: false) == .leave(CGPoint(x: 1040.0 / 1920, y: 0)))
  }
  @Test func crossingToTheRealScreenIsLeaving() {
    var f = PointerFence(area: area); f.enter()
    #expect(f.moved(to: CGPoint(x: 4, y: 540), delta: .init(dx: 9, dy: 0), dragging: false) == .leave(CGPoint(x: 1, y: 0.5))); #expect(!f.isInside)
  }
}

@Test func coversLandOnTheTextTheyHide() {
  // A line near the top of a page: recognition counts from the bottom, so it says 0.75 to 0.80.
  let box = CoverBox.fromRecognition(CGRect(x: 0.25, y: 0.75, width: 0.5, height: 0.05)), size = CGSize(width: 1000, height: 1000)
  #expect(abs(box.minY - 0.20) < 1e-9 && abs(box.maxY - 0.25) < 1e-9)
  let bar = CoverBox.inLayer(box, size), mark = CoverBox.inFlippedView(box, size)
  #expect(abs(bar.minY - 750) < 1e-6 && abs(bar.maxY - 800) < 1e-6) // layer, from the bottom
  #expect(abs(mark.minY - 200) < 1e-6 && abs(mark.maxY - 250) < 1e-6) // flipped view, from the top
  #expect(bar.minX == 250 && bar.width == 500 && mark.minX == 250)
}
