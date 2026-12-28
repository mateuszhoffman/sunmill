import Foundation

/// Finds things in recognised text that nobody means to show an audience.
public enum PrivateText {
  public enum Kind: String, Sendable { case card, key, password, account }
  public struct Find: Equatable, Sendable { public var kind: Kind; public var range: Range<String.Index> }

  private static let keys = [
    #"\b(?:sk|pk|rk)[-_](?:[A-Za-z0-9]+[-_])*[A-Za-z0-9_\-]{16,}"#, #"\bAKIA[0-9A-Z]{12,20}\b"#, #"\bgh[pousr]_[A-Za-z0-9]{20,}"#, #"\bgithub_pat_[A-Za-z0-9_]{20,}"#,
    #"\bxox[abeoprs]-[A-Za-z0-9\-]{10,}"#, #"\bAIza[0-9A-Za-z_\-]{30,}"#, #"\bhf_[A-Za-z0-9]{20,}"#, #"\beyJ[A-Za-z0-9_\-]{10,}\.[A-Za-z0-9_\-]{10,}"#,
    #"-----BEGIN [A-Z ]*PRIVATE KEY-----"#].map { try! NSRegularExpression(pattern: $0) }
  /// The word stays visible and only what follows it is covered.
  private static let password = try! NSRegularExpression(pattern: #"(?:password|passcode|passphrase|passwort|has[łl]o|mot de passe|contraseña|secret|api[ _-]?key|token|pin)\s*[:=]\s*(\S{4,}(?: ?\S+){0,2})"#, options: .caseInsensitive)
  private static let digits = try! NSRegularExpression(pattern: #"(?<![\dA-Za-z])\d(?:[ \-]?\d){12,18}(?!\d)"#)
  private static let iban = try! NSRegularExpression(pattern: #"\b[A-Z]{2}\d{2}(?: ?[A-Z0-9]{4}){2,7}(?: ?[A-Z0-9]{1,3})?\b"#)

  public static func find(in t: String) -> [Find] {
    let all = NSRange(t.startIndex..., in: t); var out: [Find] = []
    func add(_ k: Kind, _ r: NSRange) { if let r = Range(r, in: t), !out.contains(where: { $0.range.overlaps(r) }) { out.append(Find(kind: k, range: r)) } }
    for e in keys { for m in e.matches(in: t, range: all) { add(.key, m.range) } }
    for m in password.matches(in: t, range: all) { add(.password, m.range(at: 1)) }
    for m in digits.matches(in: t, range: all) { if let r = Range(m.range, in: t), isCard(t[r].compactMap(\.wholeNumberValue)) { add(.card, m.range) } }
    for m in iban.matches(in: t, range: all) { if let r = Range(m.range, in: t), isIBAN(t[r].filter { $0 != " " }) { add(.account, m.range) } }
    return out
  }

  /// The check digit every payment card carries, so order numbers and phone numbers are left alone.
  static func isCard(_ d: [Int]) -> Bool {
    guard (13...19).contains(d.count), (2...6).contains(d[0]), Set(d).count > 1 else { return false }
    return d.reversed().enumerated().reduce(0) { $0 + ($1.offset % 2 == 0 ? $1.element : ($1.element * 2) / 10 + ($1.element * 2) % 10) } % 10 == 0
  }
  static func isIBAN(_ s: String) -> Bool {
    guard (15...34).contains(s.count) else { return false }
    return (s.dropFirst(4) + s.prefix(4)).reduce(0) { r, c in guard let v = Int(String(c), radix: 36) else { return r }; return (r * (v > 9 ? 100 : 10) + v) % 97 } == 1
  }
}
