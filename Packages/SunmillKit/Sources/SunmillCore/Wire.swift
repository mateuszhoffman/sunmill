import Foundation

/// The small language spoken between the app, its command line tool and its safety helper.
public struct Request: Codable, Sendable {
  public enum Verb: String, Codable, Sendable { 
    case status, light, scene, saveScene, scenes, size, keep, putBack, rescue, off, on, rotate, main, share
    case set, refresh, mirror, black, hdr, group, dark, night, awake, copy, clean
  }
  public var verb: Verb
  public var target: String?
  public var value: Double?
  /// Which control a set request means, or the display a picture comes from.
  public var key: String?
  public init(_ verb: Verb, target: String? = nil, value: Double? = nil, key: String? = nil) { self.verb = verb; self.target = target; self.value = value; self.key = key }
  /// Requests come from links, assistants and scripts. "nan" and 1e300 are numbers too, and would crash the app when made whole.
  public static func isUsable(_ v: Double) -> Bool { v.isFinite && abs(v) <= 100_000 }
  public var isUsable: Bool { value.map(Self.isUsable) ?? true }
}
public struct Reply: Codable, Sendable {
  public var ok: Bool
  public var text: String
  public init(ok: Bool, text: String) { self.ok = ok; self.text = text }
}

/// What the safety helper is told to put back if the app disappears.
public struct SafetyNet: Codable, Sendable, Equatable {
  public struct Entry: Codable, Sendable, Equatable {
    public var vendor: UInt32, product: UInt32, serial: UInt32
    public var origin: Spot
    public var size: SizeSpec
    public init(vendor: UInt32, product: UInt32, serial: UInt32, origin: Spot, size: SizeSpec) {
      self.vendor = vendor; self.product = product; self.serial = serial; self.origin = origin; self.size = size
    }
  }
  public var displays: [Entry]
  /// Displays Sunmill switched off, to be switched on again.
  public var disconnected: [UInt32]
  /// If the app has not answered by then, it is treated as gone. Nil means only a crash counts.
  public var deadline: Date?
  public init(displays: [Entry], disconnected: [UInt32] = [], deadline: Date? = nil) {
    self.displays = displays; self.disconnected = disconnected; self.deadline = deadline
  }
}

/// Which displays a rescue may switch on. Off is not always broken: a laptop panel is off because its lid is closed.
public enum WakeRule {
  /// The helper knows what Sunmill switched off and touches nothing else. A rescue asked for by hand wakes everything
  /// except a panel under a closed lid, and even that one when no other screen is left.
  public static func displays(off: [UInt32], bySunmill: [UInt32]?, builtin: UInt32?, lidClosed: Bool, othersActive: Bool) -> [UInt32] {
    let wanted = bySunmill ?? off
    return wanted.filter { !($0 == builtin && lidClosed && othersActive) }
  }
}

public enum GuardMessage: Codable, Sendable { case hold(SafetyNet), release }

public enum Paths {
  public static var support: URL { FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appending(path: folder) }
  /// A build under development keeps its own desks, so it never touches those of an installed copy.
  #if DEBUG
  static let folder = "Sunmill Debug"
  #else
  static let folder = "Sunmill"
  #endif
  public static var socket: URL { support.appending(path: "control.sock") }
}
