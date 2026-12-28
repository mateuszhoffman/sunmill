import AppKit
import SunmillCore
import SwiftUI

/// The whole visual language in one place: dark wells, and light that fills them.
/// The brightest thing in Sunmill is always a picture of a screen.
nonisolated enum Look {
  static let bezel = Color(red: 0.035, green: 0.035, blue: 0.04)
  static let well = Color(red: 0.115, green: 0.115, blue: 0.125)
  static let light = Color(red: 0.985, green: 0.975, blue: 0.945)
  static let dimLight = Color(red: 0.60, green: 0.59, blue: 0.565)
  static let onLight = Color(red: 0.07, green: 0.07, blue: 0.08)
  static let onWell = Color(red: 0.93, green: 0.93, blue: 0.92)
  static let sound = Color(red: 0.36, green: 0.36, blue: 0.385)
  /// Text and filled controls. Plain colors, so nothing behind the glass can thin them out.
  static let ink = pair(0.09, 0.96), ground = pair(0.90, 0.13)
  private static func pair(_ light: CGFloat, _ dark: CGFloat) -> Color {
    Color(nsColor: NSColor(name: nil) { NSColor(white: $0.bestMatch(from: [.aqua, .darkAqua, .accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua]).map { $0 == .darkAqua || $0 == .accessibilityHighContrastDarkAqua } == true ? dark : light, alpha: 1) })
  }
  /// Filled levels: daylight on a dark menu, graphite on a light one. Always the strongest thing next to the words.
  static let fill = pair(0.15, 0.97), onFill = pair(0.98, 0.10), dimFill = pair(0.42, 0.62)
  /// One display's own brightness, a step quieter than the slider for all of them.
  static let part = pair(0.23, 0.90)
  static let pad: CGFloat = 18
  /// The bottom of a fader, dark in both appearances, and the shelf that holds one display's controls.
  static let deep = pair(0.40, 0.045), shelf = ink.opacity(0.07)
  /// Every word in the menu starts this far in, behind a column of symbols.
  static let gutter: CGFloat = 30
  static let width: CGFloat = 372

  static func number(_ size: CGFloat) -> Font { .system(size: size, weight: .semibold).monospacedDigit() }
  /// "88", or "−40" when dimmed in software.
  static func level(_ l: Double) -> String { let n = Int((l * 100).rounded()); return n < 0 ? "\u{2212}\(-n)" : "\(n)" }
  static func spoken(_ l: Double) -> String { l < 0 ? "\(Int((-l * 100).rounded())) percent below the lowest backlight" : "\(Int((l * 100).rounded())) percent" }
}

extension EnvironmentValues {
  /// How a value moves when something other than the hand moved it.
  @Entry var showsFocus = true
  @Entry var settle: Animation? = .spring(duration: 0.32, bounce: 0.0)
}

/// Text that always reads against glass: near-full contrast, one step quieter than primary.
extension View {
  func quiet() -> some View { modifier(Quiet()) }
  func ring(_ on: Bool, radius: CGFloat, gap: CGFloat = 3) -> some View {
    modifier(FocusRing(on: on, radius: radius, gap: gap))
  }
  /// The surface under every floating window: glass at the edge, calm behind the words.
  func surface(_ radius: CGFloat) -> some View {
    #if DEBUG
    modifier(Surface(radius: radius)).transformEnvironment(\.self) { Shots.accessibility(&$0) }
    #else
    modifier(Surface(radius: radius))
    #endif
  }
}
extension View {
  /// A real slider for VoiceOver and Voice Control, whatever is drawn.
  func spokenSlider(_ label: String, _ value: Double, in range: ClosedRange<Double> = 0...1, step: Double = 1 / 16, says: String, set: @escaping @MainActor @Sendable (Double) -> Void) -> some View {
    accessibilityRepresentation { Slider(value: Binding(get: { value }, set: set), in: range, step: step) { Text(label) }.accessibilityValue(says) }
  }
}
/// Shown once the keyboard is in use, like the rest of macOS.
private struct FocusRing: ViewModifier {
  var on: Bool, radius: CGFloat, gap: CGFloat
  @Environment(\.showsFocus) var shows
  func body(content: Content) -> some View {
    content.overlay { RoundedRectangle(cornerRadius: radius + gap, style: .continuous).inset(by: -gap).strokeBorder(Color.accentColor, lineWidth: 2.5).opacity(on && shows ? 1 : 0).allowsHitTesting(false) }
  }
}
private struct Surface: ViewModifier {
  var radius: CGFloat
  @Environment(\.accessibilityReduceTransparency) private var solid
  @Environment(\.colorSchemeContrast) private var contrast
  func body(content: Content) -> some View {
    content.foregroundStyle(Look.ink).background(Look.ground.opacity(solid ? 1 : contrast == .increased ? 0.96 : 0.76))
      .clipShape(.rect(cornerRadius: radius, style: .continuous))
      .overlay { if contrast == .increased { RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Look.ink, lineWidth: 1) } }
  }
}
private struct Quiet: ViewModifier {
  @Environment(\.colorSchemeContrast) var contrast
  func body(content: Content) -> some View { content.foregroundStyle(.primary.opacity(contrast == .increased ? 1 : 0.76)) }
}

