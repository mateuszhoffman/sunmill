#if DEBUG
import CoreGraphics
import Foundation
import SunmillCore
import SunmillHardware

/// A desk made of numbers, for tests and for checking layouts with displays nobody here owns. Not in release builds.
@MainActor public final class FakeHardware: DeskHardware {
  public final class Link: MonitorDials, @unchecked Sendable {
    let lock = NSLock()
    var values: [UInt8: Int]; public var writes: [Int] = []; public var stuck = false, mute = false
    /// Controls that report 0 to 255, and what they do with a number written to them.
    public var wide: [UInt8: @Sendable (Int) -> Int] = [:]
    /// What those controls call their highest value.
    public var top = 255
    init(_ v: [UInt8: Int]) { values = v }
    /// Runs while an answer is on its way back.
    public var duringRead: (@MainActor () -> Void)?
    public func read(_ c: MonitorLink.Control) async -> MonitorLink.Reading? {
      let answer = readNow(c); await duringRead?(); return answer
    }
    private func readNow(_ c: MonitorLink.Control) -> MonitorLink.Reading? { lock.withLock { mute ? nil : values[c.rawValue].map { .init(value: $0, maximum: wide[c.rawValue] == nil ? 100 : top) } } }
    public func write(_ c: MonitorLink.Control, _ v: Int) { lock.withLock { writes.append(v); if !stuck, values[c.rawValue] != nil { values[c.rawValue] = wide[c.rawValue]?(v) ?? v } } }
    public func confirm(_ c: MonitorLink.Control, _ v: Int) async -> Bool { lock.withLock { values[c.rawValue] == v } }
    public func inputs() async -> [MonitorLink.Input] { [.init(code: 0x0F), .init(code: 0x11), .init(code: 0x19)] }
    public func forget() {}
    public func listed(_ c: MonitorLink.Control) async -> [Int] { c == .preset ? [1, 5, 11] : [] }
    public func dataSheet() async -> Data? { Data(repeating: 0, count: 128) }
    public func read(code: UInt8) async -> MonitorLink.Reading? { lock.withLock { values[code].map { .init(value: $0, maximum: 100) } } }
    public func write(code: UInt8, _ v: Int) { lock.withLock { values[code] = v } }
    public func set(_ c: MonitorLink.Control, _ v: Int) { lock.withLock { values[c.rawValue] = v } }
    public func value(_ c: MonitorLink.Control) -> Int? { lock.withLock { values[c.rawValue] } }
  }

  public var displays: [LiveDisplay]
  public var wires: [Int: Link] = [:]
  public var dimming: [CGDirectDisplayID: Double] = [:]
  public var off: [LiveDisplay] = []
  public var refuses = false, liesAboutMirror = false
  public var arrangements: [(moves: [Displays.Move], hold: Displays.Hold)] = []
  public var madeScreens: [UUID: CGDirectDisplayID] = [:]
  public var headrooms: [CGDirectDisplayID: Double] = [:]
  private var handler: (@MainActor (HardwareEvent) -> Void)?
  private var nextID: CGDirectDisplayID = 900
  public init(_ d: [LiveDisplay]) {
    displays = d
    for x in d { if let o = x.output { wires[o] = Link([0x10: 60, 0x62: 40, 0x60: 0x19, 0x12: 75, 0x16: 100, 0x18: 100, 0x1A: 100, 0x87: 50, 0x14: 5, 0xD6: 1]) } }
  }
  public let canMirror = true
  public var hasLid = true
  /// Displays whose light macOS sets, like a built-in screen.
  public var appleLights: [CGDirectDisplayID: Double] = [:], appleWrites = 0
  /// Displays where macOS shows nothing of a color table.
  public var ignoresTables: Set<CGDirectDisplayID> = []
  public func canTint(_ id: CGDirectDisplayID) -> Bool { !ignoresTables.contains(id) }
  public func listen(_ h: @escaping @MainActor (HardwareEvent) -> Void) { handler = h }
  public func send(_ e: HardwareEvent) { handler?(e) }
  public func snapshot() async -> [LiveDisplay] { displays.filter { !waking.contains($0.id) } }
  public var waking: Set<CGDirectDisplayID> = []
  public func unready() async -> [CGDirectDisplayID] { displays.map(\.id).filter(waking.contains) }
  public func links() async -> [Int: any MonitorDials] { wires }
  private func at(_ id: CGDirectDisplayID) -> Int? { displays.firstIndex { $0.id == id || $0.mirrorOf == id } }

