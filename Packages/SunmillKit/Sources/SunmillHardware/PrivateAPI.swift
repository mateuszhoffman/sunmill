import CSunmill
import CoreGraphics
import Foundation
import IOKit

/// Every undocumented symbol Sunmill uses, looked up once at runtime. A missing symbol is a missing feature,
/// reported in Diagnostics, never a crash.
public enum PrivateAPI {
  private static func library(_ path: String) -> UnsafeMutableRawPointer? { dlopen(path, RTLD_LAZY | RTLD_LOCAL) }
  private nonisolated(unsafe) static let skyLight = library("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight")
  private nonisolated(unsafe) static let displayServices = library("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices")
  private nonisolated(unsafe) static let coreDisplay = library("/System/Library/Frameworks/CoreDisplay.framework/CoreDisplay")
  private nonisolated(unsafe) static let ioKit = library("/System/Library/Frameworks/IOKit.framework/IOKit")

  private static func find<T>(_ lib: UnsafeMutableRawPointer?, _ name: String, as: T.Type) -> T? {
    guard let lib, let p = dlsym(lib, name) else { return nil }
    return unsafeBitCast(p, to: T.self)
  }

  typealias AskDisplay = @convention(c) (CGDirectDisplayID) -> Bool
  typealias InfoOf = @convention(c) (CGDirectDisplayID) -> Unmanaged<CFDictionary>?
  typealias GetFloat = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
  typealias SetFloat = @convention(c) (CGDirectDisplayID, Float) -> Int32
  typealias SetEnabled = @convention(c) (CGDisplayConfigRef?, CGDirectDisplayID, Bool) -> CGError
  typealias ListAll = @convention(c) (UInt32, UnsafeMutablePointer<CGDirectDisplayID>?, UnsafeMutablePointer<UInt32>) -> CGError
  typealias CurrentMode = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Int32>) -> CGError
  typealias Rotate = @convention(c) (CGDirectDisplayID, Int32) -> CGError
  typealias LinkCreate = @convention(c) (CFAllocator?, io_service_t) -> Unmanaged<CFTypeRef>?
  typealias LinkMove = @convention(c) (CFTypeRef, UInt32, UInt32, UnsafeMutableRawPointer, UInt32) -> Int32

  typealias LinkSheet = @convention(c) (CFTypeRef, UnsafeMutablePointer<Unmanaged<CFData>?>) -> Int32
  typealias Appearance = @convention(c) (Bool) -> Void

  typealias SensorClient = @convention(c) (CFAllocator?) -> Unmanaged<CFTypeRef>?
  typealias SensorMatch = @convention(c) (CFTypeRef, CFDictionary) -> Int32
  typealias SensorServices = @convention(c) (CFTypeRef) -> Unmanaged<CFArray>?
  typealias SensorEvent = @convention(c) (CFTypeRef, Int64, Int32, Int64) -> Unmanaged<CFTypeRef>?
  typealias SensorValue = @convention(c) (CFTypeRef, Int32) -> Double
  static let sensorClient = find(ioKit, "IOHIDEventSystemClientCreate", as: SensorClient.self)
  static let sensorMatch = find(ioKit, "IOHIDEventSystemClientSetMatching", as: SensorMatch.self)
  static let sensorServices = find(ioKit, "IOHIDEventSystemClientCopyServices", as: SensorServices.self)
  static let sensorEvent = find(ioKit, "IOHIDServiceClientCopyEvent", as: SensorEvent.self)
  static let sensorValue = find(ioKit, "IOHIDEventGetFloatValue", as: SensorValue.self)

  static let displayInfo = find(coreDisplay, "CoreDisplay_DisplayCreateInfoDictionary", as: InfoOf.self)
  static let supportsHDR = find(skyLight, "SLSDisplaySupportsHDRMode", as: AskDisplay.self)
  static let hdrIsOn = find(skyLight, "SLSDisplayIsHDRModeEnabled", as: AskDisplay.self)
  static let setEnabled = find(skyLight, "SLSConfigureDisplayEnabled", as: SetEnabled.self)
  static let listAll = find(skyLight, "SLSGetDisplayList", as: ListAll.self)
  static let currentMode = find(skyLight, "SLSGetCurrentDisplayMode", as: CurrentMode.self)
  static let rotate = find(skyLight, "SLSSetDisplayRotation", as: Rotate.self)
  static let appleCanDim = find(displayServices, "DisplayServicesCanChangeBrightness", as: AskDisplay.self)
  static let appleGet = find(displayServices, "DisplayServicesGetBrightness", as: GetFloat.self)
  static let appleSet = find(displayServices, "DisplayServicesSetBrightness", as: SetFloat.self)
  static let linkCreate = find(ioKit, "IOAVServiceCreateWithService", as: LinkCreate.self)
  static let linkRead = find(ioKit, "IOAVServiceReadI2C", as: LinkMove.self)
  static let linkWrite = find(ioKit, "IOAVServiceWriteI2C", as: LinkMove.self)

  static let linkSheet = find(ioKit, "IOAVServiceCopyEDID", as: LinkSheet.self)
  static let setDark = find(skyLight, "SLSSetAppearanceThemeLegacy", as: Appearance.self)

  /// For Diagnostics: what this macOS offers and what is lost without it.
  public static var report: [(feature: String, available: Bool, without: String)] {
    [("Monitor control over the cable", linkCreate != nil && linkRead != nil && linkWrite != nil, "Brightness falls back to software dimming; volume and input are unavailable."),
     ("Apple display brightness", appleGet != nil && appleSet != nil, "Built-in and Apple displays fall back to software dimming."),
     ("Virtual screens", VirtualScreens.isSupported, "Full-size 4K and virtual screens are unavailable."),
     ("Switching a display off", setEnabled != nil && listAll != nil, "Displays can only be unplugged by hand."),
     ("Rotation", rotate != nil, "Use System Settings to rotate a display."),
     ("HDR state", supportsHDR != nil && hdrIsOn != nil, "HDR is shown as unknown."),
     ("HDR switch and Apple picture presets", SunSystem.canTuneDisplays(), "Use System Settings for these."),
     ("Color modes", SunSystem.canListColorModes(), "The cable format stays as macOS chose it."),
     ("Night Shift", SunSystem.nightShiftSupported(), "Use System Settings."),
     ("Dark Mode switch", setDark != nil, "Use System Settings."),
     ("Room light sensor", sensorClient != nil && sensorServices != nil && sensorEvent != nil && sensorValue != nil, "Learned light goes by the clock alone."),
     ("Connector identity", displayInfo != nil, "Identical twin monitors need to be pointed out by hand.")]
  }
}