/// A dark well that fills with light from the left. Whatever is written on it flips as the light passes over.
struct Well<Label: View>: View, Animatable {
  var position: Double
  var fill: Color = Look.light
  var notch: Double?
  var radius: CGFloat
  @ViewBuilder var label: () -> Label
  @Environment(\.colorSchemeContrast) private var contrast

  var animatableData: Double { get { position } set { position = newValue } }

  var body: some View {
    GeometryReader { g in
      let w = g.size.width * min(max(position, 0), 1)
      ZStack(alignment: .leading) {
        Look.well
        label().foregroundStyle(Look.onWell).frame(width: g.size.width, height: g.size.height)
        ZStack(alignment: .leading) {
          fill
          label().foregroundStyle(fill == Look.sound ? Look.onWell : Look.onLight).frame(width: g.size.width, height: g.size.height)
        }
        // Clipped, not masked: a clip is a plain layer the GPU can move, a mask is redrawn in software at every step.
        .frame(width: g.size.width, height: g.size.height)
        .frame(width: w, height: g.size.height, alignment: .leading).clipped()
        if let notch {
          // Where the backlight ends and software begins.
          Rectangle().fill(notch < position ? Look.onLight.opacity(0.45) : Look.onWell.opacity(0.55))
            .frame(width: 1.5, height: min(7, g.size.height * 0.16)).offset(x: g.size.width * notch).frame(maxHeight: .infinity, alignment: .bottom)
        }
      }
    }
    .clipShape(.rect(cornerRadius: radius, style: .continuous))
    .overlay { RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Look.ink.opacity(contrast == .increased ? 1 : 0.14), lineWidth: 1) }
  }
}

