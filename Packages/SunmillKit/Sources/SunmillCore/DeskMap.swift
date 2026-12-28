import CoreGraphics
import Foundation

/// Lays displays out at their physical size, in the arrangement macOS uses.
///
/// macOS arranges displays in points, so a small dense panel looks bigger than it is. The map keeps which edge
/// touches which, and where along it, but draws every panel in millimetres.
public struct DeskMap: Sendable {
  public struct Item: Sendable, Hashable {
    public var id: UUID
    public var points: CGRect
    public var mm: CGSize
    public init(id: UUID, points: CGRect, mm: CGSize) {
      self.id = id; self.points = points
      // Projectors and adapters give no size. Drawn as an ordinary monitor would be, they still have a place on the map.
      self.mm = mm.width > 0 && mm.height > 0 ? mm : CGSize(width: max(points.width, 1) / 100 * 25.4, height: max(points.height, 1) / 100 * 25.4)
    }
  }
  public private(set) var frames: [UUID: CGRect] = [:]
  public private(set) var bounds: CGRect = .zero

  public init(_ items: [Item], gap: CGFloat = 14) {
    guard let root = items.max(by: { $0.mm.width * $0.mm.height < $1.mm.width * $1.mm.height }) else { return }
    frames[root.id] = CGRect(origin: .zero, size: root.mm)
    var placed = [root], rest = items.filter { $0.id != root.id }
    while !rest.isEmpty {
      // Always attach the display that sits closest to something already placed.
      var pick: (item: Item, to: Item, distance: CGFloat)?
      for r in rest { for p in placed {
        let d = Self.distance(r.points, p.points)
        if pick == nil || d < pick!.distance { pick = (r, p, d) }
      } }
      let (item, anchor, _) = pick!
      frames[item.id] = clear(place(item, beside: anchor, gap: gap), from: anchor, item, gap: gap)
      placed.append(item); rest.removeAll { $0.id == item.id }
    }
    bounds = frames.values.reduce(CGRect.null) { $0.union($1) }
  }

  private func place(_ i: Item, beside a: Item, gap: CGFloat) -> CGRect {
    let base = frames[a.id]!, scale = base.width / a.points.width
    // Centre offset along the shared edge, measured in the anchor's own scale.
    let dx = (i.points.midX - a.points.midX) * scale, dy = (i.points.midY - a.points.midY) * scale
    let below = i.points.minY - a.points.maxY, above = a.points.minY - i.points.maxY
    let right = i.points.minX - a.points.maxX, left = a.points.minX - i.points.maxX
    var c = CGPoint(x: base.midX + dx, y: base.midY + dy)
    switch max(below, above, right, left) {
    case below: c.y = base.maxY + gap + i.mm.height / 2; c.x = keep(c.x, i.mm.width, base.minX, base.maxX)
    case above: c.y = base.minY - gap - i.mm.height / 2; c.x = keep(c.x, i.mm.width, base.minX, base.maxX)
    case right: c.x = base.maxX + gap + i.mm.width / 2; c.y = keep(c.y, i.mm.height, base.minY, base.maxY)
    default: c.x = base.minX - gap - i.mm.width / 2; c.y = keep(c.y, i.mm.height, base.minY, base.maxY)
    }
    return CGRect(x: c.x - i.mm.width / 2, y: c.y - i.mm.height / 2, width: i.mm.width, height: i.mm.height)
  }

  /// Keeps at least a quarter of the shared edge touching.
  private func keep(_ c: CGFloat, _ size: CGFloat, _ lo: CGFloat, _ hi: CGFloat) -> CGFloat {
    let overlap = min(size, hi - lo) / 4
    return min(max(c, lo - size / 2 + overlap), hi + size / 2 - overlap)
  }

  /// Slides a panel away from its anchor until it overlaps nothing.
  private func clear(_ r: CGRect, from a: Item, _ i: Item, gap: CGFloat) -> CGRect {
    var r = r
    let base = frames[a.id]!, horizontal = r.minX >= base.maxX || r.maxX <= base.minX
    for _ in 0..<12 {
      guard let hit = frames.values.first(where: { $0.insetBy(dx: -gap / 2, dy: -gap / 2).intersects(r) }) else { break }
      if horizontal { r.origin.x = r.midX >= base.midX ? hit.maxX + gap : hit.minX - gap - r.width }
      else { r.origin.y = r.midY >= base.midY ? hit.maxY + gap : hit.minY - gap - r.height }
    }
    return r
  }

  private static func distance(_ a: CGRect, _ b: CGRect) -> CGFloat {
    let dx = max(0, max(a.minX - b.maxX, b.minX - a.maxX)), dy = max(0, max(a.minY - b.maxY, b.minY - a.maxY))
    return hypot(dx, dy) + hypot(a.midX - b.midX, a.midY - b.midY) / 1e4
  }

  /// The frames scaled and centred into a view.
  public func fitted(in size: CGSize) -> [UUID: CGRect] {
    guard bounds.width > 0, bounds.height > 0 else { return [:] }
    let s = min(size.width / bounds.width, size.height / bounds.height)
    let ox = (size.width - bounds.width * s) / 2, oy = (size.height - bounds.height * s) / 2
    return frames.mapValues { CGRect(x: ox + ($0.minX - bounds.minX) * s, y: oy + ($0.minY - bounds.minY) * s, width: $0.width * s, height: $0.height * s) }
  }
}
