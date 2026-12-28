import AppKit
import SunmillCore
import SunmillDesk
import SwiftUI

/// "Keep this size?" on every display, so the question is visible even if one of them went dark.
final class TrialWindows {
  private let engine: DeskEngine
  private var windows: [KeyPanel] = []
  init(engine: DeskEngine) {
    self.engine = engine
    whenever { engine.trial?.phase } _: { [weak self] in self?.update($0) }
  }
  private func update(_ p: Trial<DeskState>.Phase?) {
    close()
    guard case .waiting(let until) = p, let change = engine.trialChange else { return }
    for (i, ns) in NSScreen.screens.enumerated() {
      let w = KeyPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
      w.level = .screenSaver; w.isOpaque = false; w.backgroundColor = .clear; w.hasShadow = false; w.isReleasedWhenClosed = false; w.title = change.headline
      w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
      w.onCancel = { [engine] in Task { await engine.putTrialBack() } }
      let h = FloatingGlass(TrialView(engine: engine, change: change, until: until), radius: 24); w.contentView = h
      let size = h.host.fittingSize, f = ns.visibleFrame
      w.setFrame(NSRect(x: (f.midX - size.width / 2).rounded(), y: (f.midY - size.height / 2).rounded(), width: size.width, height: size.height).insetBy(dx: -36, dy: -36), display: true)
      let main = ns.displayID == engine.screens.first { $0.id == change.screen }?.drawID || i == NSScreen.screens.count - 1 && windows.isEmpty
      if main { w.makeKeyAndOrderFront(nil) } else { w.orderFrontRegardless() }
      windows.append(w)
    }
    if let k = windows.first(where: \.isKeyWindow) { NSAccessibility.post(element: k, notification: .announcementRequested, userInfo: [.announcement: "\(change.headline) It goes back by itself in \(Int(until.timeIntervalSinceNow.rounded())) seconds.", .priority: NSAccessibilityPriorityLevel.high.rawValue]) }
  }
  private func close() { windows.forEach { $0.orderOut(nil) }; windows = [] }
}

struct TrialView: View {
  let engine: DeskEngine
  let change: DeskEngine.Change
  let until: Date
  var body: some View {
    VStack(spacing: 14) {
      VStack(spacing: 4) {
        Text(change.headline).font(.system(size: 17, weight: .semibold))
        // Ticks once a second, and only while this question is on screen.
        TimelineView(.periodic(from: until.addingTimeInterval(-60), by: 1)) { t in
          Text("\(change.title) goes back in \(max(0, Int(until.timeIntervalSince(t.date).rounded(.up)))) seconds").font(.system(size: 13, weight: .medium).monospacedDigit()).quiet()
        }
      }
      HStack(spacing: 8) {
        Button { Task { await engine.putTrialBack() } } label: { Text("Put back").frame(width: 124, height: 34).background(Capsule().fill(.primary.opacity(0.1))).contentShape(.capsule) }.buttonStyle(.plain).keyboardShortcut(.cancelAction)
        Button { Task { await engine.keep() } } label: { Text("Keep it").foregroundStyle(Look.ground).frame(width: 124, height: 34).background(Capsule().fill(.primary)).contentShape(.capsule) }.buttonStyle(.plain).keyboardShortcut(.defaultAction)
      }.font(.system(size: 13, weight: .semibold))
    }
    .padding(22).frame(width: 320).surface(24)
  }
}
