import Foundation
import IOKit.hid

/// The light sensor beside the built-in camera. Nil when there is none or the lid covers it.
@MainActor public enum RoomLight {
  private static let client: CFTypeRef? = {
    guard let make = PrivateAPI.sensorClient, let match = PrivateAPI.sensorMatch, let c = make(nil)?.takeRetainedValue() else { return nil }
    _ = match(c, ["PrimaryUsagePage": 0xff00, "PrimaryUsage": 4] as CFDictionary); return c
  }()
  public static func lux() -> Double? {
    guard !Displays.lidIsClosed, let client, let list = PrivateAPI.sensorServices?(client)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
    for s in list { if let e = PrivateAPI.sensorEvent?(s, 12, 0, 0)?.takeRetainedValue(), let v = PrivateAPI.sensorValue?(e, 12 << 16), v >= 0 { return v } }
    return nil
  }
}
