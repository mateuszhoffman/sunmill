import CoreGraphics
@preconcurrency import ColorSync
import Foundation
import SunmillCore

/// One connected display, as macOS describes it right now. Reading it never talks to the monitor itself.
extension LiveDisplay {
  var isComplete: Bool { !modes.isEmpty && (isVirtual || isRemote || fingerprint.isBuiltin || output != nil) }
}

public struct LiveDisplay: Sendable, Identifiable, Hashable {
  public var id: CGDirectDisplayID
  public var fingerprint: Fingerprint
  public var output: Int?
  public var portLabel: String?
  public var isVirtual: Bool
  public var isMain: Bool
  public var bounds: CGRect
  public var size: SizeSpec
  public var rotation: Int
  public var modes: [SizeSpec]
  public var panel: PanelFacts
  /// The hidden screen this panel is showing, while full-size 4K is on.
  public var mirrorOf: CGDirectDisplayID?
  /// Nil when macOS does not say.
  public var hdrSupported: Bool?
  public var hdrOn: Bool?
  public var colorProfile: String?
  public var systemUUID: String?
  /// Another display whose picture this one repeats.
  public var copies: CGDirectDisplayID?
  /// macOS draws the picture and sends it on by itself: AirPlay, Sidecar, USB adapters, another app's virtual screen.
  public var isRemote = false

  public init(id: CGDirectDisplayID, fingerprint: Fingerprint, output: Int?, portLabel: String?, isVirtual: Bool, isMain: Bool, bounds: CGRect,
              size: SizeSpec, rotation: Int, modes: [SizeSpec], panel: PanelFacts, mirrorOf: CGDirectDisplayID?, hdrSupported: Bool?,
              hdrOn: Bool?, colorProfile: String?, systemUUID: String?, copies: CGDirectDisplayID? = nil, isRemote: Bool = false) {
    self.id = id; self.fingerprint = fingerprint; self.output = output; self.portLabel = portLabel; self.isVirtual = isVirtual
    self.isMain = isMain; self.bounds = bounds; self.size = size; self.rotation = rotation; self.modes = modes; self.panel = panel
    self.mirrorOf = mirrorOf; self.hdrSupported = hdrSupported; self.hdrOn = hdrOn; self.colorProfile = colorProfile; self.systemUUID = systemUUID; self.copies = copies; self.isRemote = isRemote
  }
}

public enum DisplayError: Error, LocalizedError, Equatable {
  case refused(String), notHeld(String), unsupported(String)
  public var errorDescription: String? {
    switch self { case .refused(let s), .notHeld(let s), .unsupported(let s): s }
  }
}

public enum Displays {
  public static func onlineIDs() -> [CGDirectDisplayID] {
    var ids = [CGDirectDisplayID](repeating: 0, count: 32); var n: UInt32 = 0
    guard CGGetOnlineDisplayList(32, &ids, &n) == .success else { return [] }
    return Array(ids.prefix(Int(n)))
  }

  public static func isOurs(_ id: CGDirectDisplayID) -> Bool { CGDisplayVendorNumber(id) == VirtualScreens.vendor }

  /// Real displays plus user-made virtual screens. The hidden screens behind full-size sizes are left out.
  public static func snapshot() -> [LiveDisplay] {
    let connectors = Registry.connectors(), limits = Registry.directLimits()
    watchLock.withLock { watch.keep(onlineIDs()) }
    return onlineIDs().filter { !VirtualScreens.isHiddenHelper($0) }.compactMap { read($0, connectors, limits) }.filter(\.isComplete)
  }
  /// Displays that are listed but still waking: no mode or no connector yet. No event says when they are ready.
  public static func unready() -> [CGDirectDisplayID] {
    let ready = Set(snapshot().map(\.id))
    return onlineIDs().filter { !VirtualScreens.isHiddenHelper($0) && !ready.contains($0) }
  }

  private static let watchLock = NSLock()
  private nonisolated(unsafe) static var watch = WakeWatch()
  /// The pipe a display hangs on, or a number of its own when macOS names a place Sunmill does not know, or none after a fair wait.
  private static func output(_ id: CGDirectDisplayID, _ place: String?) -> Int? {
    if let n = place.flatMap(Registry.output) { watchLock.withLock { watch.placed(id) }; return n }
    return place?.isEmpty == false || watchLock.withLock({ watch.hasWaited(id, now: Date()) }) ? 1000 + Int(id) : nil
  }

