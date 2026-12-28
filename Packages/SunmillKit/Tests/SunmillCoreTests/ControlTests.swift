import CoreGraphics
import Foundation
import SunmillCore
import Testing

@Suite("Picture adjustments") struct TuningTests {
  let straight = (0..<256).map { Float($0) / 255 }
  @Test func neutralChangesNothing() { let t = Tuning(); #expect(t.isNeutral); for (a, b) in zip(t.table(straight, gain: 1), straight) { #expect(abs(a - b) < 1e-4) } }
  @Test func warmthTakesBlueNotRed() { let g = Tuning(warmth: 1).gains; #expect(g.red == 1); #expect(g.blue < g.green && g.green < 1); let c = Tuning(warmth: -1).gains; #expect(c.blue == 1 && c.red < 1) }
  @Test func contrastKeepsTheMiddle() { let t = Tuning(contrast: 1); #expect(abs(t.tone(0.5) - 0.5) < 1e-9); #expect(t.tone(0.25) < 0.25 && t.tone(0.75) > 0.75) }
  @Test func midtonesBrighten() { #expect(Tuning(midtones: 1).tone(0.4) > 0.4); #expect(Tuning(midtones: -1).tone(0.4) < 0.4) }
  @Test func invertedIsReversed() { let t = Tuning(inverted: true).table(straight, gain: 1); #expect(t[0] > 0.99 && t[255] < 0.01) }
  @Test("No combination can hide the screen") func alwaysReadable() {
    for c in [-9.0, -1, 1, 9] { for m in [-9.0, -1, 1, 9] { for w in [-9.0, 1] { for v in [false, true] {
      let t = Tuning(contrast: c, midtones: m, warmth: w, red: -4, green: 0, blue: .nan, inverted: v), g = t.gains, out = t.table(straight, gain: max(g.red, g.green, g.blue))
      #expect(out.max()! - out.min()! > 0.12)
    } } } }
  }
  @Test func calibrationStaysUnderneath() { let bent = straight.map { $0 * 0.8 }; #expect(abs(Tuning(warmth: 0.5).table(bent, gain: 1)[255] - 0.8) < 1e-4) }
}

@Suite("Placing displays") struct PlacingTests {
  let a = UUID(), b = UUID(), c = UUID()
  var rects: [UUID: CGRect] { [a: CGRect(x: 0, y: 0, width: 2000, height: 1000), b: CGRect(x: 2000, y: 0, width: 1000, height: 600)] }
  @Test func eachSide() {
    #expect(Arrangement.beside(rects, b, .left, of: a, main: a)[b] == Spot(-1000, 200)); #expect(Arrangement.beside(rects, b, .right, of: a, main: a)[b] == Spot(2000, 200))
    #expect(Arrangement.beside(rects, b, .above, of: a, main: a)[b] == Spot(500, -600)); #expect(Arrangement.beside(rects, b, .below, of: a, main: a)[b] == Spot(500, 1000))
  }
  @Test func movingTheMainOneKeepsItAtZero() { let r = Arrangement.beside(rects, a, .right, of: b, main: a); #expect(r[a] == Spot(0, 0)); #expect(r[b] == Spot(-1000, 200)) }
  @Test func aDropSnapsToAnEdgeAndNeverOverlaps() {
    let r = Arrangement.dropped(rects, b, at: CGPoint(x: 300, y: 900), main: a); #expect(r[b] == Spot(300, 1000))
    var three = rects; three[c] = CGRect(x: 0, y: 1000, width: 2000, height: 500)
    let s = Arrangement.dropped(three, b, at: CGPoint(x: 300, y: 900), main: a)[b]!, box = CGRect(x: s.x, y: s.y, width: 1000, height: 600)
    #expect(!box.insetBy(dx: 2, dy: 2).intersects(three[a]!) && !box.insetBy(dx: 2, dy: 2).intersects(three[c]!))
  }
}

@Suite("Typed commands") struct CommandTests {
  private func p(_ s: String) -> Request? { Command.parse(s.split(separator: " ").map(String.init)) }
  @Test func readsNamesWithSpaces() {
    let r = p("set Xeneon Edge contrast 60"); #expect(r?.verb == .set && r?.target == "Xeneon Edge" && r?.key == "contrast" && r?.value == 60)
    #expect(p("light 40")?.target == nil); #expect(p("light Studio Display -20")?.target == "Studio Display"); #expect(p("black Dell on")?.value == 1); #expect(p("mirror Edge Dell")?.key == "Dell")
  }
  @Test func aHeldPictureKeepsItsOwnBars() {
    let password = CGRect(x: 0.1, y: 0.1, width: 0.2, height: 0.05)
    // The window with the password is gone from the live screen, but the audience still sees the held picture of it.
    #expect(SharedCovers.shown(live: [], held: [password], guards: true).audience == [password]); #expect(SharedCovers.shown(live: [], held: [password], guards: true).owner.isEmpty)
    #expect(SharedCovers.shown(live: [password], held: nil, guards: true).audience == [password]); #expect(SharedCovers.shown(live: [password], held: [password], guards: false).audience.isEmpty)
  }
  @Test func refusesHalfSentences() { for s in ["", "light", "set Dell contrast", "off", "black on", "dance", "hdr Dell", "dark"] { #expect(p(s) == nil, "\(s)") } }
  @Test("A web page cannot switch a screen off, make it dark or send it to another input") func links() {
    func l(_ s: String) -> Request? { Command.parse(link: URL(string: s)!) }
    #expect(l("sunmill://light/Dell%20U3225QE/70")?.target == "Dell U3225QE"); #expect(l("sunmill://scene/Evening")?.verb == .scene)
    for s in ["sunmill://off/Dell", "sunmill://black/Dell/on", "sunmill://light/-100", "sunmill://light/0", "sunmill://set/Dell/input/17", "sunmill://mirror/Dell/Edge", "https://light/70",
      // Numbers that would crash the app, answering "Keep this?" for its owner, and changing what an audience sees.
      "sunmill://light/nan", "sunmill://light/inf", "sunmill://size/e/1e300", "sunmill://refresh/Dell/-1e300", "sunmill://keep", "sunmill://back", "sunmill://share/live", "sunmill://share/off"] { #expect(l(s) == nil, "\(s)") }
  }
}

@Suite("Older files") struct OldFileTests {
  @Test func aFileWithoutExtrasLoads() throws {
    let l = try JSONDecoder().decode(Library.self, from: Data(#"{"version":1,"known":[],"desks":[],"virtualScreens":[]}"#.utf8)); #expect(l.extras == nil && l.groups == nil)
    let e = try JSONDecoder().decode(DisplayExtras.self, from: Data(#"{"corners":12}"#.utf8)); #expect(e.corners == 12 && e.followsDesk && e.picture.isNeutral)
  }
  @Test func ownSizesAreOfferedAndNeverThinnedAway() {
    let p = PanelFacts(nativeWidth: 3840, nativeHeight: 2160, widthMM: 700, heightMM: 394, maxRefresh: 60, directLimit: 6720)
    // The Xeneon Edge: its own pixels are in use, and a virtual screen offers the same width twice as sharp.
    let e = PanelFacts(nativeWidth: 2560, nativeHeight: 720, widthMM: 337, heightMM: 95, maxRefresh: 60), own = SizeSpec(width: 2560, height: 720, pixelWidth: 2560, pixelHeight: 720, refresh: 60)
    #expect(SizeLadder.choices(modes: [own], panel: e, canMirror: true, current: own).contains { $0.spec == own })
    let c = SizeLadder.choices(modes: [SizeSpec(width: 3360, height: 1890, pixelWidth: 6720, pixelHeight: 3780, refresh: 60)], panel: p, canMirror: true, current: nil, own: [3400, 1200])
    #expect(c.contains { $0.spec.width == 3400 && $0.spec.viaVirtual }); #expect(c.contains { $0.spec.width == 1200 }); #expect(c.contains { $0.spec.width == 3360 })
  }
}
