import Foundation

/// The ways keyboards say "brighter" and "darker". Apple's send a media key. Others, and programs that remap keys, send an ordinary key.
public enum BrightnessKey {
  /// +1, -1, or nil for a media key that is about something else.
  public static func direction(media code: Int) -> Double? { code == 2 ? 1 : code == 3 ? -1 : nil }
  /// - Parameter usesFunctionKeys: macOS itself takes F14 and F15 for brightness, as it does unless someone switched that off.
  /// - Parameter plain: no ⌘ or ⌃, and not ⇧ or ⌥ alone, so other people's shortcuts are left in peace.
  public static func direction(key code: Int, plain: Bool, usesFunctionKeys: Bool) -> Double? {
    switch code {
    case 144: 1
    case 145: -1
    case 113 where usesFunctionKeys && plain: 1  // F15, or Pause
    case 107 where usesFunctionKeys && plain: -1 // F14, or Scroll Lock
    default: nil
    }
  }
}
