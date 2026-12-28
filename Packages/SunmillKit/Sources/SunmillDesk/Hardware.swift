import AppKit
import CSunmill
import CoreGraphics
import SunmillCore
import SunmillHardware

/// One monitor's own controls.
public protocol MonitorDials: AnyObject, Sendable {
  func read(_ c: MonitorLink.Control) async -> MonitorLink.Reading?
  func write(_ c: MonitorLink.Control, _ value: Int)
  func confirm(_ c: MonitorLink.Control, _ value: Int) async -> Bool
  func inputs() async -> [MonitorLink.Input]
  func listed(_ c: MonitorLink.Control) async -> [Int]
  func dataSheet() async -> Data?
  func read(code: UInt8) async -> MonitorLink.Reading?
  func write(code: UInt8, _ value: Int)
  func forget()
}
extension MonitorLink: MonitorDials {}

public enum HardwareEvent: Sendable { case displaysChanged, slept, woke }

/// Everything the desk engine can do to real screens.
@MainActor public protocol DeskHardware: AnyObject {
  var canMirror: Bool { get }
  var hasLid: Bool { get }
  func listen(_ handler: @escaping @MainActor (HardwareEvent) -> Void)
  func snapshot() async -> [LiveDisplay]
  /// Listed but not usable yet, as displays are for a few seconds while they wake.
  func unready() async -> [CGDirectDisplayID]
  func links() async -> [Int: any MonitorDials]
  func arrange(_ moves: [Displays.Move], hold: Displays.Hold) async throws
  func mirror(_ panel: CGDirectDisplayID, onto source: CGDirectDisplayID?) async throws
  func makeScreen(_ key: UUID, name: String, size: SizeSpec, mm: CGSize, hidden: Bool) async throws -> CGDirectDisplayID
  func dropScreen(_ key: UUID)
  func rotate(_ id: CGDirectDisplayID, _ degrees: Int) async throws
  func setConnected(_ id: CGDirectDisplayID, _ on: Bool) async throws
  func appleLight(_ id: CGDirectDisplayID) -> Double?
  /// Lux in the room, or nil when nothing can measure it.
  func roomLight() -> Double?
  func setAppleLight(_ id: CGDirectDisplayID, _ v: Double)
  func dim(_ id: CGDirectDisplayID, _ factor: Double, _ picture: Tuning)
  /// False where macOS shows nothing of a color table. Such a display can still be dimmed, with a sheet.
  func canTint(_ id: CGDirectDisplayID) -> Bool
  /// A black sheet over everything. A click on it calls back.
  func black(_ id: CGDirectDisplayID, _ on: Bool, clicked: @escaping @MainActor () -> Void)
  func corners(_ id: CGDirectDisplayID, _ radius: Double)
  func setHDR(_ id: CGDirectDisplayID, _ on: Bool)
  /// Apple's own picture presets, and which one is on.
  func presets(_ id: CGDirectDisplayID) -> (names: [String], active: Int)
  func setPreset(_ id: CGDirectDisplayID, _ i: Int) -> Bool
  func colorModes(_ id: CGDirectDisplayID) -> [ColorMode]
  func setColorMode(_ id: CGDirectDisplayID, _ i: Int) -> Bool
  func reapplyDimming()
  func clearDimming()
  func headroom(_ id: CGDirectDisplayID) -> Double
  func boost(_ id: CGDirectDisplayID, _ factor: Double)
  func setProfile(_ path: String, on id: CGDirectDisplayID) -> Bool
}

/// The real thing. Slow calls run off the main thread so the panel never stutters.
@MainActor public final class LiveHardware: DeskHardware {
  private let screens = VirtualScreens(), dimmer = SoftwareDimmer(), booster = Booster(), shade = Shade(), dressing = Dressing()
  private var handler: (@MainActor (HardwareEvent) -> Void)?
  private var observers: [NSObjectProtocol] = [], remote: Set<CGDirectDisplayID> = []
  private nonisolated static let queue = DispatchQueue(label: "io.github.mateuszhoffman.sunmill.configure", qos: .userInitiated)
  public init() {}
  public var canMirror: Bool { VirtualScreens.isSupported }
  public var hasLid: Bool { Displays.hasLid }

