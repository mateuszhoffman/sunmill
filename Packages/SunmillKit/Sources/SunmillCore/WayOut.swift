import Foundation

/// How Cleaning Mode ends: ⌘ five times in a row, with nothing else in between. A cloth on the keyboard presses neighbours as well.
public struct WayOut: Sendable {
  public static let presses = 5
  /// Longer than this between two presses, and the count starts again.
  static let pause: TimeInterval = 2
  public private(set) var count = 0
  private var isDown: Bool, last: TimeInterval = 0
  /// - Parameter isDown: ⌘ may still be held from the shortcut that started the mode.
  public init(isDown: Bool = false) { self.isDown = isDown }

  /// A modifier key moved. True when that was the last press needed.
  public mutating func modifiers(command: Bool, others: Bool, at now: TimeInterval) -> Bool {
    defer { isDown = command }
    if others { count = 0; return false }
    guard command, !isDown else { return false }
    count = now - last > Self.pause ? 1 : count + 1; last = now
    return count >= Self.presses
  }
  public mutating func otherKey() { count = 0 }

  /// Seconds without a touch before the displays really sleep. Cleaning gets a minute. A bump in the night gets less.
  public static func rest(hasSlept: Bool) -> TimeInterval { hasSlept ? 15 : 60 }
}
