import CSunmill
import CoreGraphics
import Foundation
import SunmillCore

/// Virtual screens this process owns. They vanish with the process, which is what makes them safe.
@MainActor public final class VirtualScreens {
  public nonisolated static var isSupported: Bool { SunVirtualScreen.isSupported() }
  public nonisolated static let vendor: UInt32 = SunVirtualVendor
  /// Marks the hidden screens behind full-size sizes, so they never show up as a display of their own.
  nonisolated static let hiddenSerial: UInt32 = 0x4849_4445
  public nonisolated static func isHiddenHelper(_ id: CGDirectDisplayID) -> Bool {
    CGDisplayVendorNumber(id) == vendor && CGDisplaySerialNumber(id) == hiddenSerial
  }

  private var made: [UUID: SunVirtualScreen] = [:]
  public init() {}
  public func displayID(_ key: UUID) -> CGDirectDisplayID? { made[key]?.displayID }
  public var isEmpty: Bool { made.isEmpty }

  /// Registers with macOS in about half a second. Must be created on the main thread.
  public func make(_ key: UUID, name: String, size: SizeSpec, mm: CGSize, hidden: Bool) async throws -> CGDirectDisplayID {
    drop(key)
    let b = key.uuid, product = UInt32(b.0) << 8 | UInt32(b.1) | 1
    let serial = hidden ? Self.hiddenSerial : UInt32(b.2) << 24 | UInt32(b.3) << 16 | UInt32(b.4) << 8 | UInt32(b.5) | 1
    guard let s = SunVirtualScreen(named: name, width: UInt32(size.width), height: UInt32(size.height), sharp: size.isSharp,
                                  refresh: size.refresh, millimeters: mm, product: product, serial: serial) else {
      throw DisplayError.refused("macOS did not create the virtual screen.")
    }
    made[key] = s
    for _ in 0..<60 {
      if Displays.rawModes(s.displayID).contains(where: { $0.width == size.width && $0.pixelWidth == size.pixelWidth }) { return s.displayID }
      try await Task.sleep(for: .milliseconds(50))
    }
    drop(key)
    throw DisplayError.notHeld("The virtual screen never became ready.")
  }

  public func drop(_ key: UUID) { made[key] = nil }
  public func dropAll() { made.removeAll() }
}
