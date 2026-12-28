import Foundation
import IOKit
import SunmillCore

/// Talks to one monitor's own controller through the video cable (DDC/CI).
///
/// Monitors are slow and easily overwhelmed, so writes are latest-wins: while one is on the wire, newer values
/// replace each other, and only the last is sent. All traffic runs on one private queue.
public final class MonitorLink: @unchecked Sendable {
  public enum Control: UInt8, Sendable, CaseIterable { case brightness = 0x10, contrast = 0x12, preset = 0x14, red = 0x16, green = 0x18, blue = 0x1A, input = 0x60, volume = 0x62, sharpness = 0x87, mute = 0x8D, power = 0xD6 }
  public struct Reading: Sendable, Hashable {
    public var value: Int, maximum: Int
    public init(value: Int, maximum: Int) { self.value = value; self.maximum = maximum }
  }
  public struct Input: Sendable, Hashable, Identifiable {
    public var code: Int
    public var id: Int { code }
    public init(code: Int) { self.code = code }
    /// Standard names. Codes outside the standard are shown as numbers instead of guessed.
    public var name: String {
      switch code {
      case 0x01: "VGA 1"; case 0x02: "VGA 2"; case 0x03: "DVI 1"; case 0x04: "DVI 2"
      case 0x0F: "DisplayPort 1"; case 0x10: "DisplayPort 2"; case 0x11: "HDMI 1"; case 0x12: "HDMI 2"
      case 0x19, 0x1B: "USB-C"
      default: "Input \(code)"
      }
    }
  }

  /// The standard's color presets.
  public static func presetName(_ v: Int) -> String {
    switch v {
    case 1: "sRGB"; case 2: "Panel's own"; case 3: "4000 K"; case 4: "5000 K"; case 5: "6500 K"; case 6: "7500 K"; case 7: "8200 K"; case 8: "9300 K"; case 9: "10000 K"; case 10: "11500 K"
    case 11: "Custom 1"; case 12: "Custom 2"; case 13: "Custom 3"
    default: "Preset \(v)"
    }
  }

  /// Shortest pause between two writes. Both test monitors take 15 ms; 40 leaves room for slower ones.
  static let pace: TimeInterval = 0.04
  private let service: CFTypeRef
  /// Where the monitor's controller answers. The HDMI converter inside M1 and M2 Macs passes it on at another address, as documented by m1ddc.
  private let address: UInt32
  private let queue: DispatchQueue
  private var pending: [UInt8: Int] = [:], sent: [UInt8: Int] = [:]
  private var pumping = false
  public private(set) var writes = 0

  init(service: CFTypeRef, name: String, behindConverter: Bool = false) {
    self.service = service; address = behindConverter ? 0xB7 : 0x37
    queue = DispatchQueue(label: "io.github.mateuszhoffman.sunmill.link.\(name)", qos: .userInitiated)
  }

