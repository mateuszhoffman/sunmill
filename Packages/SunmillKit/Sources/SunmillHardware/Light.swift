import CoreGraphics
import Foundation
import SunmillCore

/// Brightness of Apple displays and built-in panels.
public enum AppleLight {
  public static func canSet(_ id: CGDirectDisplayID) -> Bool {
    PrivateAPI.appleSet != nil && PrivateAPI.appleGet != nil && (PrivateAPI.appleCanDim?(id) ?? false) && get(id) != nil
  }
  public static func get(_ id: CGDirectDisplayID) -> Double? {
    var v: Float = -1
    guard PrivateAPI.appleGet?(id, &v) == 0, v >= 0 else { return nil }
    return Double(v)
  }
  @discardableResult public static func set(_ id: CGDirectDisplayID, _ v: Double) -> Bool { PrivateAPI.appleSet?(id, Float(v)) == 0 }
}

/// Darkens and tints the picture itself. macOS drops the table when this process ends, so a crash can never leave a dark or strange screen.
@MainActor public final class SoftwareDimmer {
  private struct Table { var r: [CGGammaValue], g: [CGGammaValue], b: [CGGammaValue]
    func isClose(_ o: Table) -> Bool { [64, 128, 255].allSatisfy { abs(r[$0] - o.r[$0]) < 0.01 && abs(g[$0] - o.g[$0]) < 0.01 && abs(b[$0] - o.b[$0]) < 0.01 } } }
  private struct Job { var original: Table, written: Table, factor: Double, picture: Tuning }
  private var jobs: [CGDirectDisplayID: Job] = [:]
  public init() {}

  /// False when the display has no color table, so something else has to do the dimming.
  @discardableResult public func set(_ id: CGDirectDisplayID, _ f: Double, _ p: Tuning = Tuning()) -> Bool {
    if f >= 0.999, p.isNeutral {
      if let j = jobs.removeValue(forKey: id) { write(j.original, to: id) }
      return true
    }
    if let j = jobs[id], j.factor == f, j.picture == p { return true }
    guard let o = jobs[id]?.original ?? read(id) else { return false }
    return apply(id, o, f, p)
  }
  /// macOS reloads its own tables after a wake or a mode change. Call this once things settle.
  public func reapply() {
    let live = Set(Displays.onlineIDs())
    for (id, j) in jobs {
      guard live.contains(id) else { jobs[id] = nil; continue }
      if let now = read(id), !now.isClose(j.written) { apply(id, now, j.factor, j.picture) }
    }
  }
  public func clear() { for id in jobs.keys { set(id, 1) } }

  @discardableResult private func apply(_ id: CGDirectDisplayID, _ o: Table, _ f: Double, _ p: Tuning) -> Bool {
    let k = p.gains, t = Table(r: p.table(o.r, gain: k.red, dimming: f), g: p.table(o.g, gain: k.green, dimming: f), b: p.table(o.b, gain: k.blue, dimming: f))
    guard write(t, to: id) else { return false }
    jobs[id] = Job(original: o, written: t, factor: f, picture: p); return true
  }
  private func read(_ id: CGDirectDisplayID) -> Table? {
    let n = 256; var t = Table(r: .init(repeating: 0, count: n), g: .init(repeating: 0, count: n), b: .init(repeating: 0, count: n)); var got: UInt32 = 0
    guard CGGetDisplayTransferByTable(id, UInt32(n), &t.r, &t.g, &t.b, &got) == .success, got == n else { return nil }
    return t
  }
  @discardableResult private func write(_ t: Table, to id: CGDirectDisplayID) -> Bool { CGSetDisplayTransferByTable(id, UInt32(t.r.count), t.r, t.g, t.b) == .success }
}

public enum ThisMac {
  /// "Apple M5 Max"
  public static let chip: String = {
    var n = 0; guard sysctlbyname("machdep.cpu.brand_string", nil, &n, nil, 0) == 0, n > 1 else { return "" }
    var b = [CChar](repeating: 0, count: n); guard sysctlbyname("machdep.cpu.brand_string", &b, &n, nil, 0) == 0 else { return "" }
    return String(decoding: b.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
  }()
}
