import Foundation
import Testing
@testable import SunmillCore

@Suite("The way out of Cleaning Mode") struct WayOutTests {
  private func press(_ w: inout WayOut, at t: TimeInterval) -> Bool { let r = w.modifiers(command: true, others: false, at: t); _ = w.modifiers(command: false, others: false, at: t + 0.1); return r }
  @Test func fivePressesEndIt() { var w = WayOut(); #expect((0..<5).map { press(&w, at: 100 + Double($0) * 0.4) } == [false, false, false, false, true]) }
  @Test("Any other key starts the count again") func wiping() {
    var w = WayOut(); for i in 0..<4 { _ = press(&w, at: 100 + Double(i) * 0.3) }
    w.otherKey(); #expect(w.count == 0); #expect(!press(&w, at: 101.5))
    _ = w.modifiers(command: false, others: true, at: 101.7); #expect(w.count == 0)
  }
  @Test func slowPressesDoNotAddUp() { var w = WayOut(); for i in 0..<20 { #expect(!press(&w, at: 100 + Double(i) * 3)) }; #expect(w.count == 1) }
  @Test("The ⌘ of the shortcut that started it, and one held down, are not presses") func held() {
    var w = WayOut(isDown: true); _ = w.modifiers(command: true, others: false, at: 100); #expect(w.count == 0)
    _ = w.modifiers(command: false, others: false, at: 100.1); for i in 0..<9 { _ = w.modifiers(command: true, others: false, at: 100.2 + Double(i) / 10) }; #expect(w.count == 1)
  }
  @Test func onlyTypedNeverFromALink() {
    #expect(Command.parse(["clean"])?.verb == .clean); #expect(Command.parse(["clean", "Dell"]) == nil)
    #expect(Command.parse(link: URL(string: "sunmill://clean")!) == nil)
  }
}
