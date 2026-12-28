import Foundation

public struct Spot: Codable, Hashable, Sendable {
  public var x: Int, y: Int
  public init(_ x: Int, _ y: Int) { self.x = x; self.y = y }
}

/// A size a display can run at. `viaVirtual` sizes are drawn on an invisible screen the panel mirrors.
public struct SizeSpec: Codable, Hashable, Sendable {
  public var width: Int, height: Int
  public var pixelWidth: Int, pixelHeight: Int
  public var refresh: Double
  public var viaVirtual: Bool

  public init(width: Int, height: Int, pixelWidth: Int, pixelHeight: Int, refresh: Double, viaVirtual: Bool = false) {
    self.width = width; self.height = height; self.pixelWidth = pixelWidth; self.pixelHeight = pixelHeight
    self.refresh = refresh; self.viaVirtual = viaVirtual
  }

  /// Same picture, tolerating 59.94 against 60.
  public func matches(_ o: SizeSpec) -> Bool {
    width == o.width && height == o.height && pixelWidth == o.pixelWidth && viaVirtual == o.viaVirtual && abs(refresh - o.refresh) < 0.6
  }
  public var isSharp: Bool { pixelWidth >= width * 2 }
}

/// Everything Sunmill puts back for one display. Nil means "never known", and is left alone.
public struct DisplayState: Codable, Hashable, Sendable {
  public var origin: Spot
  public var size: SizeSpec
  public var rotation: Int
  public var light: Double?
  public var volume: Double?
  public var muted: Bool?
  public var colorProfile: String?
  /// Only scenes carry this. It is the display's own business otherwise.
  public var picture: Tuning?

  public init(origin: Spot, size: SizeSpec, rotation: Int = 0, light: Double? = nil, volume: Double? = nil,
              muted: Bool? = nil, colorProfile: String? = nil, picture: Tuning? = nil) {
    self.origin = origin; self.size = size; self.rotation = rotation; self.light = light; self.volume = volume
    self.muted = muted; self.colorProfile = colorProfile; self.picture = picture
  }
}

public struct DeskState: Codable, Hashable, Sendable {
  public var displays: [UUID: DisplayState]
  /// The whole-desk light position; each display follows it through its own curve.
  public var level: Double

  public init(displays: [UUID: DisplayState] = [:], level: Double = 0.5) { self.displays = displays; self.level = level }
}

public struct DeskScene: Codable, Identifiable, Hashable, Sendable {
  public var id: UUID
  public var name: String
  public var state: DeskState
  public init(id: UUID = UUID(), name: String, state: DeskState) { self.id = id; self.name = name; self.state = state }
}

/// One set of displays that belong together: home, office, the laptop alone.
public struct Desk: Codable, Identifiable, Hashable, Sendable {
  public var id: UUID
  public var name: String
  public var members: Set<UUID>
  public var state: DeskState
  public var curves: [UUID: LightCurve]
  public var scenes: [DeskScene]
  public var lastSeen: Date
  /// The desk the last time every screen ran a size of its own. The way back when full size ends unexpectedly.
  public var direct: DeskState?
  /// Where the screens sat for each combination of sizes, so going there and back again never moves anything.
  public var layouts: [String: [UUID: Spot]]?
  public var habit: LightHabit?

  public mutating func remember(_ s: DeskState) {
    state = s
    if !s.displays.isEmpty, !s.displays.values.contains(where: \.size.viaVirtual) { direct = s }
    layouts = (layouts ?? [:]).merging([Self.key(s.displays.mapValues(\.size)): s.displays.mapValues(\.origin)]) { $1 }
  }
  public func layout(for sizes: [UUID: SizeSpec]) -> [UUID: Spot]? { layouts?[Self.key(sizes)] }
  private static func key(_ s: [UUID: SizeSpec]) -> String { s.map { "\($0.key.uuidString.prefix(8)):\($0.value.width)x\($0.value.height)" }.sorted().joined(separator: " ") }

  public init(id: UUID = UUID(), name: String, members: Set<UUID>, state: DeskState = .init(),
              curves: [UUID: LightCurve] = [:], scenes: [DeskScene] = [], lastSeen: Date = Date()) {
    self.id = id; self.name = name; self.members = members; self.state = state; self.curves = curves
    self.scenes = scenes; self.lastSeen = lastSeen
  }
}

public struct VirtualScreen: Codable, Identifiable, Hashable, Sendable {
  public var id: UUID
  public var name: String
  public var width: Int, height: Int
  public var sharp: Bool
  public var refresh: Double
  public var isOn: Bool
  public init(id: UUID = UUID(), name: String, width: Int, height: Int, sharp: Bool = true, refresh: Double = 60, isOn: Bool = true) {
    self.id = id; self.name = name; self.width = width; self.height = height; self.sharp = sharp; self.refresh = refresh; self.isOn = isOn
  }
}

public struct Library: Codable, Hashable, Sendable {
  public static let currentVersion = 1
  public var version = Library.currentVersion
  public var known: [KnownDisplay] = []
  public var desks: [Desk] = []
  public var virtualScreens: [VirtualScreen] = []
  public var extras: [UUID: DisplayExtras]?
  public var groups: [DisplayGroup]?
  public init() {}

  public func desk(for members: Set<UUID>) -> Desk? { desks.first { $0.members == members } }

  /// Swaps two identical displays everywhere, after someone said which is which.
  public mutating func swapIdentities(_ a: UUID, _ b: UUID) {
    guard let i = known.firstIndex(where: { $0.id == a }), let j = known.firstIndex(where: { $0.id == b }) else { return }
    let port = known[i].fingerprint.port
    known[i].fingerprint.port = known[j].fingerprint.port
    known[j].fingerprint.port = port
  }
}