  public func arrange(_ moves: [Displays.Move], hold: Displays.Hold) async throws {
    if refuses { throw DisplayError.refused("Refused") }
    arrangements.append((moves, hold))
    for m in moves { guard let i = at(m.id) else { continue }
      if let s = m.size { displays[i].size = s; displays[i].bounds.size = CGSize(width: s.width, height: s.height) }
      if let o = m.origin { displays[i].bounds.origin = CGPoint(x: o.x, y: o.y) } }
  }
  public func mirror(_ panel: CGDirectDisplayID, onto source: CGDirectDisplayID?) async throws {
    if liesAboutMirror, source != nil { throw DisplayError.notHeld("macOS said yes but the display did not switch.") }
    guard let i = displays.firstIndex(where: { $0.id == panel }) else { return }
    // A source that exists as a display is a plain copy; anything else is the hidden screen behind full size.
    if let source, let o = displays.first(where: { $0.id == source }) { displays[i].copies = source; displays[i].bounds = o.bounds; return }
    if source == nil, displays[i].copies != nil { displays[i].copies = nil; return }
    displays[i].mirrorOf = source
    if source != nil, let s = pendingSize { displays[i].size = s; displays[i].bounds.size = CGSize(width: s.width, height: s.height) }
    else if source == nil, let m = displays[i].modes.first { displays[i].size = m; displays[i].bounds.size = CGSize(width: m.width, height: m.height) }
  }
  private var pendingSize: SizeSpec?
  public func makeScreen(_ key: UUID, name: String, size: SizeSpec, mm: CGSize, hidden: Bool) async throws -> CGDirectDisplayID {
    nextID += 1; madeScreens[key] = nextID; if hidden { pendingSize = size }; return nextID
  }
  public func dropScreen(_ key: UUID) { madeScreens[key] = nil }
  public func rotate(_ id: CGDirectDisplayID, _ d: Int) async throws { if let i = at(id) { displays[i].rotation = d } }
  public func setConnected(_ id: CGDirectDisplayID, _ on: Bool) async throws {
    if on { if let i = off.firstIndex(where: { $0.id == id }) { displays.append(off.remove(at: i)) } }
    else if displays.count < 2 { throw DisplayError.refused("This is the only screen left on, so it stays on.") }
    else if let i = at(id) { off.append(displays.remove(at: i)) }
  }
  public var lux: Double?
  public func roomLight() -> Double? { lux }
  public func appleLight(_ id: CGDirectDisplayID) -> Double? { appleLights[id] }
  public func setAppleLight(_ id: CGDirectDisplayID, _ v: Double) { appleWrites += 1; appleLights[id] = v }
  public func dim(_ id: CGDirectDisplayID, _ f: Double, _ p: Tuning) { dimming[id] = f >= 0.999 ? nil : f; pictures[id] = p.isNeutral ? nil : p }
  public var pictures: [CGDirectDisplayID: Tuning] = [:], blacked: Set<CGDirectDisplayID> = [], rounded: [CGDirectDisplayID: Double] = [:], hdr: Set<CGDirectDisplayID> = [], modesOfColor: [ColorMode] = [], formatSticks = true
  public func black(_ id: CGDirectDisplayID, _ on: Bool, clicked: @escaping @MainActor () -> Void) { if on { blacked.insert(id) } else { blacked.remove(id) } }
  public func corners(_ id: CGDirectDisplayID, _ r: Double) { rounded[id] = r > 0 ? r : nil }
  public func setHDR(_ id: CGDirectDisplayID, _ on: Bool) { if on { hdr.insert(id) } else { hdr.remove(id) }; if let i = at(id) { displays[i].hdrOn = on } }
  public func presets(_ id: CGDirectDisplayID) -> (names: [String], active: Int) { ([], -1) }
  public func setPreset(_ id: CGDirectDisplayID, _ i: Int) -> Bool { false }
  public func colorModes(_ id: CGDirectDisplayID) -> [ColorMode] { modesOfColor }
  public func setColorMode(_ id: CGDirectDisplayID, _ i: Int) -> Bool { guard formatSticks else { return false }; modesOfColor = modesOfColor.map { ColorMode(id: $0.id, name: $0.name, isCurrent: $0.id == i) }; return true }
  public func reapplyDimming() {}
  public func clearDimming() { dimming = [:]; pictures = [:]; blacked = []; rounded = [:] }
  public func headroom(_ id: CGDirectDisplayID) -> Double { headrooms[id] ?? 1 }
  public func boost(_ id: CGDirectDisplayID, _ f: Double) {}
  public func setProfile(_ p: String, on id: CGDirectDisplayID) -> Bool { if let i = at(id) { displays[i].colorProfile = p }; return true }

  /// A plausible monitor with a normal ladder of sizes.
  public static func monitor(_ id: CGDirectDisplayID, _ name: String, native: (Int, Int), mm: (Double, Double), at: (Int, Int), looksLike: Int? = nil,
                             hz: Double = 60, output: Int?, port: String? = nil, serial: UInt32 = 0, main: Bool = false, builtin: Bool = false) -> LiveDisplay {
    let (w, h) = native
    var modes = [SizeSpec(width: w, height: h, pixelWidth: w, pixelHeight: h, refresh: hz)]
    for k in [0.875, 0.8333, 0.7833, 0.6667, 0.5, 0.4375] {
      let lw = Int(Double(w) * k) / 8 * 8, lh = Int(Double(lw) * Double(h) / Double(w))
      if lw * 2 <= 6720 { modes.append(.init(width: lw, height: lh, pixelWidth: lw * 2, pixelHeight: lh * 2, refresh: hz)) }
    }
    let size = modes.first { $0.width == looksLike } ?? modes[0]
    return LiveDisplay(id: id, fingerprint: Fingerprint(vendor: 1000, product: UInt32(w + h), serial: serial, port: port ?? output.map { "0.\($0).0" }, isBuiltin: builtin, name: name),
                       output: output, portLabel: output.map { "USB-C port \($0 + 1)" }, isVirtual: false, isMain: main,
                       bounds: CGRect(x: at.0, y: at.1, width: size.width, height: size.height), size: size, rotation: 0, modes: modes,
                       panel: PanelFacts(nativeWidth: w, nativeHeight: h, widthMM: mm.0, heightMM: mm.1, maxRefresh: hz, directLimit: 6720),
                       mirrorOf: nil, hdrSupported: false, hdrOn: false, colorProfile: nil, systemUUID: nil)
  }
}

@MainActor public final class FakeSafety: SafetyNetHolder {
  public var held: SafetyNet?; public var holds = 0, works = true
  public init() {}
  public func hold(_ n: SafetyNet) -> Bool { guard works else { return false }; held = n; holds += 1; return true }
  public func release() { held = nil }
}
#endif
