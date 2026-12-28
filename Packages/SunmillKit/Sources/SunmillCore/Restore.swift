import Foundation

/// One thing to put back. Steps are ordered so each one starts from a picture the next can rely on.
public enum RestoreStep: Hashable, Sendable {
  case leaveVirtual(UUID)
  case rotate(UUID, Int)
  /// Sizes and positions go in one change, so windows move once.
  case arrange([Placement])
  case enterVirtual(UUID, SizeSpec)
  case color(UUID, String)
  case light(UUID, Double)
  case volume(UUID, Double)
}

public struct Placement: Hashable, Sendable {
  public var id: UUID
  public var size: SizeSpec?
  public var origin: Spot
  public init(id: UUID, size: SizeSpec?, origin: Spot) { self.id = id; self.size = size; self.origin = origin }
}

public struct RestorePlan: Hashable, Sendable {
  public var steps: [RestoreStep] = []
  /// Displays that no longer offer the size they had. They keep the size macOS gave them.
  public var unavailable: [UUID] = []
  public var isEmpty: Bool { steps.isEmpty }
}

public enum RestorePlanner {
  /// - Parameters:
  ///   - offers: whether a display can still run at a size.
  ///   - trusted: displays whose identity is certain enough to act on without asking.
  public static func plan(now: DeskState, want: DeskState, trusted: Set<UUID>, offers: (UUID, SizeSpec) -> Bool) -> RestorePlan {
    var plan = RestorePlan()
    var placements: [Placement] = [], enter: [RestoreStep] = [], soft: [RestoreStep] = []
    var moved = false
    for (id, target) in want.displays.sorted(by: { $0.key.uuidString < $1.key.uuidString }) {
      guard trusted.contains(id), let live = now.displays[id] else { continue }
      if live.rotation != target.rotation { plan.steps.append(.rotate(id, target.rotation)) }

      var size: SizeSpec?
      if !live.size.matches(target.size) {
        if target.size.viaVirtual { enter.append(.enterVirtual(id, target.size)) }
        else if offers(id, target.size) {
          if live.size.viaVirtual { plan.steps.append(.leaveVirtual(id)) }
          size = target.size
        } else { plan.unavailable.append(id) }
      }
      if size != nil || live.origin != target.origin { moved = true }
      placements.append(Placement(id: id, size: size, origin: target.origin))

      if let p = target.colorProfile, p != live.colorProfile { soft.append(.color(id, p)) }
      if let l = target.light, live.light.map({ abs($0 - l) > 0.004 }) ?? true { soft.append(.light(id, l)) }
      if let v = target.volume, let lv = live.volume, abs(lv - v) > 0.004 { soft.append(.volume(id, v)) }
    }
    // A display that lost its size would leave holes or overlaps, so positions are only replayed when every size fits.
    if moved && plan.unavailable.isEmpty { plan.steps.append(.arrange(placements)) }
    else if placements.contains(where: { $0.size != nil }) {
      plan.steps.append(.arrange(placements.filter { $0.size != nil }))
    }
    plan.steps += enter + soft
    return plan
  }
}

/// Decides whether a change on the desk was made by a person (learn it) or by macOS shuffling after a wake,
/// a dock or a new cable (undo it).
public struct ChangeJudge: Sendable {
  public enum Verdict: Equatable, Sendable { case learn, restore }
  /// macOS can keep rearranging for several seconds after displays return.
  public static let unsettled: TimeInterval = 12
  private var disturbed: Date?
  public init() {}

  public mutating func disturbance(at t: Date) { disturbed = t }
  /// Called once a restore has been checked and held.
  public mutating func settled() { disturbed = nil }
  public func verdict(at t: Date) -> Verdict {
    guard let d = disturbed else { return .learn }
    return t.timeIntervalSince(d) < Self.unsettled ? .restore : .learn
  }
}
