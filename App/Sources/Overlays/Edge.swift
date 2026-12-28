import AppKit
import SwiftUI

/// A thin light around one real display, to show which one a name belongs to.
final class EdgeLight {
  private var window: NSPanel?, names: [NSPanel] = [], fade: Task<Void, Never>?
  func show(on id: CGDirectDisplayID) {
    hide()
    guard let ns = NSScreen.screens.first(where: { $0.displayID == id }) else { return }
    let w = NSPanel(contentRect: ns.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    w.level = .popUpMenu - 1; w.isOpaque = false; w.backgroundColor = .clear; w.hasShadow = false; w.ignoresMouseEvents = true; w.isReleasedWhenClosed = false
    w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
    let v = NSView(); v.wantsLayer = true; w.contentView = v
    // White inside black, so it shows on any picture.
    for (inset, width, color) in [(0, 8, NSColor.black), (0, 6, NSColor.white)] as [(CGFloat, CGFloat, NSColor)] {
      let l = CALayer(); l.frame = CGRect(origin: .zero, size: ns.frame.size).insetBy(dx: inset, dy: inset); l.borderWidth = width; l.borderColor = color.cgColor; v.layer?.addSublayer(l)
    }
    w.setFrame(ns.frame, display: true); w.orderFrontRegardless(); window = w
  }
  /// Every display says its own name for a moment.
  func nameAll(_ all: [(CGDirectDisplayID, String)]) {
    fade?.cancel(); names.forEach { $0.orderOut(nil) }; names = []
    for (id, title) in all {
      guard let ns = NSScreen.screens.first(where: { $0.displayID == id }) else { continue }
      let w = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
      w.level = .screenSaver; w.isOpaque = false; w.backgroundColor = .clear; w.hasShadow = false; w.ignoresMouseEvents = true; w.isReleasedWhenClosed = false
      let h = NSHostingView(rootView: Text(title).font(.system(size: min(ns.frame.height * 0.09, 96), weight: .semibold)).foregroundStyle(Look.onLight).padding(.horizontal, 48).padding(.vertical, 28).background(Look.light, in: .rect(cornerRadius: 14)).fixedSize())
      w.contentView = h; let z = h.fittingSize
      w.setFrame(NSRect(x: (ns.frame.midX - z.width / 2).rounded(), y: (ns.frame.midY - z.height / 2).rounded(), width: z.width, height: z.height), display: true); w.orderFrontRegardless(); names.append(w)
    }
    fade = Task { try? await Task.sleep(for: .seconds(2.5)); guard !Task.isCancelled else { return }; names.forEach { $0.orderOut(nil) }; names = [] }
  }
  func hide() { window?.orderOut(nil); window = nil }
}
private extension NSWindow.Level { static func - (l: Self, n: Int) -> Self { Self(rawValue: l.rawValue - n) } }
