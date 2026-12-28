import Testing
@testable import SunmillCore

@Suite("Brightness keys") struct BrightnessKeyTests {
  @Test("Every way a keyboard asks for more or less light") func directions() {
    #expect(BrightnessKey.direction(media: 2) == 1); #expect(BrightnessKey.direction(media: 3) == -1)
    for plain in [true, false] { #expect(BrightnessKey.direction(key: 144, plain: plain, usesFunctionKeys: false) == 1); #expect(BrightnessKey.direction(key: 145, plain: plain, usesFunctionKeys: false) == -1) }
    #expect(BrightnessKey.direction(key: 113, plain: true, usesFunctionKeys: true) == 1); #expect(BrightnessKey.direction(key: 107, plain: true, usesFunctionKeys: true) == -1)
  }
  @Test("Nothing else is touched") func others() {
    for c in 0..<128 where c != 107 && c != 113 { #expect(BrightnessKey.direction(key: c, plain: true, usesFunctionKeys: true) == nil) }
    for c in [107, 113] { #expect(BrightnessKey.direction(key: c, plain: true, usesFunctionKeys: false) == nil); #expect(BrightnessKey.direction(key: c, plain: false, usesFunctionKeys: true) == nil) }
    for c in [0, 1, 7, 16, 19, 20] { #expect(BrightnessKey.direction(media: c) == nil) }
  }
}
