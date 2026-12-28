import CoreGraphics
import Foundation

public enum Arrangement {
  /// New origins after one display changes size. Neighbours keep their side and their place along the shared edge,
  /// so nothing drifts, overlaps or loses contact.
  public static func resized(_ rects: [UUID: CGRect], _ id: UUID, to size: CGSize, main: UUID) -> [UUID: Spot] {
    guard let old = rects[id] else { return [:] }
    let new = CGRect(origin: old.origin, size: size)
    var out = rects; out[id] = new
    for (other, r) in rects where other != id {
      var r = r
      if r.minY >= old.maxY - 1 { r.origin.y += new.height - old.height; r.origin.x = slide(r.minX, r.width, old.minX, old.width, new.width) }
      else if r.maxY <= old.minY + 1 { r.origin.x = slide(r.minX, r.width, old.minX, old.width, new.width) }
      else if r.minX >= old.maxX - 1 { r.origin.x += new.width - old.width; r.origin.y = slide(r.minY, r.height, old.minY, old.height, new.height) }
      else { r.origin.y = slide(r.minY, r.height, old.minY, old.height, new.height) }
      out[other] = r
    }
    // macOS keeps the main display at zero.
    let zero = out[main]?.origin ?? .zero
    return out.mapValues { Spot(Int(($0.minX - zero.x).rounded()), Int(($0.minY - zero.y).rounded())) }
  }

  /// Keeps the overlap centre at the same fraction of the resized edge.
  private static func slide(_ start: CGFloat, _ length: CGFloat, _ edge: CGFloat, _ old: CGFloat, _ new: CGFloat) -> CGFloat {
    let lo = max(start, edge), hi = min(start + length, edge + old)
    guard hi > lo, old > 0 else { return start }
    let contact = (lo + hi) / 2
    return edge + (contact - edge) / old * new - (contact - start)
  }
}