/// A level: a quiet track that fills from the left. Words on it change color as the edge passes over them.
struct Level<Label: View>: View, Animatable {
  var position: Double
  var fill = Look.fill
  var notch: Double?
  var radius: CGFloat
  @ViewBuilder var label: () -> Label
  @Environment(\.colorSchemeContrast) private var contrast
  var animatableData: Double { get { position } set { position = newValue } }
  var body: some View {
    GeometryReader { g in
      let w = g.size.width * min(max(position, 0), 1)
      ZStack(alignment: .leading) {
        Look.ink.opacity(0.11)
        label().foregroundStyle(Look.ink).frame(width: g.size.width, height: g.size.height)
        ZStack(alignment: .leading) { fill; label().foregroundStyle(Look.onFill).frame(width: g.size.width, height: g.size.height) }
          .frame(width: g.size.width, height: g.size.height).frame(width: w, height: g.size.height, alignment: .leading).clipped()
        // Where the backlight ends and software begins.
        if let notch { Rectangle().fill((notch < position ? Look.onFill : Look.ink).opacity(0.5)).frame(width: 1.5, height: min(6, g.size.height * 0.2)).offset(x: g.size.width * notch).frame(maxHeight: .infinity, alignment: .bottom) }
      }
    }
    .clipShape(.rect(cornerRadius: radius, style: .continuous))
    .overlay { if contrast == .increased { RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Look.ink, lineWidth: 1) } }
  }
}
/// The slim kind: a line with a handle, for everything that is not brightness.
struct Line: View, Animatable {
  var position: Double
  var notch: Double?
  @Environment(\.colorSchemeContrast) private var contrast
  var animatableData: Double { get { position } set { position = newValue } }
  var body: some View {
    GeometryReader { g in
      let knob: CGFloat = 13, x = (g.size.width - knob) * min(max(position, 0), 1)
      // A level with a middle fills from the middle.
      let from = notch.map { knob / 2 + (g.size.width - knob) * $0 } ?? 0, to = x + knob / 2
      ZStack(alignment: .leading) {
        Capsule().fill(Look.ink.opacity(contrast == .increased ? 0.45 : 0.18)).frame(height: 4)
        Capsule().fill(Look.ink.opacity(0.8)).frame(width: abs(to - from), height: 4).offset(x: min(from, to))
        Circle().fill(Look.fill).frame(width: knob, height: knob).overlay(Circle().strokeBorder(Look.ground, lineWidth: 1.5).padding(-1.5)).offset(x: x)
      }.frame(maxHeight: .infinity)
    }
  }
}

/// Dragging sideways on anything that holds a level.
struct LevelDrag: ViewModifier {
  var width: CGFloat
  /// Bars jump to the finger. Faces move with it, so touching a screen never makes it leap.
  var jumps: Bool
  var position: () -> Double
  var set: (Double) -> Void
  var tapped: () -> Void = {}
  @Binding var isDragging: Bool
  /// Half the handle, on sliders that have one.
  var inset: CGFloat = 0
  var ended: () -> Void = {}
  @State private var start: Double?

  func body(content: Content) -> some View {
    content.gesture(DragGesture(minimumDistance: 0)
      .onChanged { g in
        if start == nil {
          tapped()
          // From where the finger is, not from the value before it: that one has not been redrawn yet.
          let at = min(max((g.startLocation.x - inset) / max(width - 2 * inset, 1), 0), 1)
          if jumps { set(at) }
          start = jumps ? at : position()
        }
        guard abs(g.translation.width) > 2 || isDragging else { return }
        if !isDragging { isDragging = true }
        set(min(max(start! + g.translation.width / (jumps ? max(width - 2 * inset, 1) : max(width, 170)), 0), 1))
      }
      .onEnded { _ in start = nil; isDragging = false; ended() })
  }
}

/// A light tap in the trackpad when a level crosses the end of the backlight.
enum Haptic { static func edge() { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) } }

/// Runs a closure every time an observed value changes. No polling.
@MainActor func whenever<T: Equatable>(_ read: @escaping @MainActor () -> T, _ change: @escaping @MainActor (T) -> Void) {
  let old = withObservationTracking { read() } onChange: { Task { @MainActor in let new = read(); change(new); whenever(read, change) } }
  _ = old
}

/// The menu bar mark: three faders at different heights, as on the console.
enum Glyph {
  static func menuBar() -> NSImage {
    let i = NSImage(size: NSSize(width: 20, height: 18), flipped: false) { _ in
      NSColor.black.set()
      for (x, level) in [(CGFloat(1.6), CGFloat(10.5)), (7.7, 4.6), (13.8, 7.6)] {
        let r = NSRect(x: x, y: 2.6, width: 4.6, height: 12.8), well = NSBezierPath(roundedRect: r, xRadius: 1.5, yRadius: 1.5)
        well.lineWidth = 1.2; well.stroke()
        NSGraphicsContext.saveGraphicsState(); well.addClip(); NSRect(x: r.minX, y: r.minY, width: r.width, height: level).fill(); NSGraphicsContext.restoreGraphicsState()
      }
      return true
    }
    i.isTemplate = true; i.accessibilityDescription = "Sunmill"
    return i
  }
}
