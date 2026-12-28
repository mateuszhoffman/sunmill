import Foundation

/// Adjustments to the picture itself, made by this Mac through the display's color table.
public struct Tuning: Codable, Hashable, Sendable {
  /// -1 to 1, zero changes nothing.
  public var contrast = 0.0, midtones = 0.0
  /// -1 is cool, 1 is warm.
  public var warmth = 0.0
  /// How much of each color is left, 0.2 to 1.
  public var red = 1.0, green = 1.0, blue = 1.0
  public var inverted = false
  public init(contrast: Double = 0, midtones: Double = 0, warmth: Double = 0, red: Double = 1, green: Double = 1, blue: Double = 1, inverted: Bool = false) {
    self.contrast = contrast; self.midtones = midtones; self.warmth = warmth; self.red = red; self.green = green; self.blue = blue; self.inverted = inverted
  }
  public var isNeutral: Bool { self == Tuning() }
  /// Kept in ranges where the screen can always be read.
  public var safe: Tuning {
    func c(_ v: Double, _ lo: Double, _ hi: Double) -> Double { v.isFinite ? min(max(v, lo), hi) : hi }
    return Tuning(contrast: c(contrast, -1, 1), midtones: c(midtones, -1, 1), warmth: c(warmth, -1, 1), red: c(red, 0.2, 1), green: c(green, 0.2, 1), blue: c(blue, 0.2, 1), inverted: inverted)
  }
  /// Share of each color after warmth and the three sliders.
  public var gains: (red: Double, green: Double, blue: Double) {
    let p = safe, w = max(p.warmth, 0), c = max(-p.warmth, 0)
    let r = p.red * (1 - 0.32 * c), g = p.green * (1 - 0.24 * w) * (1 - 0.10 * c), b = p.blue * (1 - 0.62 * w)
    // All three turned down together would only make the screen dark, and brightness does that better.
    let lift = max(1, 0.4 / max(r, g, b))
    return (r * lift, g * lift, b * lift)
  }
  /// Where an input level lands before the display's own calibration is applied.
  public func tone(_ x: Double) -> Double {
    let p = safe
    var y = 0.5 + (x - 0.5) * (p.contrast >= 0 ? 1 + p.contrast * 0.8 : 1 + p.contrast * 0.6)
    y = pow(min(max(y, 0), 1), pow(2, -p.midtones * 0.8))
    return p.inverted ? 1 - y : y
  }
  /// One color's table, drawn from the calibration macOS had loaded, so a color profile keeps working underneath.
  public func table(_ calibrated: [Float], gain: Double, dimming: Double = 1) -> [Float] {
    let n = calibrated.count
    guard n > 1 else { return calibrated }
    return (0..<n).map { i in
      let at = tone(Double(i) / Double(n - 1)) * Double(n - 1), lo = min(Int(at), n - 2), t = Float(at - Double(lo))
      return (calibrated[lo] + (calibrated[lo + 1] - calibrated[lo]) * t) * Float(gain * dimming)
    }
  }
}
