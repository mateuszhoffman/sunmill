import Foundation
import Testing
@testable import SunmillCore

@Suite("Macs and displays nobody here owns") struct CompatibilityTests {
  @Test("Every known way a Mac names a video pipe", arguments: [
    ("IOService:/AppleARMPE/arm-io@10F00000/dispext2@2C000000/AppleH16Display", 2), ("/arm-io/dcpext3@2E00000/dispextE:dcpav-service-epic:0", 3),
    ("/arm-io/dcpext@71C00000/x", 0), ("/arm-io/dispext@70000000/x", 0), // M1
    ("/arm-io/disp0@32000000/IOMobileFramebufferShim", 100), ("/arm-io/dcp@33C00000/dispextE:dcpav-service-epic:0", 100), // HDMI on a Mac mini
    ("/arm-io/dispext10@1/x", 10)])
  func pipes(_ place: String, _ n: Int) { #expect(VideoPipe.number(in: place) == n) }
  @Test func aPlaceWithoutAPipeSaysSo() { for p in ["", "/arm-io/usb-drd1@0/x", "/dcpav@1", "/x/dispatch@3"] { #expect(VideoPipe.number(in: p) == nil) } }

  @Test("A display without a place is waited for, then used") func wakeWatch() {
    var w = WakeWatch(); let t = Date(timeIntervalSince1970: 0)
    func waited(_ s: TimeInterval) -> Bool { w.hasWaited(7, now: t + s) }
    #expect([waited(0), waited(3), waited(WakeWatch.patience)] == [false, false, true])
    w.placed(7); #expect([waited(60)] == [false])
    w.keep([]); #expect([waited(120)] == [false])
  }

  static let dell = SheetIdentity(vendor: 0x10AC, product: 0x4321, serial: 9), twin = SheetIdentity(vendor: 0x10AC, product: 0x4321, serial: 10), lg = SheetIdentity(vendor: 0x1E6D, product: 0x77, serial: 1)
  static func sheet(_ i: SheetIdentity) -> Data {
    func b(_ v: UInt32, _ s: UInt32) -> UInt8 { UInt8(v >> s & 0xFF) }
    return Data([0, 255, 255, 255, 255, 255, 255, 0, b(i.vendor, 8), b(i.vendor, 0), b(i.product, 0), b(i.product, 8), b(i.serial, 0), b(i.serial, 8), b(i.serial, 16), b(i.serial, 24)] + [UInt8](repeating: 0, count: 112))
  }
  @Test func aDataSheetSaysWhoItIs() {
    let big = SheetIdentity(vendor: 0x10AC, product: 0xF00D, serial: 0xFEDC_BA98)
    #expect(SheetIdentity(Self.sheet(big)) == big)
    #expect(SheetIdentity(Data()) == nil); #expect(SheetIdentity(Data(repeating: 0, count: 128)) == nil)
  }
  @Test("Pipe numbers settle it without asking any monitor") func pairByPipe() {
    var asked = 0
    #expect(ChannelMatch.pair(displays: [(0, Self.dell), (2, Self.lg)], channels: [2, 0]) { _ in asked += 1; return nil } == [0: 1, 2: 0]); #expect(asked == 0)
  }
  @Test("Where the numbers disagree, monitors are told apart by who they are") func pairBySheet() {
    let sheets = [Self.lg, Self.twin, Self.dell]
    #expect(ChannelMatch.pair(displays: [(1, Self.dell), (2, Self.lg), (3, Self.twin)], channels: [nil, 7, nil]) { sheets[$0] } == [1: 2, 2: 0, 3: 1])
  }
  @Test("A channel that belongs to another monitor is never handed out") func noWrongMatch() {
    #expect(ChannelMatch.pair(displays: [(1, Self.dell)], channels: [nil]) { _ in Self.lg }.isEmpty)
    #expect(ChannelMatch.pair(displays: [(1, Self.dell)], channels: [nil]) { _ in nil } == [1: 0])
    #expect(ChannelMatch.pair(displays: [(1, Self.dell), (2, Self.lg)], channels: [nil]) { _ in nil }.isEmpty)
  }

  @Test("Chips that show nothing of a color table") func chips() {
    for c in ["Apple M5 Pro", "Apple A18 Pro"] { #expect(MacFacts.ignoresColorTable(chip: c, builtin: true)); #expect(MacFacts.ignoresColorTable(chip: c, builtin: false)) }
    #expect(MacFacts.ignoresColorTable(chip: "Apple M5 Max", builtin: true)); #expect(!MacFacts.ignoresColorTable(chip: "Apple M5 Max", builtin: false))
    for c in ["Apple M1", "Apple M2 Ultra", "Apple M3 Pro", "Apple M4 Max", "Apple M5", ""] { #expect(!MacFacts.ignoresColorTable(chip: c, builtin: true)) }
  }
  @Test("Brighter than white only where the light is really there") func headroom() {
    #expect(MacFacts.headroom(potential: 16, builtin: true, hdrOn: false) == 16) // XDR laptop
    #expect(MacFacts.headroom(potential: 2, builtin: true, hdrOn: false) == 1) // MacBook Air
    #expect(MacFacts.headroom(potential: 5, builtin: false, hdrOn: false) == 1); #expect(MacFacts.headroom(potential: 5, builtin: false, hdrOn: true) == 5)
    #expect(MacFacts.headroom(potential: 0, builtin: false, hdrOn: true) == 1)
  }
  @Test("59.94 and 60 Hz are told apart") func closestRefresh() {
    let all = [60, 59.94, 50, 120].map { SizeSpec(width: 1920, height: 1080, pixelWidth: 3840, pixelHeight: 2160, refresh: $0) }
    for i in 0..<4 { #expect(SizeSpec.closest(to: all[i], in: all) == i) }
    #expect(SizeSpec.closest(to: .init(width: 1280, height: 720, pixelWidth: 1280, pixelHeight: 720, refresh: 60), in: all) == nil)
  }
}
