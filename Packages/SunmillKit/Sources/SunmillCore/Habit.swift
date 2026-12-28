import Foundation

/// Learns how bright someone likes this desk, from nothing but the times they set it by hand.
///
/// A handful of examples is all there will ever be, so this is a small weighted average over similar moments
/// (same time of day, same room light, recent rather than old). It can always say what it is based on.
public struct LightHabit: Codable, Hashable, Sendable {
  public struct Sample: Codable, Hashable, Sendable {
    public var at: Date
    /// Minutes since midnight, local.
    public var minute: Int
    /// Light in the room, when the Mac can measure it.
    public var lux: Double?
    public var level: Double
  }
  public struct Guess: Equatable, Sendable {
    public var level: Double
    public var examples: Int
    public var usedRoom: Bool
  }
  public private(set) var samples: [Sample] = []
  /// Whether Sunmill may act on it, and whether it has already offered to.
  public var isOn = false
  public var offered = false
  public init() {}

  /// Only the last word counts: changes within 45 minutes of each other are one decision.
  public mutating func learn(level: Double, minute: Int, lux: Double?, at: Date) {
    samples.removeAll { abs($0.at.timeIntervalSince(at)) < 45 * 60 }
    samples.append(Sample(at: at, minute: minute, lux: lux, level: level))
    samples.sort { $0.at < $1.at }
    if samples.count > 240 { samples.removeFirst(samples.count - 240) }
  }
  public mutating func forget() { samples = []; offered = false; isOn = false }

  /// Nil until there are at least three similar moments on two different days.
  public func guess(minute: Int, lux: Double?, at: Date) -> Guess? {
    var sum = 0.0, weight = 0.0, near: [Sample] = []
    for s in samples {
      let gap = Double(min(abs(s.minute - minute), 1440 - abs(s.minute - minute)))
      var w = exp(-pow(gap / 80, 2) / 2)
      if let a = s.lux, let b = lux { w *= exp(-pow((log10(a + 1) - log10(b + 1)) / 0.35, 2) / 2) }
      if w > 0.3 { near.append(s) }
      w *= pow(0.5, max(0, at.timeIntervalSince(s.at)) / (21 * 86_400))
      sum += w * s.level; weight += w
    }
    let days = Set(near.map { Int(($0.at.timeIntervalSince1970 / 86_400).rounded(.down)) })
    guard near.count >= 3, days.count >= 2, weight > 0 else { return nil }
    return Guess(level: ((sum / weight) * 100).rounded() / 100, examples: near.count, usedRoom: lux != nil && near.contains { $0.lux != nil })
  }
}
