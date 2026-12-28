import CSunmill
import CoreGraphics
import Foundation

/// One way of sending the picture down the cable.
public struct ColorMode: Hashable, Identifiable, Sendable {
  public var id: Int, name: String, isCurrent: Bool
  public init(id: Int, name: String, isCurrent: Bool) { self.id = id; self.name = name; self.isCurrent = isCurrent }
}

/// Switches that belong to the whole Mac or that only macOS can flip on a display.
@MainActor public enum SystemSwitch {
  public static var nightShift: Bool? { SunSystem.nightShiftSupported() ? SunSystem.nightShiftOn() : nil }
  public static func setNightShift(_ on: Bool) { SunSystem.setNightShift(on) }
  public static var nightWarmth: Double { get { Double(SunSystem.nightShiftStrength()) } set { SunSystem.setNightShiftStrength(Float(newValue)) } }
  public static var trueTone: Bool? { SunSystem.trueToneAvailable() ? SunSystem.trueToneOn() : nil }
  public static func setTrueTone(_ on: Bool) { SunSystem.setTrueTone(on) }
  public static var canSetDark: Bool { PrivateAPI.setDark != nil }
  public static func setDark(_ on: Bool) { PrivateAPI.setDark?(on) }

  public static func colorModes(_ id: CGDirectDisplayID) -> [ColorMode] {
    SunSystem.colorModes(id).enumerated().map { i, d in ColorMode(id: d["index"] as? Int ?? i, name: pretty(d["color"] as? String ?? "", d["hdr"] as? String ?? "", d["bits"] as? Int ?? 0), isCurrent: d["current"] as? Bool ?? false) }
  }
  /// "YCbCr444LimitedRange", "SDR", 8 becomes "YCbCr 4:4:4, limited range, 8-bit".
  public nonisolated static func pretty(_ color: String, _ hdr: String, _ bits: Int) -> String {
    var c = color, range = ""
    if c.hasSuffix("FullRange") { c.removeLast(9); range = "full range" } else if c.hasSuffix("LimitedRange") { c.removeLast(12); range = "limited range" }
    if let i = c.firstIndex(of: "_") { c = "YCbCr" + c[c.index(after: i)...] }
    if c.hasPrefix("YCbCr"), c.count == 8 { let d = Array(c.suffix(3)); c = "YCbCr \(d[0]):\(d[1]):\(d[2])" }
    if c == "auto" || c.isEmpty { c = "Automatic" }
    return ([c, range, bits > 0 ? "\(bits)-bit" : "", hdr == "SDR" ? "" : hdr].filter { !$0.isEmpty }).joined(separator: ", ")
  }
}
