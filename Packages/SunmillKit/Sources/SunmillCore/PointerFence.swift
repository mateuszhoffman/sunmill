import CoreGraphics

/// Decides when the pointer belongs to the shared screen. It goes there when its window is clicked, or while something
/// is being dragged, and never by wandering over an edge. Pushing on past an edge brings it home.
public struct PointerFence: Sendable {
  public enum Act: Equatable, Sendable { case none, putBack(CGPoint), leave(CGPoint) }
  /// The shared screen, in global coordinates.
  public var area: CGRect
  public private(set) var isInside = false
  private var last: CGPoint?
  private var push = 0.0
  /// How far to push past an edge. The menu bar and the Dock live at the edges, so touching one is not leaving.
  static let effort = 140.0
  public init(area: CGRect) { self.area = area }

  public mutating func enter() { isInside = true; push = 0; last = nil }

  /// `leave` carries where on the shared screen it left, from 0 to 1 each way.
  public mutating func moved(to p: CGPoint, delta: CGVector, dragging: Bool) -> Act {
    let within = area.contains(p)
    defer { if !within { last = p } }
    if !isInside {
      if within { if dragging { isInside = true; push = 0; return .none }; return last.map { .putBack($0) } ?? .none }
      return .none
    }
    if !within { if dragging { isInside = false; return .none }; isInside = false; return .leave(fraction(p)) }
    let out = max(p.x <= area.minX + 1 ? -delta.dx : 0, p.x >= area.maxX - 2 ? delta.dx : 0, p.y <= area.minY + 1 ? -delta.dy : 0, p.y >= area.maxY - 2 ? delta.dy : 0)
    if out > 0 { push += out } else if delta.dx != 0 || delta.dy != 0 { push = 0 }
    if push > Self.effort, !dragging { isInside = false; push = 0; return .leave(fraction(p)) }
    return .none
  }
  private func fraction(_ p: CGPoint) -> CGPoint {
    CGPoint(x: min(max((p.x - area.minX) / area.width, 0), 1), y: min(max((p.y - area.minY) / area.height, 0), 1))
  }
}
