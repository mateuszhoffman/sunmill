import Foundation

/// Where Macs and displays differ, as plain rules that can be tested without owning any of them.

/// A Mac sends each picture down a numbered video pipe. The picture and the monitor's control channel are listed under different names.
public enum VideoPipe {
  /// The first pipe. It drives the built-in screen on a laptop, and an ordinary monitor on a Mac mini or Mac Studio.
  public static let first = 100
  /// "…/dispext2@0/…" and "…/dcpext2@2E00000/…" → 2. "…/disp0@…" and "…/dcp@…" → the first pipe. M1 Macs write "dcpext@" for their only external pipe.
  public static func number(in place: String) -> Int? {
    if let r = place.range(of: #"(disp|dcp)ext\d+"#, options: .regularExpression) { return Int(place[r].drop { !$0.isNumber }) }
    if place.range(of: #"(disp|dcp)ext@"#, options: .regularExpression) != nil { return 0 }
    return place.range(of: #"(^|/)(disp0|dcp)@"#, options: .regularExpression) != nil ? first : nil
  }
}

/// A display with no place in the registry is either still waking or will never have one (USB adapters, some docks). Only time tells them apart.
public struct WakeWatch: Sendable {
  public static let patience: TimeInterval = 6
  private var since: [UInt32: Date] = [:]
  public init() {}
  /// True once a display has been without a place long enough to be used as it is.
  public mutating func hasWaited(_ id: UInt32, now: Date) -> Bool {
    let s = since[id] ?? now; since[id] = s
    return now.timeIntervalSince(s) >= Self.patience
  }
  public mutating func placed(_ id: UInt32) { since[id] = nil }
  public mutating func keep(_ ids: some Sequence<UInt32>) { let k = Set(ids); since = since.filter { k.contains($0.key) } }
}

/// Who a monitor says it is, from the first block of its data sheet (EDID).
public struct SheetIdentity: Hashable, Sendable {
  public var vendor: UInt32, product: UInt32, serial: UInt32
  public init(vendor: UInt32, product: UInt32, serial: UInt32) { self.vendor = vendor; self.product = product; self.serial = serial }
  public init?(_ sheet: Data) {
    let b = [UInt8](sheet.prefix(16))
    guard b.count == 16, b.prefix(8).elementsEqual([0, 255, 255, 255, 255, 255, 255, 0]) else { return nil }
    vendor = UInt32(b[8]) << 8 | UInt32(b[9]); product = UInt32(b[11]) << 8 | UInt32(b[10])
    serial = UInt32(b[15]) << 24 | UInt32(b[14]) << 16 | UInt32(b[13]) << 8 | UInt32(b[12])
  }
}

/// Finds the control channel of each monitor. The pipe number settles it on most Macs. Where it does not, the monitors are asked who they are.
public enum ChannelMatch {
  /// - Returns: display key → channel index.
  public static func pair(displays: [(key: Int, identity: SheetIdentity)], channels: [Int?], sheet: (Int) -> SheetIdentity?) -> [Int: Int] {
    var out: [Int: Int] = [:]
    for (i, pipe) in channels.enumerated() { if let pipe, displays.contains(where: { $0.key == pipe }), out[pipe] == nil { out[pipe] = i } }
    func open() -> [(key: Int, identity: SheetIdentity)] { displays.filter { out[$0.key] == nil }.sorted { $0.key < $1.key } }
    var spare = channels.indices.filter { !out.values.contains($0) }
    guard !open().isEmpty, !spare.isEmpty else { return out }
    let known = Dictionary(uniqueKeysWithValues: spare.compactMap { i in sheet(i).map { (i, $0) } })
    for exact in [true, false] {
      for d in open() {
        guard let i = spare.first(where: { i in known[i].map { exact ? $0 == d.identity : $0.vendor == d.identity.vendor && $0.product == d.identity.product } ?? false }) else { continue }
        out[d.key] = i; spare.removeAll { $0 == i }
      }
    }
    // One monitor and one channel that would not say who it is belong together.
    if open().count == 1, spare.count == 1, known[spare[0]] == nil { out[open()[0].key] = spare[0] }
    return out
  }
}

public enum MacFacts {
  /// On these chips macOS accepts a new color table, reports it back, and shows nothing of it. Apple has confirmed the fault for built-in screens
  /// (developer.apple.com/forums/thread/819331). Other displays are affected on some of them, so those are dimmed with a sheet too.
  public static func ignoresColorTable(chip: String, builtin: Bool) -> Bool {
    let small = ["M5 Pro", "A18 Pro"].contains { chip.hasSuffix($0) }
    return small || (builtin && chip.hasSuffix("M5 Max"))
  }
  /// How far above normal white a display can go. Ordinary laptop screens claim twice the light and only wash out, so built-in screens must claim more.
  public static func headroom(potential: Double, builtin: Bool, hdrOn: Bool) -> Double { (builtin ? potential >= 4 : hdrOn) ? max(potential, 1) : 1 }
}

public extension SizeSpec {
  /// The mode that comes closest to a wanted one. 59.94 and 60 Hz are different modes, and both are asked for by name.
  static func closest(to want: SizeSpec, in all: [SizeSpec]) -> Int? {
    all.indices.filter { all[$0].matches(want) }.min { abs(all[$0].refresh - want.refresh) < abs(all[$1].refresh - want.refresh) }
  }
}
