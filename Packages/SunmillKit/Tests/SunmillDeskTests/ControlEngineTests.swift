import CoreGraphics
import Foundation
import SunmillCore
import SunmillHardware
import Testing
@testable import SunmillDesk

@Suite("Controls", .serialized) @MainActor struct ControlEngineTests {
  @Test func theMonitorsOwnDials() async {
    let b = Bench(pair()); await b.start(); let s = b.screen("Big")
    #expect(s.dials[.contrast] == 0.75); #expect(s.colorPresets == [1, 5, 11]); #expect(s.canStandBy)
    b.engine.setDial(s, .contrast, 0.4); #expect(b.hw.wires[0]!.value(.contrast) == 40); #expect(b.hw.wires[2]!.value(.contrast) == 75)
  }
  /// The Xeneon Edge: reports blue as 139 of 255 but takes 0 to 100, so writing 139 turned it all the way up.
  @Test(arguments: [true, false]) func aDialIsWrittenInTheNumbersTheMonitorTakes(percent: Bool) async {
    let b = Bench(pair()), w = b.hw.wires[2]!; w.set(.blue, 139); w.wide[0x1A] = { min(percent ? $0 * 255 / 100 : $0, 255) }
    await b.start(); b.engine.dialPause = .milliseconds(1); let s = b.screen("Strip"); #expect(abs(s.dials[.blue]! - 0.545) < 0.001); w.writes = []
    b.engine.setDial(s, .blue, 0.445); b.engine.setDial(s, .blue, 0.4)
    for _ in 0..<200 where !s.dialsLearning.isEmpty { try? await Task.sleep(for: .milliseconds(5)) }
    #expect(w.value(.blue) == 102); #expect(s.dialScale[.blue] == (percent ? 100 : 255))
    b.engine.setDial(s, .blue, 0.545); #expect(abs(w.value(.blue)! - 139) <= 1)
    if percent { #expect(w.writes.allSatisfy { $0 <= 100 }) }
  }
  @Test func aDialThatDoesNotMoveSaysSo() async {
    let b = Bench(pair()), w = b.hw.wires[2]!; w.set(.blue, 139); w.wide[0x1A] = { $0 }; await b.start(); b.engine.dialPause = .milliseconds(1); w.stuck = true
    let s = b.screen("Strip"); b.engine.setDial(s, .blue, 0.2)
    for _ in 0..<200 where !s.dialsLearning.isEmpty { try? await Task.sleep(for: .milliseconds(5)) }
    #expect(b.engine.notice?.kind == .problem); #expect(abs(s.dials[.blue]! - 0.545) < 0.001)
  }
  @Test func pictureSurvivesARestartAndStaysOnItsDisplay() async {
    let b = Bench(pair()); await b.start(); b.engine.setPicture(b.screen("Strip"), Tuning(warmth: 0.5)); b.engine.saveNow()
    #expect(b.hw.pictures[3]?.warmth == 0.5); #expect(b.hw.pictures[5] == nil)
    let c = Bench(pair(), store: b.store); await c.start(); #expect(c.hw.pictures[3]?.warmth == 0.5)
  }
  @Test func rescueClearsPictureAndBlack() async {
    let b = Bench(pair()); await b.start(); let s = b.screen("Big"); b.engine.setPicture(s, Tuning(red: 0.2, inverted: true)); b.engine.setBlack(s, true); #expect(b.hw.blacked == [5])
    await b.engine.rescue(); #expect(b.hw.blacked.isEmpty && b.hw.pictures.isEmpty && !s.isBlack); #expect(b.engine.extras(s.id).picture.isNeutral)
  }
  @Test func aDisplayCanStayOutOfTheDeskSlider() async {
    let b = Bench(pair()); await b.start(); let s = b.screen("Strip"), was = s.light
    b.engine.editExtras(s.id) { $0.followsDesk = false }; b.engine.setDesk(0.2); #expect(s.light == was); #expect(b.screen("Big").light != was)
  }
  @Test func groupsMoveTheirMembersOnly() async {
    let b = Bench(pair()); await b.start(); let s = b.screen("Strip"), big = b.screen("Big").light
    let g = DisplayGroup(name: "Side", members: [s.id]); b.engine.saveGroup(g); b.engine.setGroup(g, 0.3)
    #expect(b.hw.wires[2]!.value(.brightness) != 60); #expect(b.screen("Big").light == big); #expect(b.engine.level(g) == 0.3)
  }
  @Test("Mirroring is not learned as the desk, and ending it puts the desk back") func mirroring() async {
    let b = Bench(pair()); await b.start(); b.later(60); let big = b.screen("Big"), s = b.screen("Strip"), home = b.engine.desk!.state
    await b.engine.copy(big, onto: s); #expect(s.live.copies == 5); #expect(b.safety.held != nil)
    b.hw.send(.displaysChanged); await b.quiet(); #expect(b.engine.desk!.state.displays[s.id]!.origin == home.displays[s.id]!.origin)
    await b.engine.stopCopying(s); #expect(s.live.copies == nil); #expect(b.hw.displays[1].bounds.origin == CGPoint(x: 1040, y: 1890)); #expect(b.safety.held == nil)
  }
  @Test func quittingEndsMirroring() async {
    let b = Bench(pair()); await b.start(); await b.engine.copy(b.screen("Big"), onto: b.screen("Strip")); await b.engine.shutDown()
    #expect(b.hw.displays[1].copies == nil); #expect(b.hw.displays[1].bounds.origin == CGPoint(x: 1040, y: 1890))
  }
  @Test("A color mode nobody confirms goes back") func colorModeGoesBack() async {
    let b = Bench(pair()); await b.start(); b.hw.modesOfColor = [.init(id: 1, name: "RGB", isCurrent: true), .init(id: 2, name: "YCbCr", isCurrent: false)]
    await b.engine.setColorMode(b.screen("Big"), b.hw.modesOfColor[1]); #expect(b.hw.modesOfColor[1].isCurrent); #expect(b.engine.trial != nil)
    b.later(1); try? await Task.sleep(for: .milliseconds(500)); #expect(b.hw.modesOfColor[0].isCurrent); #expect(b.engine.trial == nil)
  }
  @Test func aRefusedColorModeSaysSo() async {
    let b = Bench(pair()); await b.start(); b.hw.modesOfColor = [.init(id: 1, name: "RGB", isCurrent: true), .init(id: 2, name: "YCbCr", isCurrent: false)]; b.hw.formatSticks = false
    await b.engine.setColorMode(b.screen("Big"), b.hw.modesOfColor[1]); #expect(b.engine.trial == nil); #expect(b.engine.notice?.kind == .problem)
  }
  @Test func movingADisplayIsRemembered() async {
    let b = Bench(pair()); await b.start(); let big = b.screen("Big"), s = b.screen("Strip")
    await b.engine.place(s, .left, of: big); #expect(b.hw.displays[1].bounds.origin == CGPoint(x: -2560, y: 585)); #expect(b.engine.desk!.state.displays[s.id]!.origin == Spot(-2560, 585))
  }
  @Test func scenesCarryThePicture() async {
    let b = Bench(pair()); await b.start(); let s = b.screen("Big"); b.engine.setPicture(s, Tuning(warmth: 0.6)); let warm = b.engine.saveScene("Evening")
    b.engine.setPicture(s, Tuning()); #expect(b.engine.currentScene != warm.id); await b.engine.recall(warm); #expect(b.hw.pictures[5]?.warmth == 0.6); #expect(b.engine.currentScene == warm.id)
  }
  @Test func commandsReachTheControls() async {
    let b = Bench(pair()); await b.start()
    #expect(await b.engine.answer(Command.parse(["set", "Big", "contrast", "30"])!).ok); #expect(b.hw.wires[0]!.value(.contrast) == 30)
    #expect(await !b.engine.answer(Command.parse(["set", "Big", "sparkle", "30"])!).ok); #expect(await !b.engine.answer(Command.parse(["refresh", "Big", "75"])!).ok)
    #expect(await b.engine.answer(Command.parse(["set", "Strip", "warmth", "50"])!).ok); #expect(b.hw.pictures[3]?.warmth == 0.5)
  }
  @Test("Numbers that cannot be made whole are refused", arguments: [Double.nan, .infinity, -.infinity, 1e300, -1e300]) func wildNumbers(_ v: Double) async {
    let b = Bench(pair()); await b.start()
    for r in [Request(.light, value: v), Request(.light, target: "Big", value: v), Request(.size, target: "Big", value: v), Request(.rotate, target: "Big", value: v), Request(.refresh, target: "Big", value: v), Request(.set, target: "Big", value: v, key: "input"), Request(.set, target: "Big", value: v, key: "warmth"), Request(.set, target: "Big", value: v, key: "corners")] {
      #expect(await !b.engine.answer(r).ok, "\(r)")
    }
  }
  @Test func theLastScreenCannotBeSentToSleep() async {
    let b = Bench([pair()[0]]); await b.start(); b.engine.standBy(b.engine.screens[0]); #expect(b.hw.wires[0]!.value(.power) == 1); #expect(b.engine.notice?.kind == .problem)
  }
  @Test func aNewArrivalIsAnnounced() async {
    let b = Bench(pair()); await b.start(); b.later(60); var who: [UUID] = []; b.engine.arrived = { who.append($0) }
    b.hw.displays.append(FakeHardware.monitor(9, "Third", native: (1920, 1080), mm: (500, 290), at: (3360, 0), output: 3, serial: 5)); b.hw.wires[3] = b.hw.wires[2]; b.hw.send(.displaysChanged); await b.quiet()
    #expect(who == [b.screen("Third").id])
  }
}