  /// One link per external display that has a control channel, keyed by the display's output number.
  public static func discover(for displays: [LiveDisplay]) -> [Int: MonitorLink] {
    guard let create = PrivateAPI.linkCreate, PrivateAPI.linkRead != nil, PrivateAPI.linkWrite != nil else { return [:] }
    let found = Registry.each("DCPAVServiceProxy") { e -> (pipe: Int?, service: CFTypeRef, converter: Bool)? in
      let where_ = IORegistryEntryCreateCFProperty(e, "Location" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? String
      guard where_ == "External", let s = create(kCFAllocatorDefault, e)?.takeRetainedValue() else { return nil }
      let maker = IORegistryEntrySearchCFProperty(e, kIOServicePlane, "EPICProviderClass" as CFString, kCFAllocatorDefault, IOOptionBits(kIORegistryIterateRecursively | kIORegistryIterateParents)) as? String
      return (Registry.output(in: Registry.path(e)), s, maker == "AppleDCPMCDP29XX")
    }
    let wanted = displays.compactMap { d in d.output.map { (key: $0, identity: SheetIdentity(vendor: d.fingerprint.vendor, product: d.fingerprint.product, serial: d.fingerprint.serial)) } }
    let pairs = ChannelMatch.pair(displays: wanted, channels: found.map(\.pipe)) { i in
      var d: Unmanaged<CFData>?
      guard PrivateAPI.linkSheet?(found[i].service, &d) == 0, let sheet = d?.takeRetainedValue() else { return nil }
      return SheetIdentity(sheet as Data)
    }
    return pairs.reduce(into: [:]) { $0[$1.key] = MonitorLink(service: found[$1.value].service, name: "\($1.key)", behindConverter: found[$1.value].converter) }
  }

  /// Raises a backlight that was left at the bottom. Part of the way back, so it waits for the answer.
  func brighten() -> Bool { queue.sync { guard let r = readNow(Control.brightness.rawValue), r.maximum > 0, r.value * 20 < r.maximum else { return false }; return send(Control.brightness.rawValue, r.maximum > 100 ? 50 : r.maximum / 2) } }

  public func read(_ c: Control) async -> Reading? {
    await withCheckedContinuation { k in queue.async { k.resume(returning: self.readNow(c.rawValue)) } }
  }

  /// Any control by its number, for monitors with something the standard names do not cover.
  public func read(code: UInt8) async -> Reading? { await withCheckedContinuation { k in queue.async { k.resume(returning: self.readNow(code)) } } }
  public func write(code: UInt8, _ value: Int) { queue.async { self.sent[code] = nil; _ = self.send(code, value) } }
  /// The data sheet the monitor sends about itself (EDID).
  public func dataSheet() async -> Data? {
    await withCheckedContinuation { k in queue.async {
      var d: Unmanaged<CFData>?
      k.resume(returning: PrivateAPI.linkSheet?(self.service, &d) == 0 ? d?.takeRetainedValue() as Data? : nil)
    } }
  }

  /// Queues a value. Returns at once.
  public func write(_ c: Control, _ value: Int) {
    queue.async {
      self.pending[c.rawValue] = value
      guard !self.pumping else { return }
      self.pumping = true; self.pump()
    }
  }

  /// Waits for queued writes, then checks the monitor really took the value.
  public func confirm(_ c: Control, _ value: Int) async -> Bool {
    await withCheckedContinuation { k in
      queue.asyncAfter(deadline: .now() + 0.12) {
        if self.pending[c.rawValue] != nil { return k.resume(returning: true) } // superseded, a newer check will follow
        // Some monitors move in steps of a few percent. Landing on the nearest step is taking the value.
        k.resume(returning: self.readNow(c.rawValue).map { abs($0.value - value) <= max(1, $0.maximum / 40) } ?? false)
      }
    }
  }

  private func pump() {
    guard let (code, value) = pending.first else { pumping = false; return }
    pending[code] = nil
    if sent[code] != value, send(code, value) { sent[code] = value }
    queue.asyncAfter(deadline: .now() + Self.pace) { self.pump() }
  }

  /// Forget what was sent, so the next write always goes out. Used after sleep, when monitors reset themselves.
  public func forget() { queue.async { self.sent.removeAll() } }

  private func send(_ code: UInt8, _ value: Int) -> Bool {
    guard let write = PrivateAPI.linkWrite else { return false }
    var p: [UInt8] = [0x84, 0x03, code, UInt8(value >> 8 & 0xFF), UInt8(value & 0xFF)]
    p.append(p.reduce(0x6E ^ 0x51, ^))
    for _ in 0..<3 {
      writes += 1
      if write(service, address, 0x51, &p, UInt32(p.count)) == 0 { return true }
      usleep(30_000)
    }
    return false
  }

  enum Answer: Equatable { case none, refused, reading(Reading) }
  /// Takes a monitor's answer apart. Anything that does not add up is ignored and asked again.
  static func answer(_ r: [UInt8], to code: UInt8) -> Answer {
    guard r.count >= 11, r[2] == 0x02, r[4] == code else { return .none }
    // Some monitors put a wrong length in the second byte, but add up the sum as if it were right.
    let rest = r[2..<10].reduce(r[0] ^ 0x50, ^)
    guard rest ^ r[1] == r[10] || rest ^ 0x88 == r[10] else { return .none }
    return r[3] == 0 ? .reading(Reading(value: Int(r[8]) << 8 | Int(r[9]), maximum: Int(r[6]) << 8 | Int(r[7]))) : .refused
  }

  private func readNow(_ code: UInt8) -> Reading? {
    guard let write = PrivateAPI.linkWrite, let read = PrivateAPI.linkRead else { return nil }
    for _ in 0..<4 {
      var p: [UInt8] = [0x82, 0x01, code]; p.append(p.reduce(0x6E ^ 0x51, ^))
      if write(service, address, 0x51, &p, UInt32(p.count)) == 0 {
        usleep(42_000)
        var r = [UInt8](repeating: 0, count: 11)
        if read(service, address, 0x51, &r, 11) == 0 {
          switch Self.answer(r, to: code) {
          case .none: break
          case .refused: return nil
          // Where a monitor reports more steps than it takes, the number read is not the number that was written.
          case .reading(let a): sent[code] = a.maximum > 100 ? nil : a.value; return a
          }
        }
      }
      usleep(45_000)
    }
    return nil
  }

  /// The inputs the monitor lists for itself. Empty when it does not say.
  public func inputs() async -> [Input] { await listed(.input).map(Input.init) }
  /// The values the monitor says one of its controls accepts.
  public func listed(_ c: Control) async -> [Int] {
    await withCheckedContinuation { k in queue.async {
      if self.said == nil { let s = self.capabilities(); if !s.isEmpty { self.said = s } }
      k.resume(returning: Self.parse(self.said ?? "", c.rawValue))
    } }
  }
  private var said: String?

  static func parseInputs(_ caps: String) -> [Input] { parse(caps, 0x60).map(Input.init) }
  static func parse(_ caps: String, _ code: UInt8) -> [Int] {
    guard let r = caps.range(of: "(?<![0-9A-Fa-f])" + String(format: "%02X", code) + #"\s*\(([0-9A-Fa-f ]+)\)"#, options: [.regularExpression, .caseInsensitive]) else { return [] }
    let inside = caps[r].drop { $0 != "(" }.dropFirst().prefix { $0 != ")" }
    return inside.split(separator: " ").compactMap { Int($0, radix: 16) }
  }

  private func capabilities() -> String {
    guard let write = PrivateAPI.linkWrite, let read = PrivateAPI.linkRead else { return "" }
    var out: [UInt8] = []
    for _ in 0..<64 {
      var got = false
      for _ in 0..<4 {
        var p: [UInt8] = [0x83, 0xF3, UInt8(out.count >> 8), UInt8(out.count & 255)]; p.append(p.reduce(0x6E ^ 0x51, ^))
        _ = write(service, address, 0x51, &p, UInt32(p.count)); usleep(60_000)
        var r = [UInt8](repeating: 0, count: 38)
        guard read(service, address, 0x51, &r, 38) == 0, r[2] == 0xE3 else { usleep(50_000); continue }
        let n = Int(r[1] & 0x7F) - 3
        if n <= 0 { return String(decoding: out, as: UTF8.self) }
        guard n <= 32, Int(r[3]) << 8 | Int(r[4]) == out.count else { continue }
        out += r[5..<(5 + n)]; got = true; break
      }
      if !got { break }
    }
    return String(decoding: out, as: UTF8.self)
  }
}

public extension MonitorLink.Control {
  /// In the middle of a sentence.
  var name: String { switch self { case .brightness: "brightness"; case .contrast: "contrast"; case .sharpness: "sharpness"; case .red: "red level"; case .green: "green level"; case .blue: "blue level"; case .preset: "color preset"; case .input: "input"; case .volume: "volume"; case .mute: "mute"; case .power: "power setting" } }
}
