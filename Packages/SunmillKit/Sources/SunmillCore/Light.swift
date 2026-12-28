import Foundation

/// Light runs on one scale for every display:
///   -1 … 0   darker than the backlight can go, done in software
///    0 … 1   the display's own range
///    1 … 2   brighter than normal white, only on displays with headroom
public enum LightScale {
  public static let deepest = -1.0
  /// Darkest picture software dimming may produce. Never black: a display you cannot see is a display you cannot fix.
  public static let floor = 0.12
  /// At zero, Apple's own screens switch their backlight off altogether. This is the least they are sent.
  public static let appleFloor = 0.04
  /// Software-only displays reach this at 0, where a backlight would bottom out.
  static let softZero = 0.35

  public struct Output: Equatable, Sendable {
    /// 0…1 of the display's own brightness, or nil when it has none to set.
    public var hardware: Double?
    /// Multiplier on the picture. 1 leaves it alone.
    public var software: Double
    /// Multiplier above normal white. 1 is off.
    public var boost: Double
  }

  public static func output(_ level: Double, hasHardware: Bool, headroom: Double = 1) -> Output {
    let l = clamp(level, headroom: headroom)
    let boost = l > 1 ? 1 + (l - 1) * (min(headroom, 2) - 1) : 1
    if hasHardware {
      let soft = l < 0 ? 1 + l * (1 - floor) : 1
      return Output(hardware: min(max(l, 0), 1), software: soft, boost: boost)
    }
    let soft = l < 0 ? softZero + l * (softZero - floor) : softZero + min(l, 1) * (1 - softZero)
    return Output(hardware: nil, software: soft, boost: boost)
  }

  public static func clamp(_ l: Double, headroom: Double = 1) -> Double { min(max(l, deepest), headroom > 1.05 ? 2 : 1) }

  // Where a level sits along a control. The software and boost zones are shorter than the main range.
  static let lowZone = 0.16, highZone = 0.16
  public static func position(_ l: Double, boost: Bool = false) -> Double {
    let main = 1 - lowZone - (boost ? highZone : 0)
    if l < 0 { return lowZone * (1 + max(l, -1)) }
    if l <= 1 { return lowZone + l * main }
    return lowZone + main + min(l - 1, 1) * highZone
  }
  public static func level(at p: Double, boost: Bool = false) -> Double {
    let main = 1 - lowZone - (boost ? highZone : 0), p = min(max(p, 0), 1)
    if p < lowZone { return p / lowZone - 1 }
    if p <= lowZone + main { return min(1, (p - lowZone) / main) }
    return 1 + (p - lowZone - main) / highZone
  }
}

/// How one display follows the whole-desk level so it looks the same as its neighbours.
///
/// Two monitors at "50 %" rarely match. Each anchor records "when the desk is here, this display belongs there",
/// learned from the Seam or simply from someone nudging one display on its own.
public struct LightCurve: Codable, Hashable, Sendable {
  public struct Anchor: Codable, Hashable, Sendable {
    public var desk: Double, display: Double
    public init(desk: Double, display: Double) { self.desk = desk; self.display = display }
  }
  public private(set) var anchors: [Anchor]
  /// True once matched by eye on the Seam, not just inferred.
  public private(set) var matchedByEye: Bool

  public init(anchors: [Anchor] = [], matchedByEye: Bool = false) {
    self.anchors = []; self.matchedByEye = matchedByEye
    for a in anchors { insert(a) }
  }

  private var points: [Anchor] {
    var p = anchors
    if p.first.map({ $0.desk > 0.001 }) ?? true { p.insert(Anchor(desk: 0, display: min(0, p.first?.display ?? 0)), at: 0) }
    if p.last.map({ $0.desk < 0.999 }) ?? true { p.append(Anchor(desk: 1, display: max(1, p.last?.display ?? 1))) }
    return p
  }

  public func display(atDesk d: Double) -> Double {
    if d < 0 { return min(display(atDesk: 0), 0) * (1 + d) + d } // below zero every display fades together
    if d > 1 { return d }
    let p = points
    for (a, b) in zip(p, p.dropFirst()) where d <= b.desk {
      let t = b.desk > a.desk ? (d - a.desk) / (b.desk - a.desk) : 0
      return a.display + (b.display - a.display) * t
    }
    return p.last!.display
  }

  /// The desk level that puts this display at a given light: the curve read backwards.
  public func desk(forDisplay l: Double) -> Double {
    if l > 1 { return l }
    var lo = -1.0, hi = 1.0
    for _ in 0..<40 { let m = (lo + hi) / 2; if display(atDesk: m) < l { lo = m } else { hi = m } }
    return hi > 0.9999 ? 1 : hi
  }

  /// Teaches the curve one point. Nearby points are replaced, and the curve always keeps rising.
  public mutating func learn(desk: Double, display: Double, byEye: Bool = false) {
    guard (0...1).contains(desk) else { return }
    anchors.removeAll { abs($0.desk - desk) < 0.2 }
    insert(Anchor(desk: desk, display: min(max(display, 0), 1)))
    if byEye { matchedByEye = true }
  }

  private mutating func insert(_ a: Anchor) {
    anchors.removeAll { ($0.desk < a.desk && $0.display > a.display) || ($0.desk > a.desk && $0.display < a.display) || $0.desk == a.desk }
    anchors.append(a); anchors.sort { $0.desk < $1.desk }
  }
}
