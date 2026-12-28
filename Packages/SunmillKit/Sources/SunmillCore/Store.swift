import Foundation

/// Saves the library as one JSON file. Writes are atomic, and the last good copy is kept beside it.
public struct Store: Sendable {
  public enum Loaded: Equatable, Sendable {
    case fresh, ok, recoveredFromBackup
    /// Neither copy could be read. The unreadable file is kept so nothing is lost.
    case unreadable(keptAt: URL)
    /// Written by a newer Sunmill. Not touched.
    case tooNew
  }
  public let url: URL
  var backup: URL { url.appendingPathExtension("backup") }
  public init(url: URL) { self.url = url }

  public static func standard() -> Store {
    Store(url: Paths.support.appending(path: "desks.json"))
  }

  public func load() -> (Library, Loaded) {
    let fm = FileManager.default
    guard fm.fileExists(atPath: url.path) || fm.fileExists(atPath: backup.path) else { return (Library(), .fresh) }
    switch read(url) {
    case .success(let lib): return (lib, .ok)
    case .failure(let e) where e == .tooNew: return (Library(), .tooNew)
    case .failure: break
    }
    if case .success(let lib) = read(backup) { return (lib, .recoveredFromBackup) }
    let kept = url.deletingPathExtension().appendingPathExtension("unreadable-\(Int(Date().timeIntervalSince1970)).json")
    try? fm.copyItem(at: url, to: kept)
    return (Library(), .unreadable(keptAt: kept))
  }

  public func save(_ library: Library) throws {
    let fm = FileManager.default
    try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]; encoder.dateEncodingStrategy = .iso8601
    let data = try encoder.encode(library)
    if case .success = read(url) {
      let next = backup.appendingPathExtension("tmp")
      try? fm.removeItem(at: next); try fm.copyItem(at: url, to: next)
      _ = try fm.replaceItemAt(backup, withItemAt: next)
    }
    try data.write(to: url, options: .atomic)
  }

  enum ReadError: Error { case missing, damaged, tooNew }
  private func read(_ from: URL) -> Result<Library, ReadError> {
    guard let data = try? Data(contentsOf: from) else { return .failure(.missing) }
    let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
    struct Head: Decodable { var version: Int }
    guard let head = try? decoder.decode(Head.self, from: data) else { return .failure(.damaged) }
    guard head.version <= Library.currentVersion else { return .failure(.tooNew) }
    guard let lib = try? decoder.decode(Library.self, from: data) else { return .failure(.damaged) }
    return .success(lib)
  }
}
