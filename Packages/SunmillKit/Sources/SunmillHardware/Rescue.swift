import CoreGraphics
import Foundation
import SunmillCore

/// The way back. Uses nothing but macOS itself, so it works from the app, the safety helper and the command line.
public enum Rescue {
  /// Switches on what should be on, stops mirroring, clears dimming, and puts sizes back if they are known.
  /// - Parameter brightens: also raises a backlight that is near its lowest, for someone who asked for help.
  @discardableResult public static func run(_ net: SafetyNet? = nil, brightens: Bool = false) -> [String] {
    var done: [String] = []
    CGDisplayRestoreColorSyncSettings(); done.append("Dimming cleared")
    let off = Displays.switchedOff(), online = Displays.onlineIDs()
    let wake = WakeRule.displays(off: off, bySunmill: net?.disconnected, builtin: off.first { CGDisplayIsBuiltin($0) != 0 }, lidClosed: Displays.lidIsClosed, othersActive: online.contains { CGDisplayIsActive($0) != 0 && !Displays.isOurs($0) })
    for id in wake where !online.contains(id) {
      if (try? Displays.setConnected(id, true)) != nil { done.append("Display \(id) switched on") }
    }
    let mirrored = Displays.onlineIDs().filter { CGDisplayMirrorsDisplay($0) != 0 }
    let ours = mirrored.filter { VirtualScreens.isHiddenHelper(CGDisplayMirrorsDisplay($0)) }
    if !ours.isEmpty, (try? Displays.configure(.session, { c in
      for id in ours { let e = CGConfigureDisplayMirrorOfDisplay(c, id, kCGNullDirectDisplay); if e != .success { return e } }
      return .success
    })) != nil { done.append("Mirroring stopped") }

    var moves: [Displays.Move] = []
    var spare = Displays.onlineIDs().filter { !Displays.isOurs($0) }
    for e in net?.displays ?? [] where !e.size.viaVirtual {
      guard let i = spare.firstIndex(where: { CGDisplayVendorNumber($0) == e.vendor && CGDisplayModelNumber($0) == e.product && CGDisplaySerialNumber($0) == e.serial }) else { continue }
      moves.append(.init(spare.remove(at: i), size: e.size, origin: e.origin))
    }
    // Twins cannot be told apart from here, so give each its own size back and leave the positions to the app.
    if Set((net?.displays ?? []).map { "\($0.vendor)/\($0.product)/\($0.serial)" }).count != (net?.displays ?? []).count { for i in moves.indices { moves[i].origin = nil } }
    if !moves.isEmpty, needed(moves), (try? Displays.arrange(moves, hold: .permanent)) != nil { done.append("Sizes and positions restored") }
    if brightens {
      for id in Displays.onlineIDs() { if let l = AppleLight.get(id), l < 0.1, AppleLight.set(id, 0.5) { done.append("Display \(id) brighter") } }
      for (n, l) in MonitorLink.discover(for: Displays.snapshot()) where l.brighten() { done.append("Monitor \(n) brighter") }
    }
    return done
  }

  private static func needed(_ moves: [Displays.Move]) -> Bool {
    moves.contains { m in
      let b = CGDisplayBounds(m.id)
      return m.origin.map { $0.x != Int(b.minX) || $0.y != Int(b.minY) } ?? false || !(Displays.currentSpec(m.id).map { $0.matches(m.size!) } ?? false)
    }
  }
}
