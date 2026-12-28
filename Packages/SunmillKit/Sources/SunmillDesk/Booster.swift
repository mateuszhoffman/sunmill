import AppKit
import Metal
import QuartzCore

/// Raises white above normal on displays with HDR headroom, by multiplying the whole picture through a clear layer.
/// Only used where macOS reports headroom.
@MainActor final class Booster {
  private var windows: [CGDirectDisplayID: (window: NSWindow, layer: CAMetalLayer, queue: any MTLCommandQueue)] = [:]

  private var wanted: [CGDirectDisplayID: Double] = [:], rising: Task<Void, Never>?

  /// macOS makes room above white only once something asks for it, over a second or two. More than it has given would wash the picture out.
  func set(_ id: CGDirectDisplayID, _ factor: Double) {
    guard factor > 1.001 else { wanted[id] = nil; return drop(id) }
    wanted[id] = factor; raise(id)
    rising?.cancel()
    rising = Task { for ms in [250, 500, 1000, 1500] { try? await Task.sleep(for: .milliseconds(ms)); if Task.isCancelled { return }; for id in wanted.keys { raise(id) } } }
  }
  private func raise(_ id: CGDirectDisplayID) {
    guard let want = wanted[id], let screen = NSScreen.with(id) else { return drop(id) }
    let factor = min(want, max(1.02, Double(screen.maximumExtendedDynamicRangeColorComponentValue)))
    guard let w = windows[id] ?? make(id, screen) else { return }
    w.window.setFrame(screen.frame, display: false)
    guard let drawable = w.layer.nextDrawable(), let buffer = w.queue.makeCommandBuffer() else { return }
    let pass = MTLRenderPassDescriptor()
    pass.colorAttachments[0].texture = drawable.texture
    pass.colorAttachments[0].loadAction = .clear; pass.colorAttachments[0].storeAction = .store
    pass.colorAttachments[0].clearColor = MTLClearColor(red: factor, green: factor, blue: factor, alpha: 1)
    buffer.makeRenderCommandEncoder(descriptor: pass)?.endEncoding()
    buffer.present(drawable); buffer.commit()
    w.window.orderFrontRegardless()
  }
  func clear() { rising?.cancel(); wanted = [:]; for id in windows.keys { drop(id) } }
  private func drop(_ id: CGDirectDisplayID) { windows[id]?.window.orderOut(nil); windows[id] = nil }

  private func make(_ id: CGDirectDisplayID, _ screen: NSScreen) -> (window: NSWindow, layer: CAMetalLayer, queue: any MTLCommandQueue)? {
    guard let device = CGDirectDisplayCopyCurrentMetalDevice(id) ?? MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else { return nil }
    let w = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
    w.isReleasedWhenClosed = false; w.isOpaque = false; w.backgroundColor = .clear; w.hasShadow = false
    w.ignoresMouseEvents = true; w.level = .screenSaver; w.sharingType = .none
    w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
    let layer = CAMetalLayer()
    layer.device = device; layer.pixelFormat = .rgba16Float; layer.colorspace = CGColorSpace(name: CGColorSpace.extendedLinearDisplayP3)
    layer.wantsExtendedDynamicRangeContent = true; layer.isOpaque = false; layer.drawableSize = CGSize(width: 1, height: 1)
    layer.compositingFilter = "multiplyBlendMode"
    let v = NSView(frame: NSRect(origin: .zero, size: screen.frame.size)); v.layer = layer; v.wantsLayer = true
    w.contentView = v
    windows[id] = (w, layer, queue)
    return windows[id]
  }
}