  static func read(_ id: CGDirectDisplayID, _ connectors: [Int: String], _ limits: [Int: Int]) -> LiveDisplay? {
    let info = PrivateAPI.displayInfo?(id)?.takeRetainedValue() as? [String: Any] ?? [:]
    let vendor = CGDisplayVendorNumber(id), product = CGDisplayModelNumber(id), serial = CGDisplaySerialNumber(id)
    let builtin = CGDisplayIsBuiltin(id) != 0, remote = !isOurs(id) && info["kCGDisplayIsVirtualDevice"] as? Bool == true
    let output = builtin || remote || isOurs(id) ? nil : output(id, info["IODisplayLocation"] as? String)
    let names = info["DisplayProductName"] as? [String: String]
    let name = names?["en_US"] ?? names?.values.first ?? (builtin ? "Built-in Display" : "Display")
    let attributes = productAttributes(vendor: vendor, product: product, output: output)

    // While mirroring, a panel reports the hidden screen's mode; its own list is unchanged underneath.
    let source = CGDisplayMirrorsDisplay(id), helper = source != 0 && VirtualScreens.isHiddenHelper(source) ? source : nil
    guard let mode = currentSpec(helper ?? id) else { return nil }
    var size = mode; size.viaVirtual = helper != nil
    let raw = rawModes(id)
    let modes = raw.filter { $0.isUsableForDesktopGUI() }.map(spec)
    let native = raw.filter { $0.ioFlags & 0x0200_0000 != 0 }.max { $0.pixelWidth < $1.pixelWidth }
    var nw = native?.pixelWidth ?? modes.filter { !$0.isSharp }.map(\.pixelWidth).max() ?? mode.pixelWidth
    var nh = native?.pixelHeight ?? modes.filter { !$0.isSharp }.max { $0.pixelWidth < $1.pixelWidth }?.pixelHeight ?? mode.pixelHeight
    if let w = info["kCGDisplayPixelWidth"] as? Int, let h = info["kCGDisplayPixelHeight"] as? Int, w > 0, h > 0 { nw = w; nh = h }
    let rotation = Int(CGDisplayRotation(id).rounded())
    if rotation % 180 != 0 { swap(&nw, &nh) }
    // Without a size from the display itself macOS makes one up from the mode in use, so an honest "unknown" is better.
    var mm = builtin || remote || isOurs(id) || info["DisplayHorizontalImageSize"] == nil ? CGDisplayScreenSize(id) : .zero
    if let w = info["DisplayHorizontalImageSize"] as? Double, let h = info["DisplayVerticalImageSize"] as? Double, w > 0 { mm = CGSize(width: w, height: h) }
    if rotation % 180 != 0 { mm = CGSize(width: mm.height, height: mm.width) }

    return LiveDisplay(
      id: id,
      fingerprint: Fingerprint(vendor: vendor, product: product, serial: serial, textSerial: attributes?["AlphanumericSerialNumber"] as? String,
                               year: info["DisplayYearManufacture"] as? Int, week: info["DisplayWeekManufacture"] as? Int,
                               port: builtin ? "built-in" : output.flatMap { connectors[$0] ?? (connectors.isEmpty && $0 < 1000 ? "pipe \($0)" : nil) }, isBuiltin: builtin, name: pretty(name)),
      output: output, portLabel: builtin ? nil : Registry.label(product: product, serial: serial),
      isVirtual: isOurs(id),
      isMain: CGMainDisplayID() == (helper ?? id), bounds: CGDisplayBounds(helper ?? id), size: size, rotation: rotation, modes: modes,
      panel: PanelFacts(nativeWidth: nw, nativeHeight: nh, widthMM: mm.width, heightMM: mm.height,
                        maxRefresh: fastest(modes, width: nw) ?? size.refresh, directLimit: output.flatMap { limits[$0] }),
      mirrorOf: helper, hdrSupported: PrivateAPI.supportsHDR?(id), hdrOn: PrivateAPI.hdrIsOn?(id),
      colorProfile: ColorProfiles.current(id), systemUUID: uuid(id), copies: source != 0 && helper == nil ? source : nil, isRemote: remote)
  }
  /// Some panels run a small picture much faster than their own. Only the panel's own size counts.
  private static func fastest(_ modes: [SizeSpec], width: Int) -> Double? {
    let full = modes.filter { $0.pixelWidth >= width }
    return (full.isEmpty ? modes : full).map(\.refresh).max()
  }

  /// "DELL U3225QE" → "Dell U3225QE": model codes keep their capitals, words do not shout.
  static func pretty(_ s: String) -> String {
    s.split(separator: " ").map { w in
      w.count > 3 && w.allSatisfy { $0.isLetter && $0.isUppercase } ? w.prefix(1) + w.dropFirst().lowercased() : String(w)
    }.joined(separator: " ")
  }

