import SunmillCore
import SwiftUI

/// What the audience sees, in words, and the few things to do about it.
struct ShareBar: View {
  let share: SharedScreen
  @Bindable var state: ShareState
  @State private var windows: [OtherWindows.Item] = []

  private var status: (String, String) {
    if let p = state.problem { return ("exclamationmark.triangle.fill", p) }
    if state.isHolding { return ("pause.fill", "Your audience sees a still picture") }
    if state.isInside { return ("cursorarrow", "Your pointer is on the shared screen. Push past an edge to come back") }
    if state.covered > 0 { return ("eye.slash.fill", state.covered == 1 ? "1 private detail is covered" : "\(state.covered) private details are covered") }
    return ("rectangle.inset.filled.and.person.filled", "In your meeting, share the screen called Shared Screen")
  }

  var body: some View {
    HStack(spacing: 8) {
      Image(systemName: status.0).font(.system(size: 12, weight: .semibold)).frame(width: 18).accessibilityHidden(true)
      Text(status.1).font(.system(size: 12, weight: .medium)).lineLimit(2).fixedSize(horizontal: false, vertical: true)
      Spacer(minLength: 8)
      Menu {
        if !OtherWindows.isAllowed { Section("Moving windows for you needs Accessibility access. Dragging one past the edge of your screen works without it") { Button("Allow…") { OtherWindows.ask() } } }
        ForEach(share.windows().prefix(14)) { w in Button(w.title.isEmpty ? w.app : "\(w.app): \(w.title)") { share.bring(w) } }
      } label: { label("Bring a Window", "macwindow.badge.plus") }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().help("Or drop a window on the picture")
      Button { share.hold(!state.isHolding) } label: { label(state.isHolding ? "Show Live" : "Hold Picture", state.isHolding ? "play.fill" : "pause.fill", on: state.isHolding) }.buttonStyle(.plain).disabled(!state.isAllowed).opacity(state.isAllowed ? 1 : 0.4).help(state.isAllowed ? "Freezes what your audience sees while you rearrange things" : "Needs Screen Recording access")
      Menu {
        Picker("Size", selection: Binding(get: { state.size }, set: { share.setSize($0) })) { ForEach(ShareState.Size.allCases) { Text("\($0.rawValue), \(String($0.points.0)) × \(String($0.points.1))").tag($0) } }.pickerStyle(.inline)
        Divider()
        Toggle("Cover Passwords and Card Numbers", isOn: Binding(get: { state.guards }, set: { share.guardPrivate($0) })).disabled(!state.isAllowed)
      } label: { Image(systemName: "ellipsis").font(.system(size: 13, weight: .semibold)).accessibilityLabel("Size and privacy").frame(width: 30, height: 30).background(Capsule().fill(.white.opacity(0.1))).contentShape(.capsule) }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
    }
    .foregroundStyle(Look.onWell).padding(.horizontal, 14).frame(maxWidth: .infinity, maxHeight: .infinity).background(Color(white: 0.09))
  }
  private func label(_ t: String, _ icon: String, on: Bool = false) -> some View {
    HStack(spacing: 6) { Image(systemName: icon).font(.system(size: 11, weight: .semibold)).accessibilityHidden(true); Text(t).font(.system(size: 12, weight: .semibold)) }
      .foregroundStyle(on ? Look.onLight : Look.onWell).padding(.horizontal, 12).frame(height: 30).background(Capsule().fill(on ? AnyShapeStyle(Look.light) : AnyShapeStyle(.white.opacity(0.1)))).contentShape(.capsule)
  }
}

/// Shown over the empty picture until macOS allows it.
struct SharePermission: View {
  let share: SharedScreen
  let state: ShareState
  var body: some View {
    if state.isOn, !state.isAllowed {
      VStack(spacing: 14) {
        Text("Your shared screen is ready").font(.system(size: 20, weight: .semibold))
        Text("To show it here as well, macOS needs Screen Recording access. Nothing is recorded or saved, and nothing leaves this Mac. You may have to reopen Sunmill afterwards.").font(.system(size: 13, weight: .medium)).multilineTextAlignment(.center).frame(maxWidth: 420)
        Button { share.askForPicture() } label: { Text("Allow…").font(.system(size: 13, weight: .semibold)).foregroundStyle(Look.onLight).frame(width: 120, height: 34).background(Capsule().fill(Look.light)).contentShape(.capsule) }.buttonStyle(.plain)
      }.foregroundStyle(Look.onWell).frame(maxWidth: .infinity, maxHeight: .infinity).background(Color(white: 0.06))
    }
  }
}
