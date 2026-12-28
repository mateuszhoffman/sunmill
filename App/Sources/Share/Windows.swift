import AppKit
import ApplicationServices

/// Windows of other apps, and moving one of them to another screen. Moving needs the Accessibility permission,
/// which is asked for the first time someone moves a window this way.
enum OtherWindows {
  struct Item: Identifiable { var id: CGWindowID, pid: pid_t, app: String, title: String, frame: CGRect }

  static func list(outside area: CGRect) -> [Item] {
    guard let all = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return [] }
    return all.compactMap { w in
      guard w[kCGWindowLayer as String] as? Int == 0, let pid = w[kCGWindowOwnerPID as String] as? pid_t, pid != getpid(), let id = w[kCGWindowNumber as String] as? CGWindowID,
            (w[kCGWindowAlpha as String] as? Double ?? 1) > 0.1, let d = w[kCGWindowBounds as String] as? NSDictionary, let r = CGRect(dictionaryRepresentation: d), r.width > 160, r.height > 100,
            !area.contains(CGPoint(x: r.midX, y: r.midY)) else { return nil }
      return Item(id: id, pid: pid, app: w[kCGWindowOwnerName as String] as? String ?? "", title: w[kCGWindowName as String] as? String ?? "", frame: r)
    }
  }

  static var isAllowed: Bool { AXIsProcessTrusted() }
  static func ask() { AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary) }

  /// Moves a window onto a screen, making it smaller only if it would not fit.
  @discardableResult static func move(_ w: Item, to area: CGRect) -> Bool {
    var list: CFTypeRef?
    guard AXUIElementCopyAttributeValue(AXUIElementCreateApplication(w.pid), kAXWindowsAttribute as CFString, &list) == .success, let all = list as? [AXUIElement] else { return false }
    func rect(_ e: AXUIElement) -> CGRect {
      var p: CFTypeRef?, s: CFTypeRef?, at = CGPoint.zero, size = CGSize.zero
      AXUIElementCopyAttributeValue(e, kAXPositionAttribute as CFString, &p); AXUIElementCopyAttributeValue(e, kAXSizeAttribute as CFString, &s)
      if let p { AXValueGetValue(p as! AXValue, .cgPoint, &at) }; if let s { AXValueGetValue(s as! AXValue, .cgSize, &size) }
      return CGRect(origin: at, size: size)
    }
    guard let e = all.min(by: { off(rect($0), w.frame) < off(rect($1), w.frame) }) else { return false }
    let room = area.insetBy(dx: 24, dy: 0).divided(atDistance: 40, from: .minYEdge).remainder.insetBy(dx: 0, dy: 12)
    var size = CGSize(width: min(w.frame.width, room.width), height: min(w.frame.height, room.height))
    var at = CGPoint(x: room.midX - size.width / 2, y: room.midY - size.height / 2)
    // Position first: some apps refuse a size that does not fit the screen they are still on.
    guard let p = AXValueCreate(.cgPoint, &at), let s = AXValueCreate(.cgSize, &size), AXUIElementSetAttributeValue(e, kAXPositionAttribute as CFString, p) == .success else { return false }
    if size != w.frame.size { AXUIElementSetAttributeValue(e, kAXSizeAttribute as CFString, s); AXUIElementSetAttributeValue(e, kAXPositionAttribute as CFString, p) }
    AXUIElementPerformAction(e, kAXRaiseAction as CFString)
    return true
  }
  private static func off(_ a: CGRect, _ b: CGRect) -> CGFloat { abs(a.minX - b.minX) + abs(a.minY - b.minY) + abs(a.width - b.width) + abs(a.height - b.height) }
}
