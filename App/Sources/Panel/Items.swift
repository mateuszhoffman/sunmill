import SunmillHardware
import SwiftUI

/// Everything a display's part of the panel can hold. Each can be hidden in Settings.
enum PanelItem: String, CaseIterable, Identifiable {
  case size, contrast, volume, mode, refresh, input, profile, image, colorMode, preset, hdr, rotation, position, mirror, window, main, black
  var id: Self { self }
  var title: String {
    switch self {
    case .size: "Text size"; case .contrast: "Contrast"; case .volume: "Volume"; case .mode: "Display mode"; case .refresh: "Refresh rate"; case .input: "Input"
    case .profile: "Color profile"; case .image: "Image"; case .colorMode: "Color mode"; case .preset: "Color preset"; case .hdr: "HDR"; case .rotation: "Rotation"
    case .position: "Position"; case .mirror: "Mirror"; case .window: "Picture in picture"; case .main: "Main display"; case .black: "Black out"
    }
  }
}

extension MonitorLink.Control {
  var title: String { switch self { case .brightness: "Brightness"; case .contrast: "Contrast"; case .sharpness: "Sharpness"; case .red: "Red"; case .green: "Green"; case .blue: "Blue"; case .preset: "Color preset"; case .input: "Input"; case .volume: "Volume"; case .mute: "Mute"; case .power: "Power" } }
}

/// A slider with its name and its number. Brightness is a full bar, everything else a slim line.
struct Bar: View {
  var id: String
  var icon: String?
  var title: String
  var value: String
  var position: Double
  var isStrong = false
  var fill = Look.fill
  var notch: Double?
  var height: CGFloat = 32
  /// One press of an arrow key, as a share of the bar.
  var step = 0.05
  var spoken: String?
  var focus: FocusState<String?>.Binding
  var ended: () -> Void = {}
  var set: (Double) -> Void
  @State private var dragging = false
  @Environment(\.settle) private var settle

