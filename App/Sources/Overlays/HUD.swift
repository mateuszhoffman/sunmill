import AppKit
import SunmillCore
import SunmillDesk
import SwiftUI

/// The read-out for changes made from the keyboard. It looks and sits like the one macOS shows for its own keys, on every display that changed. Never takes focus.
final class HUD {
  enum Content: Equatable { case light, volume, scene(String) }
  private let engine: DeskEngine, prefs: Preferences
  private var windows: [UUID: (panel: NSPanel, content: Content)] = [:], hide: Task<Void, Never>?
  static let size = NSSize(width: 308, height: 64)
  init(engine: DeskEngine, prefs: Preferences) { self.engine = engine; self.prefs = prefs }

  func show(volumeOf s: Screen) { present([s], .volume) }
  func show(scene: String) { present(engine.screens, .scene(scene)) }
  func show() { present(engine.screens, .light) }

  private func present(_ on: [Screen], _ content: Content) {
    guard prefs.hud != .off else { return }
    for s in on {
      guard let ns = NSScreen.screens.first(where: { $0.displayID == s.drawID }) else { continue }
      let w = windows[s.id]?.panel ?? make()
      // The same read-out stays in place while a key is held, so the bar grows instead of blinking.
      if windows[s.id]?.content != content { w.contentView = FloatingGlass(HUDView(screen: s, content: content).frame(width: Self.size.width, height: Self.size.height), radius: Self.size.height / 2) }
      windows[s.id] = (w, content)
      w.setFrame(FloatingGlass<HUDView>.frame(for: Self.place(prefs.hud, in: ns.visibleFrame)), display: true)
      w.alphaValue = 1; w.orderFrontRegardless()
    }
    hide?.cancel()
    hide = Task {
      try? await Task.sleep(for: .seconds(1.3)); guard !Task.isCancelled else { return }
      await NSAnimationContext.runAnimationGroup { c in c.duration = 0.25; for w in windows.values { w.panel.animator().alphaValue = 0 } }
      guard !Task.isCancelled else { return }
      for w in windows.values { w.panel.orderOut(nil) }; windows.removeAll()
    }
  }
  static func place(_ p: Preferences.HUDPlace, in f: NSRect) -> NSRect {
    let x = p == .right ? f.maxX - size.width - 12 : f.midX - size.width / 2
    return NSRect(origin: NSPoint(x: x, y: p == .bottom ? f.minY + min(48, f.height * 0.06) : f.maxY - size.height - 10), size: size)
  }
  private func make() -> NSPanel {
    let w = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    w.level = .screenSaver; w.isOpaque = false; w.backgroundColor = .clear; w.ignoresMouseEvents = true; w.hasShadow = false; w.isReleasedWhenClosed = false
    w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
    return w
  }
}

struct HUDView: View {
  let screen: Screen
  let content: HUD.Content
  @Environment(\.colorScheme) private var scheme
  var body: some View {
    Group {
      switch content {
      case .scene(let n): HStack(spacing: 10) { Image(systemName: "checkmark").font(.system(size: 17, weight: .medium)); Text(n).font(.system(size: 15, weight: .medium)).lineLimit(1) }.padding(.horizontal, 26)
      case .light: line(screen.light < 0 ? "moon" : "sun.max", LightScale.position(screen.light, boost: screen.canBoost))
      case .volume: let v = screen.volume ?? 0; line(v == 0 ? "speaker.slash" : v < 0.34 ? "speaker.wave.1" : v < 0.67 ? "speaker.wave.2" : "speaker.wave.3", v)
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    // Dark glass over a white window is a middle gray. This keeps the white bar readable on it.
    .background(.black.opacity(scheme == .dark ? 0.42 : 0), in: .capsule)
    .accessibilityHidden(true)
  }
  private func line(_ icon: String, _ part: Double) -> some View {
    HStack(spacing: 13) {
      Image(systemName: icon).font(.system(size: 23, weight: .regular)).frame(width: 34)
      Steps(part: part).frame(height: 5)
    }.padding(.leading, 17).padding(.trailing, 28)
  }
}

/// Sixteen steps, one for each press of a key. With ⇧⌥ a step fills by quarters.
struct Steps: View {
  var part: Double
  /// How much of each step is filled, 0 to 1.
  static func fill(_ part: Double) -> [Double] { (0..<16).map { min(max(part * 16 - Double($0), 0), 1) } }
  @Environment(\.accessibilityReduceMotion) private var still
  @Environment(\.colorSchemeContrast) private var contrast
  @Environment(\.colorScheme) private var scheme
  // Plain black or white: glass turns .primary into a gray that is hard to read.
  private var ink: Color { scheme == .dark ? .white : .black }
  var body: some View {
    HStack(spacing: 1) {
      ForEach(Array(Self.fill(part).enumerated()), id: \.offset) { _, f in
        GeometryReader { g in
          ZStack(alignment: .leading) {
            Rectangle().fill(ink.opacity(contrast == .increased ? 0.45 : 0.22))
            Rectangle().fill(ink).frame(width: g.size.width * f)
          }
        }
      }
    }.clipShape(.capsule).animation(still ? nil : .easeOut(duration: 0.1), value: part)
  }
}
