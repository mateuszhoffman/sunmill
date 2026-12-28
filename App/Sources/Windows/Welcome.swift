import AppKit
import SunmillCore
import SunmillDesk
import SwiftUI

/// The first launch: the person's own desk, already recognised. One screen, and no permission unless someone ticks the keys.
final class WelcomeWindow: NSObject, NSWindowDelegate {
  let window: NSWindow
  private let done: () -> Void
  init(engine: DeskEngine, done: @escaping () -> Void) {
    self.done = done
    window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 520), styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
    super.init()
    window.titleVisibility = .hidden; window.titlebarAppearsTransparent = true; window.isReleasedWhenClosed = false; window.isMovableByWindowBackground = true; window.title = "Welcome to Sunmill"
    let host = NSHostingView(rootView: WelcomeView(engine: engine, prefs: SunmillApp.shared.prefs) { [weak self] in self?.window.close() })
    host.safeAreaRegions = []; window.contentView = host
    window.delegate = self; window.center()
  }
  func show() { NSApp.activate(); window.makeKeyAndOrderFront(nil) }
  func windowWillClose(_ n: Notification) { done() }
}

struct WelcomeView: View {
  let engine: DeskEngine
  @Bindable var prefs: Preferences
  var close: () -> Void
  @State private var lit = false
  @Environment(\.accessibilityReduceMotion) private var still

  var body: some View {
    VStack(spacing: 0) {
      HStack(alignment: .top, spacing: 16) {
        ForEach(Array(engine.screens.enumerated()), id: \.element.id) { i, s in
          VStack(spacing: 10) {
            Pool(position: lit ? LightScale.position(s.light, boost: s.canBoost) : 0, value: Look.level(s.light), icon: s.light < 0 ? "moon.fill" : "sun.max.fill", zero: LightScale.position(0, boost: s.canBoost), size: 44).frame(width: 116, height: 208)
            Text(s.title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
          }.frame(width: 116).animation(still ? .linear(duration: 0.2) : .spring(duration: 0.9, bounce: 0).delay(0.2 + Double(i) * 0.12), value: lit)
        }
      }
      .frame(height: 238).padding(.top, 52).accessibilityElement(children: .ignore).accessibilityLabel("Your desk: \(engine.screens.map(\.title).joined(separator: ", "))")
      Text("This is your desk").font(.system(size: 28, weight: .semibold)).padding(.top, 26)
      Text("Sunmill remembers where every screen goes, how big things look and how bright it is, and puts it all back after sleep, docking or a restart.")
        .font(.system(size: 14, weight: .medium)).multilineTextAlignment(.center).quiet().frame(width: 420).padding(.top, 8)
      Spacer(minLength: 18)
      HStack {
        VStack(alignment: .leading, spacing: 8) {
          Toggle("Open at login", isOn: $prefs.opensAtLogin)
          if engine.screens.contains(where: { !$0.live.fingerprint.isBuiltin }) {
            Toggle("Use the keyboard's brightness keys (macOS will ask)", isOn: Binding(get: { prefs.brightnessKeys }, set: { on in
              prefs.brightnessKeys = on; if on { SunmillApp.shared.brightnessKeys.start(askIfNeeded: true) } else { SunmillApp.shared.brightnessKeys.stop() }
            }))
          }
        }.toggleStyle(.checkbox)
        Spacer()
        Button(action: close) { Text("Show me").font(.system(size: 13, weight: .semibold)).foregroundStyle(Look.ground).frame(width: 120, height: 36).background(Capsule().fill(.primary)).contentShape(.capsule) }.buttonStyle(.plain).keyboardShortcut(.defaultAction)
      }.padding(.horizontal, 28).padding(.bottom, 24)
    }
    .frame(width: 600, height: 520).ignoresSafeArea().background(Color(nsColor: .windowBackgroundColor))
    .onAppear { lit = true }
  }
}
