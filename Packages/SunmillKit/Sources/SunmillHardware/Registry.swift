import CoreGraphics
import Foundation
import SunmillCore
import IOKit

/// Facts read from the IO registry: which connector a display uses and how wide a picture its pipe accepts.
enum Registry {
  struct Route { var output: Int; var connector: String?; var label: String?; var directLimit: Int? }

  static func properties(ofClass name: String) -> [[String: Any]] {
    each(name) { e in
      var p: Unmanaged<CFMutableDictionary>?
      guard IORegistryEntryCreateCFProperties(e, &p, kCFAllocatorDefault, 0) == KERN_SUCCESS else { return nil }
      return p?.takeRetainedValue() as? [String: Any]
    }
  }

  static func each<T>(_ className: String, _ body: (io_registry_entry_t) -> T?) -> [T] {
    var it: io_iterator_t = 0
    guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching(className), &it) == KERN_SUCCESS else { return [] }
    defer { IOObjectRelease(it) }
    var out: [T] = []
    while case let e = IOIteratorNext(it), e != 0 { if let v = body(e) { out.append(v) }; IOObjectRelease(e) }
    return out
  }

  static func path(_ e: io_registry_entry_t) -> String {
    var b = [CChar](repeating: 0, count: 2048)
    guard IORegistryEntryGetPath(e, kIOServicePlane, &b) == KERN_SUCCESS else { return "" }
    return String(decoding: b.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
  }

  static func output(in location: String) -> Int? { VideoPipe.number(in: location) }

  /// Output number → physical connector, from the display crossbar's own connection table.
  static func connectors() -> [Int: String] {
    var map: [Int: String] = [:]
    for p in properties(ofClass: "AppleDisplayConnectionManager") {
      for c in p["ConnectionMapping"] as? [[String: Any]] ?? [] {
        guard let role = c["role"] as? String, let n = role == "DCP" ? VideoPipe.first : role.hasPrefix("DCPEXT") ? Int(role.dropFirst(6)) : nil, let a = c["Address"] as? String else { continue }
        map[n] = a
      }
    }
    return map
  }

  /// A name a person would use for the connector, when exactly one live connection fits the display.
  static func label(product: UInt32, serial: UInt32) -> String? {
    let live = properties(ofClass: "IOPortTransportStateDisplayPort").filter {
      ($0["Active"] as? Bool) == true && ($0["ProductID"] as? UInt32) == product && ($0["SerialNumber"] as? UInt32) == serial
    }
    guard live.count == 1, let kind = live[0]["ParentPortTypeDescription"] as? String else { return nil }
    let number = live[0]["ParentPortNumber"] as? Int
    return kind == "HDMI" ? "HDMI" : number.map { "\(kind) port \($0)" } ?? kind
  }

  /// Widest picture the first pipe of an output accepts. This is the M4/M5 4K limit, read instead of assumed.
  static func directLimits() -> [Int: Int] {
    var map: [Int: Int] = [:]
    _ = each("IOMobileFramebufferShim") { e -> Int? in
      guard let n = output(in: path(e)) else { return nil }
      let sizes = IORegistryEntrySearchCFProperty(e, kIOServicePlane, "IOMFBMaxSrcPixels" as CFString, kCFAllocatorDefault,
                                                  IOOptionBits(kIORegistryIterateRecursively | kIORegistryIterateParents)) as? [String: Any]
      if let first = (sizes?["MaxSrcRectWidthForPipe"] as? [Int])?.first, first > 0 { map[n] = first }
      return nil
    }
    return map
  }
}