  var body: some View {
    Group { if isStrong { strong } else { slim } }
      .ring(focus.wrappedValue == id, radius: isStrong ? 9 : 6, gap: 2)
      .focusable(interactions: .edit).focused(focus, equals: id).focusEffectDisabled()
      .onKeyPress(keys: [.leftArrow, .rightArrow], phases: [.down, .repeat]) { k in
        set(min(max(position + (k.key == .rightArrow ? 1 : -1) * (k.modifiers.contains(.shift) ? step / 5 : step), 0), 1)); return .handled
      }
      .spokenSlider(title, position, step: step, says: spoken ?? value) { v in set(v); ended() }
  }
  private var strong: some View {
    GeometryReader { g in
      // The mark for the lowest backlight shows only when it matters: while dragging, and below it.
      Level(position: position, fill: fill, notch: notch.flatMap { dragging || position <= $0 + 0.01 ? $0 : nil }, radius: 9) {
        HStack(spacing: 4) {
          if let icon { Image(systemName: icon).font(.system(size: height > 40 ? 14 : 12, weight: .semibold)).frame(width: 18) }
          Text(title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
          Spacer(minLength: 6)
          Text(value).font(Look.number(height > 40 ? 17 : 14)).lineLimit(1)
        }.padding(.leading, 8).padding(.trailing, 12)
      }
      .animation(dragging ? nil : settle, value: position)
      .modifier(LevelDrag(width: g.size.width, jumps: true, position: { position }, set: set, isDragging: $dragging, ended: ended))
    }.frame(height: height)
  }
  private var slim: some View {
    HStack(spacing: 0) {
      if let icon { Image(systemName: icon).font(.system(size: 12, weight: .medium)).frame(width: 18).padding(.trailing, Look.gutter - 18) }
      Text(title).font(.system(size: 13)).lineLimit(1).frame(width: 76, alignment: .leading)
      GeometryReader { g in
        Line(position: position, notch: notch).animation(dragging ? nil : settle, value: position).contentShape(.rect)
          .modifier(LevelDrag(width: g.size.width, jumps: true, position: { position }, set: set, isDragging: $dragging, inset: 6.5, ended: ended))
      }
      Text(value).font(.system(size: 12, weight: .medium).monospacedDigit()).lineLimit(1).fixedSize().frame(width: 90, alignment: .trailing)
    }.frame(height: 26)
  }
}

/// One cell of the sheet: what it is, and how it stands.
struct RowLabel: View {
  var title: String, value: String
  /// A menu opens in place, a page replaces the sheet. A switch has no mark.
  var mark: String?
  var isOn = false
  @State private var over = false
  @Environment(\.isEnabled) private var isEnabled
  @Environment(\.isFirstCell) private var isFirst
  var body: some View {
    VStack(alignment: .leading, spacing: 2) {
      Text(title).font(.system(size: 11)).lineLimit(1).opacity(isOn ? 0.8 : 1).quiet()
      HStack(spacing: 4) {
        Text(value).font(.system(size: 13, weight: .medium)).monospacedDigit().lineLimit(1).truncationMode(.tail)
        if let mark { Spacer(minLength: 0); Image(systemName: mark).font(.system(size: 9, weight: .semibold)).quiet() }
      }
    }
    .padding(.leading, isFirst ? Look.pad : 12).padding(.trailing, 10).frame(maxWidth: .infinity, alignment: .leading).frame(height: 48).opacity(isEnabled ? 1 : 0.45)
    .foregroundStyle(isOn ? Look.ground : Look.ink)
    .background(isOn ? AnyShapeStyle(Look.ink) : AnyShapeStyle(Look.ink.opacity(over && isEnabled ? 0.09 : 0)))
    .contentShape(.rect).onHover { over = $0 }
    .accessibilityElement(children: .ignore).accessibilityLabel(title).accessibilityValue(value)
  }
}
extension EnvironmentValues { @Entry var isFirstCell = false }
/// Hairlines between cells, none around the outside.
struct Ruled: ViewModifier {
  var i: Int
  var columns: Int
  @Environment(\.colorSchemeContrast) private var contrast
  func body(content: Content) -> some View {
    let c = Look.ink.opacity(contrast == .increased ? 0.6 : 0.12)
    content.environment(\.isFirstCell, i % columns == 0).overlay(alignment: .top) { c.frame(height: 1) }.overlay(alignment: .leading) { if i % columns != 0 { c.frame(width: 1) } }
  }
}
struct MenuRow<Items: View>: View {
  var title: String, value: String
  @ViewBuilder var items: () -> Items
  var body: some View {
    Menu(content: items) { RowLabel(title: title, value: value, mark: "chevron.up.chevron.down") }
      .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).accessibilityLabel(title).accessibilityValue(value)
  }
}
struct ActionRow: View {
  var title: String, value: String
  var opens = false
  var action: () -> Void
  var body: some View { Button(action: action) { RowLabel(title: title, value: value, mark: opens ? "chevron.right" : nil) }.buttonStyle(.plain) }
}
struct SwitchRow: View {
  var title: String
  var isOn: Bool
  /// Filled in while on. Not for what is on by nature.
  var isLoud = true
  var set: (Bool) -> Void
  var body: some View {
    Button { set(!isOn) } label: { RowLabel(title: title, value: isOn ? "On" : "Off", isOn: isOn && isLoud) }.buttonStyle(.plain)
      .accessibilityRepresentation { Toggle(title, isOn: Binding(get: { isOn }, set: { set($0) })) }
  }
}
/// A menu entry with a tick beside the one in use.
struct Pick: View {
  var title: String, isOn: Bool
  var action: () -> Void
  init(_ title: String, _ isOn: Bool, action: @escaping () -> Void) { self.title = title; self.isOn = isOn; self.action = action }
  var body: some View { Toggle(title, isOn: Binding(get: { isOn }, set: { _ in action() })) }
}
struct Rule: View {
  @Environment(\.colorSchemeContrast) private var contrast
  var body: some View { Rectangle().fill(.primary.opacity(contrast == .increased ? 0.6 : 0.12)).frame(height: 1) }
}
