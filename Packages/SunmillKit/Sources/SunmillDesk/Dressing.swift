import AppKit

/// Sheets that lie over a whole display: black, or just rounded corners.
@MainActor final class Dressing {
  private var blacks: [CGDirectDisplayID: NSWindow] = [:], frames: [CGDirectDisplayID: NSWindow] = [:]

  func black(_ id: CGDirectDisplayID, _ on: Bool, _ clicked: @escaping @MainActor () -> Void) {
    guard on, let screen = NSScreen.with(id) else { blacks.removeValue(forKey: id)?.orderOut(nil); return }
    if let w = blacks[id] { w.setFrame(screen.frame, display: true); return }
    let w = make(screen.frame); w.ignoresMouseEvents = false; w.isOpaque = true; w.backgroundColor = .black
    let v = Curtain(frame: NSRect(origin: .zero, size: screen.frame.size)); v.clicked = clicked; w.contentView = v
    let t = NSTextField(labelWithString: "Click to show this screen again"); t.font = .systemFont(ofSize: 15, weight: .medium); t.textColor = NSColor(white: 0.6, alpha: 1); t.sizeToFit()
    t.setFrameOrigin(NSPoint(x: (v.bounds.width - t.frame.width) / 2, y: v.bounds.height * 0.12)); v.addSubview(t)
    w.orderFrontRegardless(); blacks[id] = w
    Task { try? await Task.sleep(for: .seconds(3)); await NSAnimationContext.runAnimationGroup { $0.duration = 0.6; t.animator().alphaValue = 0 } }
  }

  func corners(_ id: CGDirectDisplayID, _ radius: Double) {
    guard radius >= 1, let screen = NSScreen.with(id) else { frames.removeValue(forKey: id)?.orderOut(nil); return }
    let w = frames[id] ?? make(screen.frame); frames[id] = w
    w.setFrame(screen.frame, display: false); w.ignoresMouseEvents = true
    let v = NSView(frame: NSRect(origin: .zero, size: screen.frame.size)), l = CAShapeLayer(), p = CGMutablePath()
    p.addRect(v.bounds); p.addRoundedRect(in: v.bounds, cornerWidth: radius, cornerHeight: radius)
    l.path = p; l.fillRule = .evenOdd; l.fillColor = .black; v.wantsLayer = true; v.layer!.addSublayer(l); w.contentView = v
    w.orderFrontRegardless()
  }
  func clear() { for w in Array(blacks.values) + Array(frames.values) { w.orderOut(nil) }; blacks = [:]; frames = [:] }

  private func make(_ f: NSRect) -> NSWindow {
    let w = NSPanel(contentRect: f, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    w.isReleasedWhenClosed = false; w.isOpaque = false; w.backgroundColor = .clear; w.hasShadow = false; w.hidesOnDeactivate = false
    w.level = NSWindow.Level(rawValue: Int(CGShieldingWindowLevel())); w.sharingType = .none
    w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
    return w
  }
  private final class Curtain: NSView {
    var clicked: @MainActor () -> Void = {}
    override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }
    override func mouseDown(with e: NSEvent) { clicked() }
  }
}
