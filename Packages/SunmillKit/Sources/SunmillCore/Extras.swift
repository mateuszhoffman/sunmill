import CoreGraphics
import Foundation

/// What someone chose for one display beyond its place on the desk. Every part may be missing in an older file.
public struct DisplayExtras: Codable, Hashable, Sendable {
  public struct Arrival: Codable, Hashable, Sendable {
    /// A scene to recall, or a shortcut from the Shortcuts app to run, when this display is connected.
    public var scene: UUID?, shortcut: String?
    public init(scene: UUID? = nil, shortcut: String? = nil) { self.scene = scene; self.shortcut = shortcut }
  }
  public var picture = Tuning()
  /// Radius of the rounded screen corners, in points.
  public var corners = 0.0
  public var inputNames: [Int: String] = [:]
  public var hiddenInputs: Set<Int> = []
  public var favoriteProfiles: [String] = []
  /// Sizes someone typed in, by width.
  public var sizes: [Int] = []
  /// Moves along with the whole desk.
  public var followsDesk = true
  /// The Mac stays awake while this display is connected.
  public var staysAwake = false
  public var arrival = Arrival()
  public init() {}

  private enum CodingKeys: String, CodingKey { case picture, corners, inputNames, hiddenInputs, favoriteProfiles, sizes, followsDesk, staysAwake, arrival }
  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self); self.init()
    picture = try c.decodeIfPresent(Tuning.self, forKey: .picture) ?? picture
    corners = try c.decodeIfPresent(Double.self, forKey: .corners) ?? corners
    inputNames = try c.decodeIfPresent([Int: String].self, forKey: .inputNames) ?? [:]
    hiddenInputs = try c.decodeIfPresent(Set<Int>.self, forKey: .hiddenInputs) ?? []
    favoriteProfiles = try c.decodeIfPresent([String].self, forKey: .favoriteProfiles) ?? []
    sizes = try c.decodeIfPresent([Int].self, forKey: .sizes) ?? []
    followsDesk = try c.decodeIfPresent(Bool.self, forKey: .followsDesk) ?? true
    staysAwake = try c.decodeIfPresent(Bool.self, forKey: .staysAwake) ?? false
    arrival = try c.decodeIfPresent(Arrival.self, forKey: .arrival) ?? Arrival()
  }
}

/// Displays that share a slider of their own.
public struct DisplayGroup: Codable, Identifiable, Hashable, Sendable {
  public var id: UUID, name: String, members: Set<UUID>
  public init(id: UUID = UUID(), name: String, members: Set<UUID> = []) { self.id = id; self.name = name; self.members = members }
}

public enum Side: String, CaseIterable, Sendable { case left = "Left of", right = "Right of", above = "Above", below = "Below" }

public extension Arrangement {
  /// Origins after one display is put beside another, centred on the shared edge, with the main display at zero.
  static func beside(_ rects: [UUID: CGRect], _ id: UUID, _ side: Side, of other: UUID, main: UUID) -> [UUID: Spot] {
    guard var r = rects[id], let o = rects[other], id != other else { return settled(rects, main: main) }
    switch side {
    case .left: r.origin = CGPoint(x: o.minX - r.width, y: o.midY - r.height / 2)
    case .right: r.origin = CGPoint(x: o.maxX, y: o.midY - r.height / 2)
    case .above: r.origin = CGPoint(x: o.midX - r.width / 2, y: o.minY - r.height)
    case .below: r.origin = CGPoint(x: o.midX - r.width / 2, y: o.maxY)
    }
    var all = rects; all[id] = r
    return settled(all, main: main)
  }
  /// Where a dragged display ends up: against the nearest edge of a neighbour, never on top of one.
  static func dropped(_ rects: [UUID: CGRect], _ id: UUID, at p: CGPoint, main: UUID) -> [UUID: Spot] {
    guard var r = rects[id] else { return settled(rects, main: main) }
    r.origin = p
    let others = rects.filter { $0.key != id }.map(\.value)
    func overlaps(_ a: CGRect) -> Bool { others.contains { let i = $0.intersection(a); return !i.isNull && i.width > 1 && i.height > 1 } }
    let spots = others.flatMap { o -> [CGRect] in
      let y = min(max(r.minY, o.minY - r.height + 80), o.maxY - 80), x = min(max(r.minX, o.minX - r.width + 80), o.maxX - 80)
      return [CGPoint(x: o.minX - r.width, y: y), CGPoint(x: o.maxX, y: y), CGPoint(x: x, y: o.minY - r.height), CGPoint(x: x, y: o.maxY)].map { CGRect(origin: $0, size: r.size) }
    }.filter { !overlaps($0) }
    guard let best = spots.min(by: { hypot($0.minX - p.x, $0.minY - p.y) < hypot($1.minX - p.x, $1.minY - p.y) }) else { return settled(rects, main: main) }
    var all = rects; all[id] = best
    return settled(all, main: main)
  }
  private static func settled(_ r: [UUID: CGRect], main: UUID) -> [UUID: Spot] {
    let zero = r[main]?.origin ?? .zero
    return r.mapValues { Spot(Int(($0.minX - zero.x).rounded()), Int(($0.minY - zero.y).rounded())) }
  }
}

public extension SizeLadder {
  /// The size on another panel whose text comes out closest to this height.
  static func matching(_ textMM: Double, in choices: [SizeChoice]) -> SizeChoice? { choices.min { abs(log($0.textMM / textMM)) < abs(log($1.textMM / textMM)) } }
}