  private static func productAttributes(vendor: UInt32, product: UInt32, output: Int?) -> [String: Any]? {
    let all = Registry.each("IOMobileFramebufferShim") { e -> [String: Any]? in
      if let output, Registry.output(in: Registry.path(e)) != output { return nil }
      let a = IORegistryEntryCreateCFProperty(e, "DisplayAttributes" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? [String: Any]
      guard let p = a?["ProductAttributes"] as? [String: Any], p["ProductID"] as? UInt32 == product, p["LegacyManufacturerID"] as? UInt32 == vendor else { return nil }
      return p
    }
    return all.count == 1 ? all[0] : nil
  }

  /// The size a display is running. After a wake, CGDisplayCopyDisplayMode can return nothing for the rest of a process's
  /// life (macOS 27.3, when the running mode is missing from the display's own list) although the display is fine.
  /// The mode's number still reads correctly, so if it is the one seen before, what was known about it still holds.
  static func currentSpec(_ id: CGDirectDisplayID) -> SizeSpec? {
    var n: Int32 = -1
    let numbered = PrivateAPI.currentMode?(id, &n) == .success
    if let m = CGDisplayCopyDisplayMode(id) {
      let s = spec(m); seenLock.withLock { seen[id] = (m.ioDisplayModeID, s) }; return s
    }
    guard numbered else { return nil }
    let width = Int(CGDisplayBounds(id).width)
    if let m = rawModes(id).first(where: { $0.ioDisplayModeID == n && $0.width == width }) { return spec(m) }
    return seenLock.withLock { seen[id].flatMap { $0.0 == n && $0.1.width == width ? $0.1 : nil } }
  }
  private static let seenLock = NSLock()
  private nonisolated(unsafe) static var seen: [CGDirectDisplayID: (Int32, SizeSpec)] = [:]
  static func rawModes(_ id: CGDirectDisplayID) -> [CGDisplayMode] {
    CGDisplayCopyAllDisplayModes(id, [kCGDisplayShowDuplicateLowResolutionModes: true] as CFDictionary) as? [CGDisplayMode] ?? []
  }
  static func spec(_ m: CGDisplayMode) -> SizeSpec {
    SizeSpec(width: m.width, height: m.height, pixelWidth: m.pixelWidth, pixelHeight: m.pixelHeight, refresh: m.refreshRate)
  }
  public static func uuid(_ id: CGDirectDisplayID) -> String? {
    CGDisplayCreateUUIDFromDisplayID(id).map { CFUUIDCreateString(nil, $0.takeRetainedValue()) as String }
  }

  // MARK: Changing the arrangement

  /// Who holds a change if Sunmill dies.
  public enum Hold: Sendable {
    /// Until logout. macOS also offers "until this app ends", but answers "success" to it and changes nothing,
    /// so the safety helper undoes these if Sunmill dies.
    case session
    /// Stays, exactly as if set in System Settings.
    case permanent
    var option: CGConfigureOption { switch self { case .session: .forSession; case .permanent: .permanently } }
  }

  public struct Move: Sendable {
    public var id: CGDirectDisplayID, size: SizeSpec?, origin: Spot?
    public init(_ id: CGDirectDisplayID, size: SizeSpec? = nil, origin: Spot? = nil) { self.id = id; self.size = size; self.origin = origin }
  }

  /// Blocks until WindowServer answers, so call it off the main thread.
  public static func configure(_ hold: Hold, _ body: (CGDisplayConfigRef) -> CGError) throws {
    var c: CGDisplayConfigRef?
    guard CGBeginDisplayConfiguration(&c) == .success, let c else { throw DisplayError.refused("macOS is busy changing displays.") }
    let e = body(c)
    guard e == .success else { CGCancelDisplayConfiguration(c); throw DisplayError.refused("macOS did not accept the change (\(e.rawValue)).") }
    let done = CGCompleteDisplayConfiguration(c, hold.option)
    guard done == .success else { throw DisplayError.refused("macOS did not apply the change (\(done.rawValue)).") }
  }

  public static func arrange(_ moves: [Move], hold: Hold) throws {
    try configure(hold) { c in
      for m in moves {
        if let s = m.size {
          let all = rawModes(m.id).filter { $0.isUsableForDesktopGUI() }, best = SizeSpec.closest(to: s, in: all.map(spec))
          let runs = currentSpec(m.id).map { now in now.matches(s) && best.map { abs(now.refresh - all[$0].refreshRate) < 0.02 } ?? true } ?? false
          if !runs {
            guard let best else { return .illegalArgument }
            let e = CGConfigureDisplayWithDisplayMode(c, m.id, all[best], nil); if e != .success { return e }
          }
        }
        if let o = m.origin { let e = CGConfigureDisplayOrigin(c, m.id, Int32(o.x), Int32(o.y)); if e != .success { return e } }
      }
      return .success
    }
    // macOS answers before the display has switched, and sometimes never switches. Only what can be read back counts.
    let wanted = moves.compactMap { m in m.size.map { (m.id, $0) } }
    for _ in 0..<60 where !wanted.allSatisfy({ spec(for: $0.0, is: $0.1) }) { usleep(50_000) }
  }
  private static func spec(for id: CGDirectDisplayID, is s: SizeSpec) -> Bool { currentSpec(id).map { $0.matches(s) } ?? false }

  public static func setRotation(_ id: CGDirectDisplayID, _ degrees: Int) throws {
    guard let rotate = PrivateAPI.rotate else { throw DisplayError.unsupported("This macOS does not let Sunmill rotate displays.") }
    guard rotate(id, Int32(degrees)) == .success else { throw DisplayError.refused("This display did not accept the rotation.") }
  }

  /// Switches a display off or on in software. The cable stays in.
  public static func setConnected(_ id: CGDirectDisplayID, _ on: Bool) throws {
    guard let set = PrivateAPI.setEnabled else { throw DisplayError.unsupported("This macOS does not let Sunmill switch displays off.") }
    if !on {
      let others = onlineIDs().filter { $0 != id && CGDisplayIsActive($0) != 0 && !isOurs($0) }
      guard !others.isEmpty else { throw DisplayError.refused("This is the only screen left on, so it stays on.") }
    }
    try configure(.session) { set($0, id, on) }
  }

  /// Nil on Macs without a lid.
  private static var lid: Bool? {
    let root = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain")); defer { IOObjectRelease(root) }
    return IORegistryEntryCreateCFProperty(root, "AppleClamshellState" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? Bool
  }
  static var lidIsClosed: Bool { lid ?? false }
  public static var hasLid: Bool { lid != nil }

  /// Displays macOS knows about but that are switched off.
  public static func switchedOff() -> [CGDirectDisplayID] {
    guard let list = PrivateAPI.listAll else { return [] }
    var ids = [CGDirectDisplayID](repeating: 0, count: 32); var n: UInt32 = 0
    guard list(32, &ids, &n) == .success else { return [] }
    let online = Set(onlineIDs())
    return ids.prefix(Int(n)).filter { !online.contains($0) && $0 != 0 }
  }
}

public enum ColorProfiles {
  static func info(_ id: CGDirectDisplayID) -> [String: Any]? {
    guard let u = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue() else { return nil }
    return ColorSyncDeviceCopyDeviceInfo(kColorSyncDisplayDeviceClass.takeUnretainedValue(), u)?.takeRetainedValue() as? [String: Any]
  }
  /// The profile file in use: the chosen one, or the factory one.
  public static func current(_ id: CGDirectDisplayID) -> String? {
    guard let d = info(id) else { return nil }
    if let c = d["CustomProfiles"] as? [String: Any], let u = c.values.compactMap({ $0 as? URL }).first { return u.path }
    guard let f = d["FactoryProfiles"] as? [String: Any] else { return nil }
    let key = f["DeviceDefaultProfileID"] as? String ?? "1"
    return ((f[key] as? [String: Any])?["DeviceProfileURL"] as? URL)?.path
  }
  /// Display profiles installed on this Mac, by name.
  public static func installed() -> [(name: String, path: String)] {
    final class Bag { var found: [String: String] = [:] }
    let bag = Bag()
    ColorSyncIterateInstalledProfiles({ info, ctx in
      guard let d = info as? [String: Any], let ctx, (d["com.apple.ColorSync.ProfileClass"] as? String)?.hasPrefix("mntr") == true,
            let n = d["com.apple.ColorSync.ProfileDescription"] as? String, let u = d["com.apple.ColorSync.ProfileURL"] as? URL else { return true }
      Unmanaged<Bag>.fromOpaque(ctx).takeUnretainedValue().found[n] = u.path; return true
    }, nil, Unmanaged.passUnretained(bag).toOpaque(), nil)
    return bag.found.map { ($0.key, $0.value) }.sorted { $0.0.localizedStandardCompare($1.0) == .orderedAscending }
  }
  public static func name(_ path: String) -> String? {
    guard let p = ColorSyncProfileCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil)?.takeRetainedValue() else { return nil }
    return ColorSyncProfileCopyDescriptionString(p)?.takeRetainedValue() as String?
  }
  public static func set(_ path: String, on id: CGDirectDisplayID) -> Bool {
    guard FileManager.default.fileExists(atPath: path), let u = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue() else { return false }
    let profiles = ["1": URL(fileURLWithPath: path) as CFURL] as CFDictionary
    return ColorSyncDeviceSetCustomProfiles(kColorSyncDisplayDeviceClass.takeUnretainedValue(), u, profiles)
  }
}
