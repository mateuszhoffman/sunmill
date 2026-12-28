import AppKit
import SunmillCore
import SunmillDesk
import SwiftUI

/// A quiet read-out at the bottom of each display when light changes from the keyboard. Never takes focus.
final class HUD {
  enum Content: Equatable { case light, volume, scene(String) }
  private let engine: DeskEngine, prefs: Preferences
  private var windows: [UUID: NSPanel] = [:], hide: Task<Void, Never>?
  init(engine: DeskEngine, prefs: Preferences) { self.engine = engine; self.prefs = prefs }

  func show(volumeOf s: Screen) { present([s], .volume) }
  func show(scene: String) { present(engine.screens, .scene(scene)) }
  func show() { present(engine.screens, .light) }

  private func present(_ on: [Screen], _ content: Content) {
    guard prefs.hud != .off else { return }
    for s in on {
      guard let ns = NSScreen.screens.first(where: { $0.displayID == s.drawID }) else { continue }
      let w = windows[s.id] ?? make(); windows[s.id] = w
      let size = NSSize(width: 260, height: 54)
      w.contentView = FloatingGlass(HUDView(screen: s, content: content).frame(width: size.width, height: size.height), radius: 14)
      let f = ns.visibleFrame
      w.setFrame(NSRect(x: f.midX - size.width / 2, y: prefs.hud == .top ? f.maxY - size.height - min(24, f.height * 0.04) : f.minY + min(48, f.height * 0.06), width: size.width, height: size.height).insetBy(dx: -36, dy: -36), display: true)
      w.alphaValue = 1; w.orderFrontRegardless()
    }
    hide?.cancel()
    hide = Task {
      try? await Task.sleep(for: .seconds(1.3)); guard !Task.isCancelled else { return }
      await NSAnimationContext.runAnimationGroup { c in c.duration = 0.18; for w in windows.values { w.animator().alphaValue = 0 } }
      guard !Task.isCancelled else { return }
      for w in windows.values { w.orderOut(nil) }; windows.removeAll()
    }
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
  @Environment(\.accessibilityReduceMotion) private var still
  var body: some View {
    Group {
      switch content {
      case .scene(let n): HStack(spacing: 8) { Image(systemName: "checkmark").font(.system(size: 12, weight: .bold)); Text(n).font(.system(size: 14, weight: .semibold)).lineLimit(1) }.padding(.horizontal, 18)
      case .light, .volume:
        let isLight = content == .light, v = isLight ? screen.light : screen.volume ?? 0
        let pos = isLight ? LightScale.position(v, boost: screen.canBoost) : v
        GeometryReader { g in
          let shown = min(max(pos, 0), 1) * g.size.width
          ZStack(alignment: .leading) {
            Look.deep
            face(isLight, v, shown, g.size).foregroundStyle(Look.onWell)
            ZStack(alignment: .leading) { isLight ? Look.light.opacity(v < 0 ? 0.55 : 1) : Look.sound; face(isLight, v, shown, g.size).foregroundStyle(isLight ? Look.onLight : Look.onWell) }
              .frame(width: g.size.width, height: g.size.height).frame(width: shown, alignment: .leading).clipped()
          }.animation(still ? nil : .spring(duration: 0.22, bounce: 0), value: pos)
        }
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .surface(14)
    .accessibilityHidden(true)
  }
  private func face(_ isLight: Bool, _ v: Double, _ edge: CGFloat, _ size: CGSize) -> some View {
    ZStack(alignment: .leading) {
      Image(systemName: isLight ? (v < 0 ? "moon.fill" : "sun.max.fill") : v == 0 ? "speaker.slash.fill" : "speaker.wave.2.fill").font(.system(size: 14, weight: .semibold)).frame(width: 20).offset(x: 14)
      // The number rides on the edge of the light.
      Text(Look.level(v)).font(.system(size: 30, weight: .semibold).width(.compressed)).monospacedDigit().fixedSize().frame(width: 56, alignment: .trailing).offset(x: min(max(edge - 66, 42), size.width - 68))
    }.frame(width: size.width, height: size.height, alignment: .leading)
  }
}
