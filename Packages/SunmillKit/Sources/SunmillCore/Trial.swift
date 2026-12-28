import Foundation

/// A risky change that undoes itself unless someone keeps it.
///
/// The state machine is pure: callers feed it the time. That makes "reverts by itself" testable without waiting.
public struct Trial<Baseline: Sendable>: Sendable {
  public enum End: Equatable, Sendable { case kept, putBack, ranOut, failed }
  public enum Phase: Equatable, Sendable { case applying, waiting(until: Date), over(End) }

  public let baseline: Baseline
  public let patience: TimeInterval
  public private(set) var phase: Phase = .applying

  public init(baseline: Baseline, patience: TimeInterval = 12) { self.baseline = baseline; self.patience = patience }

  /// The change is on screen. The clock starts now, not when it was requested, so a slow monitor loses no time.
  public mutating func applied(at t: Date) { if phase == .applying { phase = .waiting(until: t.addingTimeInterval(patience)) } }
  public mutating func applyFailed() -> Baseline? { finish(.failed) }
  public mutating func keep(at t: Date) -> Bool {
    guard case .waiting(let until) = phase, t < until else { return false }
    phase = .over(.kept); return true
  }
  /// Each of these returns the baseline to restore, once. A second call returns nil.
  public mutating func putBack() -> Baseline? { finish(.putBack) }
  public mutating func tick(at t: Date) -> Baseline? {
    guard case .waiting(let until) = phase, t >= until else { return nil }
    return finish(.ranOut)
  }
  public func remaining(at t: Date) -> TimeInterval {
    guard case .waiting(let until) = phase else { return 0 }
    return max(0, until.timeIntervalSince(t))
  }
  private mutating func finish(_ end: End) -> Baseline? {
    if case .over = phase { return nil }
    phase = .over(end); return baseline
  }
}
