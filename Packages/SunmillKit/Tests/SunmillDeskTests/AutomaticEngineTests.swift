import CoreGraphics
import Foundation
import SunmillCore
import SunmillHardware
import Testing
@testable import SunmillDesk

@Suite("Things Sunmill does by itself", .serialized) @MainActor struct AutomaticEngineTests {
  /// Three evenings of setting the light to 30 by hand.
  func taught() async -> Bench {
    let b = Bench(pair()); await b.start(); b.later(60)
    for _ in 0..<3 { b.engine.setDesk(0.9, byHand: false); b.engine.setDesk(0.3); try? await Task.sleep(for: .milliseconds(60)); b.later(86_400) }
    return b
  }
  @Test("It offers once, and never acts before it is asked") func offers() async {
    let b = await taught(); #expect(b.engine.notice?.action == .useHabit); #expect(b.engine.habit.samples.count == 3)
    b.engine.setDesk(0.9, byHand: false); b.engine.followHabit(slowly: false); await b.quiet(); #expect(b.engine.level == 0.9)
  }
  @Test("Once on, it goes to the usual light, and to the monitors") func acts() async {
    let b = await taught(); b.engine.setDesk(0.5, byHand: false); b.engine.useHabit(true); try? await Task.sleep(for: .seconds(1.6))
    #expect(abs(b.engine.level - 0.3) < 0.011); #expect(b.hw.wires[0]!.value(.brightness)! <= 31); #expect(b.engine.notice?.text.contains("your usual") == true)
    #expect(b.engine.habit.samples.count == 3, "its own changes teach it nothing")
  }
  @Test("A hand on the light wins, for an hour") func handWins() async {
    let b = await taught(); b.engine.useHabit(true); b.engine.setDesk(0.8); await b.quiet()
    b.engine.followHabit(slowly: false); await b.quiet(); #expect(b.engine.level == 0.8)
    b.later(3700); b.engine.followHabit(slowly: false); try? await Task.sleep(for: .seconds(2.2)); #expect(b.engine.level < 0.75)
  }
  @Test("What was learned survives a restart") func remembered() async {
    let b = await taught(); b.engine.saveNow(); let c = Bench(pair(), store: b.store); await c.start(); #expect(c.engine.habit.samples.count == 3)
  }

  @Test("A new monitor running slow is pointed out, and fixed on request") func slowMonitor() async {
    var d = pair(); let fast = d[0].size; d[0].size.refresh = 60; d[0].modes.append(fast)
    let b = Bench(d, patience: 30); await b.start(); #expect(b.engine.notice?.text == "Big runs at 60 Hz and can do 120")
    await b.engine.improve(b.screen("Big")); #expect(b.screen("Big").live.size.refresh == 120); #expect(b.engine.trial != nil)
  }
  @Test("A monitor that is fine gets no remark") func fine() async { let b = Bench(pair()); await b.start(); #expect(b.engine.notice == nil) }

  @Test("The shared screen has one identity and is gone after quitting") func shared() async {
    let b = Bench(pair()); await b.start(); let members = b.engine.desk!.members
    _ = await b.engine.startShared(width: 1920, height: 1080); #expect(b.hw.madeScreens.keys.contains(DeskEngine.sharedKey)); #expect(b.engine.desk!.members == members)
    await b.engine.shutDown(); #expect(b.hw.madeScreens.isEmpty); #expect(b.engine.sharedDisplay == nil)
  }
}
