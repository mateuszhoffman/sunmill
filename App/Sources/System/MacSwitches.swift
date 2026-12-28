import AppKit
import IOKit.pwr_mgt
import SunmillDesk
import SunmillHardware
import Observation

/// Switches that belong to the whole Mac. They show what macOS says, not what was last pressed here.
@Observable final class MacSwitches {
  private(set) var isDark = false
  private(set) var nightShift: Bool?
  private(set) var trueTone: Bool?
  private(set) var warmth = 0.5
  /// Asked for by hand. A display can ask as well, in its settings.
  private(set) var isAwake = false
  let canSetDark = SystemSwitch.canSetDark
  @ObservationIgnored private var assertion: IOPMAssertionID = 0
  @ObservationIgnored private var look: NSKeyValueObservation?
  @ObservationIgnored private let engine: DeskEngine

  init(engine: DeskEngine) {
    self.engine = engine
    look = NSApp.observe(\.effectiveAppearance, options: .initial) { [weak self] _, _ in Task { @MainActor in self?.readLook() } }
    whenever({ [engine] in engine.screens.contains { engine.extras($0.id).staysAwake } }) { [weak self] _ in self?.hold() }
    refresh()
  }
  private func readLook() { isDark = NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua }
  func refresh() { nightShift = SystemSwitch.nightShift; trueTone = SystemSwitch.trueTone; warmth = SystemSwitch.nightWarmth; hold() }

  func setDark(_ on: Bool) { SystemSwitch.setDark(on) }
  func setNightShift(_ on: Bool) { SystemSwitch.setNightShift(on); nightShift = SystemSwitch.nightShift }
  func setTrueTone(_ on: Bool) { SystemSwitch.setTrueTone(on); trueTone = SystemSwitch.trueTone }
  func setWarmth(_ v: Double) { SystemSwitch.nightWarmth = v; warmth = v }
  func setAwake(_ on: Bool) { isAwake = on; hold() }

  private func hold() {
    let want = isAwake || engine.screens.contains { engine.extras($0.id).staysAwake }
    if want, assertion == 0 { IOPMAssertionCreateWithName(kIOPMAssertPreventUserIdleDisplaySleep as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn), "Sunmill keeps the displays on" as CFString, &assertion) }
    else if !want, assertion != 0 { IOPMAssertionRelease(assertion); assertion = 0 }
  }
  func sleepDisplays() { Self.run("/usr/bin/pmset", ["displaysleepnow"]) }
  /// Runs something from the Shortcuts app by name.
  static func runShortcut(_ name: String) { run("/usr/bin/shortcuts", ["run", name]) }
  private static func run(_ path: String, _ args: [String]) { let p = Process(); p.executableURL = URL(filePath: path); p.arguments = args; try? p.run() }
}