  private nonisolated func off<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
    try await withCheckedThrowingContinuation { k in Self.queue.async { k.resume(with: Result { try work() }) } }
  }

  public func listen(_ handler: @escaping @MainActor (HardwareEvent) -> Void) {
    self.handler = handler
    CGDisplayRegisterReconfigurationCallback({ _, flags, me in
      guard !flags.contains(.beginConfigurationFlag), let me else { return }
      let hw = Unmanaged<LiveHardware>.fromOpaque(me).takeUnretainedValue()
      MainActor.assumeIsolated { hw.handler?(.displaysChanged) }
    }, Unmanaged.passUnretained(self).toOpaque())
    let c = NSWorkspace.shared.notificationCenter
    func on(_ n: Notification.Name, _ e: HardwareEvent) {
      observers.append(c.addObserver(forName: n, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.handler?(e) } })
    }
    on(NSWorkspace.willSleepNotification, .slept); on(NSWorkspace.screensDidSleepNotification, .slept)
    on(NSWorkspace.didWakeNotification, .woke); on(NSWorkspace.screensDidWakeNotification, .woke)
  }

  public func snapshot() async -> [LiveDisplay] {
    let all = (try? await off { Displays.snapshot() }) ?? []
    remote = Set(all.filter(\.isRemote).map(\.id)); return all
  }
  public func unready() async -> [CGDirectDisplayID] { (try? await off { Displays.unready() }) ?? [] }
  public func links() async -> [Int: any MonitorDials] { (try? await off { MonitorLink.discover(for: Displays.snapshot()) }) ?? [:] }
  public func arrange(_ moves: [Displays.Move], hold: Displays.Hold) async throws { try await off { try Displays.arrange(moves, hold: hold) } }
  public func rotate(_ id: CGDirectDisplayID, _ degrees: Int) async throws { try await off { try Displays.setRotation(id, degrees) } }
  public func setConnected(_ id: CGDirectDisplayID, _ on: Bool) async throws { try await off { try Displays.setConnected(id, on) } }

  public func mirror(_ panel: CGDirectDisplayID, onto source: CGDirectDisplayID?) async throws {
    let want = source ?? kCGNullDirectDisplay
    // Session scope: with app-only scope macOS answers "success" and changes nothing.
    try await off { try Displays.configure(.session) { CGConfigureDisplayMirrorOfDisplay($0, panel, want) } }
    for _ in 0..<60 {
      if CGDisplayMirrorsDisplay(panel) == want { return }
      try await Task.sleep(for: .milliseconds(50))
    }
    throw DisplayError.notHeld("macOS said yes but the display did not switch.")
  }
  public func makeScreen(_ key: UUID, name: String, size: SizeSpec, mm: CGSize, hidden: Bool) async throws -> CGDirectDisplayID {
    try await screens.make(key, name: name, size: size, mm: mm, hidden: hidden)
  }
  public func dropScreen(_ key: UUID) { screens.drop(key) }

  public func roomLight() -> Double? { RoomLight.lux() }
  public func appleLight(_ id: CGDirectDisplayID) -> Double? { AppleLight.canSet(id) ? AppleLight.get(id) : nil }
  public func setAppleLight(_ id: CGDirectDisplayID, _ v: Double) { AppleLight.set(id, v) }
  /// Normally the color table. A mirrored panel shows a hidden screen's picture, so there the picture itself is shaded.
  public func dim(_ id: CGDirectDisplayID, _ factor: Double, _ picture: Tuning) {
    let sheet = CGDisplayMirrorsDisplay(id) != 0 || !canTint(id)
    let done = dimmer.set(id, sheet ? 1 : factor, sheet ? Tuning() : picture)
    shade.set(id, sheet || !done ? factor : 1)
  }
  public func canTint(_ id: CGDirectDisplayID) -> Bool { !remote.contains(id) && !MacFacts.ignoresColorTable(chip: ThisMac.chip, builtin: CGDisplayIsBuiltin(id) != 0) }
  public func black(_ id: CGDirectDisplayID, _ on: Bool, clicked: @escaping @MainActor () -> Void) { dressing.black(id, on, clicked) }
  public func corners(_ id: CGDirectDisplayID, _ radius: Double) { dressing.corners(id, radius) }
  public func setHDR(_ id: CGDirectDisplayID, _ on: Bool) { SunSystem.setHDR(id, on: on) }
  public func presets(_ id: CGDirectDisplayID) -> (names: [String], active: Int) { (SunSystem.presets(id), SunSystem.activePreset(id)) }
  public func setPreset(_ id: CGDirectDisplayID, _ i: Int) -> Bool { SunSystem.setPreset(id, index: i) }
  public func colorModes(_ id: CGDirectDisplayID) -> [ColorMode] { SystemSwitch.colorModes(id) }
  public func setColorMode(_ id: CGDirectDisplayID, _ i: Int) -> Bool { SunSystem.setColorMode(id, index: i) }
  public func reapplyDimming() { dimmer.reapply(); shade.refit() }
  public func clearDimming() { dimmer.clear(); booster.clear(); shade.clear(); dressing.clear() }
  public func headroom(_ id: CGDirectDisplayID) -> Double {
    MacFacts.headroom(potential: Double(NSScreen.with(id)?.maximumPotentialExtendedDynamicRangeColorComponentValue ?? 1), builtin: CGDisplayIsBuiltin(id) != 0, hdrOn: SunSystem.hdr(on: id))
  }
  public func boost(_ id: CGDirectDisplayID, _ factor: Double) { booster.set(id, factor) }
  public func setProfile(_ path: String, on id: CGDirectDisplayID) -> Bool { ColorProfiles.set(path, on: id) }
}

public extension NSScreen {
  var displayID: CGDirectDisplayID { deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID ?? 0 }
  static func with(_ id: CGDirectDisplayID) -> NSScreen? {
    let shown = CGDisplayMirrorsDisplay(id) == 0 ? id : CGDisplayMirrorsDisplay(id)
    return screens.first { $0.displayID == shown }
  }
}
