import CoreGraphics
import Foundation
import SunmillCore
@testable import SunmillHardware
import Testing
@testable import SunmillDesk

@MainActor private func laptop(_ at: (Int, Int) = (0, 0)) -> LiveDisplay { FakeHardware.monitor(1, "Built-in Display", native: (3456, 2234), mm: (345, 223), at: at, looksLike: 1728, hz: 120, output: nil, port: "built-in", main: true, builtin: true) }
@MainActor private func docked() -> Bench {
  let b = Bench([laptop(), FakeHardware.monitor(5, "Big", native: (3840, 2160), mm: (700, 390), at: (1728, 0), looksLike: 1920, output: 0, serial: 777_777)])
  b.hw.appleLights = [1: 0.5]; return b
}

@Suite("Other people's desks", .serialized) @MainActor struct CompatibilityEngineTests {
  @Test("Brightness keys and the room move a MacBook's own light, and a wake leaves it there") func appleLightIsMacOSs() async {
    let b = docked(); await b.start(); b.later(60)
    #expect(b.screen("Built-in").lightSource == .apple)
    b.hw.send(.slept); b.hw.appleLights[1] = 0.8; b.hw.wires[0]!.set(.brightness, 5); let writes = b.hw.appleWrites; b.hw.send(.woke); await b.quiet()
    #expect(b.hw.appleLights[1] == 0.8); #expect(b.screen("Built-in").light == 0.8); #expect(b.hw.wires[0]!.value(.brightness) == 60); _ = writes
    b.hw.appleLights[1] = 0.3; let curve = b.engine.desk?.curves
    await b.engine.recheckMonitors(); #expect(b.screen("Built-in").light == 0.3); #expect(b.engine.desk?.curves == curve)
  }
  @Test("A built-in backlight never goes out altogether") func appleFloor() async {
    let b = docked(); await b.start()
    b.engine.setLight(b.screen("Built-in"), 0); #expect(b.hw.appleLights[1] == LightScale.appleFloor)
    await b.engine.recheckMonitors(); #expect(b.screen("Built-in").light == 0)
    b.engine.setLight(b.screen("Built-in"), -0.5); #expect(b.hw.dimming[1] != nil); #expect(b.hw.appleLights[1]! >= LightScale.appleFloor)
  }
  @Test("A monitor that could not answer at first gets its own backlight later") func lateAnswer() async {
    let b = Bench(pair()); b.hw.wires[2]!.mute = true; await b.start(); try? await Task.sleep(for: .milliseconds(5600))
    #expect(b.screen("Strip").lightSource == .software); b.engine.setLight(b.screen("Strip"), 0.5); #expect(b.hw.dimming[3] != nil)
    b.hw.wires[2]!.mute = false; await b.engine.recheckMonitors()
    #expect(b.screen("Strip").lightSource == .monitor); #expect(b.screen("Strip").light == 0.6); #expect(b.hw.dimming[3] == nil)
  }
  @Test("A display dimmed by the Mac stays dimmed right through a wake") func noFlash() async {
    let b = Bench(pair()); b.hw.wires[2]!.mute = true; await b.start(); try? await Task.sleep(for: .milliseconds(5600)); b.later(60)
    b.engine.setLight(b.screen("Strip"), 0.4); let dim = b.hw.dimming[3]; #expect(dim != nil)
    b.hw.send(.slept); b.hw.send(.woke); await b.quiet(); #expect(b.hw.dimming[3] == dim)
  }
  @Test("A dock that cannot carry the usual size does not make Sunmill forget it") func weakDock() async {
    let b = Bench(pair()); await b.start(); b.later(60); let usual = b.hw.displays[0].size, all = b.hw.displays[0].modes
    b.hw.send(.slept); b.hw.displays[0].modes = all.filter { !$0.matches(usual) }; b.hw.displays[0].size = b.hw.displays[0].modes.last!; b.hw.send(.woke); await b.quiet()
    #expect(b.engine.desk?.state.displays[b.screen("Big").id]?.size.width == usual.width)
    b.later(60); b.hw.send(.displaysChanged); await b.quiet(); #expect(b.engine.desk?.state.displays[b.screen("Big").id]?.size.width == usual.width)
    b.hw.send(.slept); b.hw.displays[0].modes = all; b.hw.send(.woke); await b.quiet(); #expect(b.hw.displays[0].size.matches(usual))
  }
  @Test("Unplugging the last lit monitor brings the laptop's own screen back") func laptopScreenReturns() async {
    let b = docked(); await b.start(); b.later(60)
    await b.engine.setConnected(b.screen("Built-in"), false); #expect(b.hw.displays.map(\.id) == [5])
    b.hw.displays = []; b.hw.send(.displaysChanged); await b.quiet(); #expect(b.hw.displays.map(\.id) == [1]); #expect(b.engine.switchedOff.isEmpty)
  }
  @Test("It comes back even when the monitor is unplugged while the Mac sleeps") func laptopScreenReturnsAsleep() async {
    let b = docked(); await b.start(); b.later(60); await b.engine.setConnected(b.screen("Built-in"), false)
    b.hw.send(.slept); b.hw.displays = []; b.hw.send(.displaysChanged); await b.quiet(); #expect(b.hw.displays.map(\.id) == [1])
  }
  @Test("Mirroring set up in System Settings is left alone, and its monitors still answer") func foreignMirroring() async {
    var d = pair(); d[1].copies = 5; let b = Bench(d); await b.start()
    #expect(b.screen("Big").lightSource == .monitor); await b.engine.shutDown(); #expect(b.hw.displays[1].copies == 5)
    let c = Bench(pair()); await c.start(); await c.engine.copy(c.screen("Big"), onto: c.screen("Strip")); #expect(c.hw.displays[1].copies == 5)
    await c.engine.shutDown(); #expect(c.hw.displays[1].copies == nil)
  }
  @Test("Brightness lands right whatever numbers a monitor counts in", arguments: [255, 80]) func wideBrightness(_ top: Int) async {
    for takesItsOwn in [true, false] {
      let b = Bench(pair()), w = b.hw.wires[0]!; w.top = top; let top100 = min(top, 100)
      if takesItsOwn { w.wide[0x10] = { min($0, top) } } else { w.wide[0x10] = { min($0, top100) * top / top100 } }; w.set(.brightness, top / 2); await b.start()
      let s = b.screen("Big"); #expect(abs(s.light - 0.5) < 0.02)
      b.engine.setLight(s, 0.8); try? await Task.sleep(for: .milliseconds(900))
      #expect(abs(Double(w.value(.brightness)!) - 0.8 * Double(top)) <= Double(top) * 0.03); #expect(s.complaint == nil)
      b.engine.setLight(s, 0.3); #expect(abs(Double(w.value(.brightness)!) - 0.3 * Double(top)) <= Double(top) * 0.03)
    }
  }
  @Test("Where macOS ignores color changes, Sunmill says so and still dims") func ignoredTables() async {
    let b = Bench(pair()); b.hw.ignoresTables = [3]; await b.start(); let s = b.screen("Strip")
    #expect(!b.engine.canAdjustPicture(s)); #expect(b.engine.canAdjustPicture(b.screen("Big"))); #expect(b.engine.whyNoPicture(s) != nil)
    #expect(await b.engine.answer(.init(.set, target: "Strip", value: 30, key: "warmth")).ok == false); #expect(b.engine.extras(s.id).picture.isNeutral)
    b.engine.setLight(s, -0.4); #expect(b.hw.dimming[3] != nil)
  }
  @Test("Only a Mac with a lid is called a laptop") func deskNames() async {
    for lid in [true, false] { let b = Bench([laptop()]); b.hw.appleLights = [1: 0.5]; b.hw.hasLid = lid; await b.start(); #expect(b.engine.desk?.name == (lid ? "Laptop alone" : "Desk")) }
  }

  struct Kind: Sendable, CustomTestStringConvertible { var name: String, native: (Int, Int), mm: (Double, Double), hz: Double = 60, link = true, apple = false, remote = false, turned = false; var testDescription: String { name } }
  @Test("Every kind of display can be sized, lit, dimmed and brought back", arguments: [
    Kind(name: "MacBook Air 13", native: (2560, 1664), mm: (290, 189), link: false, apple: true), Kind(name: "MacBook Pro 16", native: (3456, 2234), mm: (345, 223), hz: 120, link: false, apple: true),
    Kind(name: "5K Apple display", native: (5120, 2880), mm: (597, 336), link: false, apple: true), Kind(name: "6K", native: (6016, 3384), mm: (698, 393)),
    Kind(name: "Full HD office monitor", native: (1920, 1080), mm: (527, 296)), Kind(name: "QHD 165 Hz", native: (2560, 1440), mm: (597, 336), hz: 165), Kind(name: "4K 27 inch", native: (3840, 2160), mm: (597, 336)),
    Kind(name: "4K TV with no control channel", native: (3840, 2160), mm: (1430, 800), link: false), Kind(name: "Ultrawide", native: (3440, 1440), mm: (800, 335), hz: 100), Kind(name: "Super ultrawide", native: (5120, 1440), mm: (1193, 336), hz: 240),
    Kind(name: "8K", native: (7680, 4320), mm: (698, 392)), Kind(name: "Touch strip", native: (2560, 720), mm: (340, 96)), Kind(name: "Turned on its side", native: (1440, 2560), mm: (336, 597), turned: true),
    Kind(name: "Projector that gives no size", native: (1280, 800), mm: (0, 0), link: false), Kind(name: "Old 4:3 monitor", native: (1280, 1024), mm: (376, 301)), Kind(name: "USB adapter or AirPlay", native: (1920, 1080), mm: (0, 0), link: false, remote: true)])
  func matrix(_ k: Kind) async {
    var d = FakeHardware.monitor(8, k.name, native: k.native, mm: k.mm, at: (0, 0), hz: k.hz, output: k.link ? 1 : nil, port: k.link ? nil : "x", serial: 5, main: true)
    d.isRemote = k.remote; if k.turned { d.rotation = 90 }
    let other = FakeHardware.monitor(9, "Beside", native: (1920, 1080), mm: (527, 296), at: (d.size.width, 0), output: 3, serial: 6)
    let b = Bench([d, other]); if k.apple { b.hw.appleLights = [8: 0.5] }; if k.remote { b.hw.ignoresTables = [8] }
    await b.start(); b.later(60); let s = b.engine.screens.first { $0.live.id == 8 }!
    #expect(s.checked); #expect(s.lightSource == (k.apple ? .apple : k.link ? .monitor : .software))
    #expect(!s.choices.isEmpty); #expect(s.choices.contains { $0.spec.matches(s.live.size) })
    if k.remote || k.turned { #expect(!s.choices.contains { $0.spec.viaVirtual }) }
    for l in [1, 0.4, 0, -0.6, 0.7] { b.engine.setLight(s, l); #expect(s.light == l) }
    #expect((b.hw.dimming[8] != nil) == (!k.apple && !k.link))
    #expect(b.engine.map.frames.values.allSatisfy { r in [r.minX, r.minY, r.width, r.height].allSatisfy(\.isFinite) && r.width > 0 })
    // Another size, kept, scrambled by a wake, put back.
    if let c = s.choices.first(where: { !$0.spec.viaVirtual && !$0.spec.matches(s.live.size) }) { await b.engine.tryOut(c, on: s); await b.engine.keep(); #expect(s.live.size.matches(c.spec)) }
    let kept = b.hw.displays[0].size; b.later(60)
    b.hw.send(.slept); b.hw.displays[0].size = b.hw.displays[0].modes[0]; b.hw.displays[1].bounds.origin = CGPoint(x: -1920, y: 0); b.hw.send(.woke); await b.quiet()
    #expect(b.hw.displays[0].size.matches(kept)); #expect(b.hw.displays[1].bounds.minX > 0)
  }

  @Test("A monitor's answer counts only when it adds up") func answers() {
    var r: [UInt8] = [0x6E, 0x88, 0x02, 0, 0x10, 0, 0, 100, 0, 42, 0]; func sum(_ x: [UInt8]) -> UInt8 { x[0..<10].reduce(0x50, ^) }
    r[10] = sum(r); #expect(MonitorLink.answer(r, to: 0x10) == .reading(.init(value: 42, maximum: 100))); #expect(MonitorLink.answer(r, to: 0x12) == .none)
    r[1] = 0x80; #expect(MonitorLink.answer(r, to: 0x10) == .reading(.init(value: 42, maximum: 100))) // wrong length, right sum
    r[9] = 43; #expect(MonitorLink.answer(r, to: 0x10) == .none)
    r[1] = 0x88; r[3] = 1; r[10] = sum(r); #expect(MonitorLink.answer(r, to: 0x10) == .refused); #expect(MonitorLink.answer([], to: 0x10) == .none)
  }
}
