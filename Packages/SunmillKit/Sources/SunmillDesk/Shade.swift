import AppKit

/// A black sheet over the whole picture that lets clicks through and stays out of screenshots.
@MainActor final class Shade {
  private var windows: [CGDirectDisplayID: NSWindow] = [:]
  func set(_ id: CGDirectDisplayID, _ factor: Double) {
    guard factor < 0.999, let screen = NSScreen.with(id) else { windows[id]?.orderOut(nil); windows[id] = nil; return }
    let w = windows[id] ?? make(); windows[id] = w
    w.setFrame(screen.frame, display: false); w.alphaValue = 1 - factor; w.orderFrontRegardless()
  }
  /// A display that changed size needs a sheet of its new size.
  func refit() { for (id, w) in windows { if let s = NSScreen.with(id), w.frame != s.frame { w.setFrame(s.frame, display: false); w.orderFrontRegardless() } } }
  func clear() { for w in windows.values { w.orderOut(nil) }; windows = [:] }
  private func make() -> NSWindow {
    let w = NSWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: false)
    w.isReleasedWhenClosed = false; w.isOpaque = false; w.backgroundColor = .black; w.hasShadow = false
    w.ignoresMouseEvents = true; w.level = NSWindow.Level(rawValue: Int(CGShieldingWindowLevel())); w.sharingType = .none
    w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
    return w
  }
}
