import Foundation

/// What a connected display says about itself, plus where it is plugged in.
public struct Fingerprint: Codable, Hashable, Sendable {
  public var vendor: UInt32
  public var product: UInt32
  public var serial: UInt32
  public var textSerial: String?
  public var year: Int?
  public var week: Int?
  /// The physical route, for example "USB-C 1" or "USB-C 1 · dock 0". Nil when macOS does not say.
  public var port: String?
  public var isBuiltin: Bool
  public var name: String

  public init(vendor: UInt32, product: UInt32, serial: UInt32 = 0, textSerial: String? = nil, year: Int? = nil,
              week: Int? = nil, port: String? = nil, isBuiltin: Bool = false, name: String = "Display") {
    self.vendor = vendor; self.product = product; self.serial = serial; self.textSerial = textSerial
    self.year = year; self.week = week; self.port = port; self.isBuiltin = isBuiltin; self.name = name
  }

  public var modelKey: String { "\(vendor)-\(product)-\(year ?? 0)-\(week ?? 0)" }

  /// A serial worth trusting, or nil. Many monitors ship a placeholder such as 0 or 0x01010101 on every unit.
  public var serialKey: String? {
    if let text = textSerial?.trimmingCharacters(in: .whitespacesAndNewlines), text.count >= 4, Set(text).count > 1 {
      return "t:" + text
    }
    let bytes = (0..<4).map { UInt8(truncatingIfNeeded: serial >> (8 * $0)) }
    if serial < 0x100 || Set(bytes).count == 1 { return nil }
    return "n:\(serial)"
  }

  var group: String { modelKey + "/" + (serialKey ?? "none") }
}

/// A display Sunmill has met before.
public struct KnownDisplay: Codable, Identifiable, Hashable, Sendable {
  public var id: UUID
  public var fingerprint: Fingerprint
  public var nickname: String?

  public init(id: UUID = UUID(), fingerprint: Fingerprint, nickname: String? = nil) {
    self.id = id; self.fingerprint = fingerprint; self.nickname = nickname
  }
  public var title: String { nickname ?? fingerprint.name }
}

/// How sure Sunmill is about a match. Anything below `certain` is never acted on silently.
public enum Certainty: String, Codable, Sendable {
  /// A real serial number, or the only display of its kind.
  case certain
  /// Twins without a usable serial, told apart by the port they are plugged into.
  case byPort
  /// Twins whose ports changed too. Only a person can tell them apart.
  case needsHelp
  case new
}

public struct Match: Hashable, Sendable {
  public var known: KnownDisplay
  public var certainty: Certainty
}

public enum IdentityResolver {
  /// Pairs connected displays with known ones. The result lines up with `connected`; no known display is used twice.
  public static func resolve(connected: [Fingerprint], known: [KnownDisplay]) -> [Match] {
    var result = [Match?](repeating: nil, count: connected.count)
    for (_, indices) in Dictionary(grouping: connected.indices, by: { connected[$0].group }).sorted(by: { $0.key < $1.key }) {
      var open = indices
      var candidates = known.filter { $0.fingerprint.group == connected[indices[0]].group }
      let alone = indices.count == 1 && candidates.count == 1

      func take(_ i: Int, _ c: KnownDisplay, _ certainty: Certainty) {
        var updated = c; updated.fingerprint = connected[i]
        result[i] = Match(known: updated, certainty: certainty)
        open.removeAll { $0 == i }; candidates.removeAll { $0.id == c.id }
      }

      if alone { take(indices[0], candidates[0], .certain) }
      // Twins (or a returning twin): the port decides, but only when exactly one candidate claims it.
      for i in open {
        guard let port = connected[i].port else { continue }
        let claims = candidates.filter { $0.fingerprint.port == port }
        let rivals = open.filter { connected[$0].port == port }
        if claims.count == 1, rivals.count == 1 { take(i, claims[0], .byPort) }
      }
      // One left on each side: the twin that moved can only be this one.
      if open.count == 1, candidates.count == 1, indices.count > 1 { take(open[0], candidates[0], .byPort) }
      for i in open {
        if let guess = candidates.first { take(i, guess, .needsHelp) }
        else { result[i] = Match(known: KnownDisplay(fingerprint: connected[i]), certainty: .new) }
      }
    }
    return result.map { $0! }
  }
}
