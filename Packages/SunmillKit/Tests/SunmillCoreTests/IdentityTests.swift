import Foundation
import Testing
@testable import SunmillCore

@Suite("Display identity") struct IdentityTests {
  func twin(_ port: String?) -> Fingerprint { Fingerprint(vendor: 10, product: 20, serial: 0x0101_0101, port: port, name: "Twin") }
  func dell(serial: UInt32 = 1_234_567_890, port: String? = "0.0.1") -> Fingerprint {
    Fingerprint(vendor: 4268, product: 17270, serial: serial, textSerial: "EXAMPLE1", year: 2026, week: 21, port: port, name: "Dell U3225QE")
  }

  @Test("Factory placeholder serials are not trusted", arguments: [0, 1, 0x0101_0101, 0xFFFF_FFFF, 0x2020_2020] as [UInt32])
  func placeholders(_ s: UInt32) { #expect(Fingerprint(vendor: 1, product: 1, serial: s).serialKey == nil) }

  @Test func realSerialsAreTrusted() {
    #expect(dell().serialKey == "t:EXAMPLE1")
    #expect(Fingerprint(vendor: 1, product: 1, serial: 1_234_567_890).serialKey != nil)
    #expect(Fingerprint(vendor: 1, product: 1, serial: 0, textSerial: "00000000").serialKey == nil)
  }

  @Test func sameDisplayOnAnotherPortIsStillItself() {
    let k = KnownDisplay(fingerprint: dell())
    let m = IdentityResolver.resolve(connected: [dell(port: "0.2.0")], known: [k])
    #expect(m[0].known.id == k.id); #expect(m[0].certainty == .certain)
    #expect(m[0].known.fingerprint.port == "0.2.0")
  }

  @Test func twinsKeepTheirPlacesWhateverOrderMacOSListsThem() {
    let a = KnownDisplay(fingerprint: twin("0.0.0")), b = KnownDisplay(fingerprint: twin("0.2.0"))
    for order in [[twin("0.0.0"), twin("0.2.0")], [twin("0.2.0"), twin("0.0.0")]] {
      for known in [[a, b], [b, a]] {
        let m = IdentityResolver.resolve(connected: order, known: known)
        for (c, r) in zip(order, m) { #expect(r.known.id == (c.port == "0.0.0" ? a.id : b.id)); #expect(r.certainty == .byPort) }
      }
    }
  }

  @Test func oneTwinMovedIsFoundByElimination() {
    let a = KnownDisplay(fingerprint: twin("0.0.0")), b = KnownDisplay(fingerprint: twin("0.2.0"))
    let m = IdentityResolver.resolve(connected: [twin("0.1.0"), twin("0.2.0")], known: [a, b])
    #expect(m[0].known.id == a.id); #expect(m[1].known.id == b.id)
  }

  @Test("Twins that both moved are never guessed silently") func bothTwinsMoved() {
    let a = KnownDisplay(fingerprint: twin("0.0.0")), b = KnownDisplay(fingerprint: twin("0.2.0"))
    let m = IdentityResolver.resolve(connected: [twin("0.1.0"), twin("0.3.0")], known: [a, b])
    #expect(m.allSatisfy { $0.certainty == .needsHelp })
    #expect(Set(m.map(\.known.id)) == [a.id, b.id])
  }

  @Test func oneOfTwoTwinsReturningAlone() {
    let a = KnownDisplay(fingerprint: twin("0.0.0")), b = KnownDisplay(fingerprint: twin("0.2.0"))
    #expect(IdentityResolver.resolve(connected: [twin("0.2.0")], known: [a, b])[0].known.id == b.id)
    #expect(IdentityResolver.resolve(connected: [twin("0.7.0")], known: [a, b])[0].certainty == .needsHelp)
  }

  @Test func twinsWithTheSameSerialAreStillSeparated() {
    var x = dell(port: "0.0.1"), y = dell(port: "0.2.0"); x.name = "X"; y.name = "Y"
    let m = IdentityResolver.resolve(connected: [x, y], known: [])
    #expect(m[0].known.id != m[1].known.id); #expect(m.allSatisfy { $0.certainty == .new })
    let again = IdentityResolver.resolve(connected: [y, x], known: m.map(\.known))
    #expect(again[0].known.id == m[1].known.id); #expect(again[1].known.id == m[0].known.id)
  }

  @Test func aNewDisplayIsNew() {
    let m = IdentityResolver.resolve(connected: [dell(), twin("0.2.0")], known: [KnownDisplay(fingerprint: dell())])
    #expect(m[0].certainty == .certain); #expect(m[1].certainty == .new)
  }

  @Test func sayingWhichIsWhichSticks() {
    let a = KnownDisplay(fingerprint: twin("0.0.0")), b = KnownDisplay(fingerprint: twin("0.2.0"))
    var lib = Library(); lib.known = [a, b]; lib.swapIdentities(a.id, b.id)
    let m = IdentityResolver.resolve(connected: [twin("0.0.0"), twin("0.2.0")], known: lib.known)
    #expect(m[0].known.id == b.id); #expect(m[1].known.id == a.id)
  }
}
