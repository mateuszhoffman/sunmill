import AppKit
import SwiftUI

/// The first click always counts, even when another app is in front.
private final class FirstClick<Content: View>: NSHostingView<Content> { override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true } }

/// Glass with a soft shadow of its own. The system's window shadow traces the square window instead of the rounded glass.
final class FloatingGlass<Content: View>: NSView {
  static var margin: CGFloat { 36 }
  let host: NSHostingView<Content>
  private let shade = NSView(), radius: CGFloat
  init(_ content: Content, radius: CGFloat) {
    host = FirstClick(rootView: content); self.radius = radius
    super.init(frame: .zero)
    host.sizingOptions = [.intrinsicContentSize]
    let glass = NSGlassEffectView(); glass.style = .regular; glass.cornerRadius = radius; glass.contentView = host
    shade.wantsLayer = true; addSubview(shade); addSubview(glass)
    self.glass = glass
  }
  required init?(coder: NSCoder) { nil }
  private var glass: NSView!
  /// The glass itself, in this view's coordinates.
  var body: NSRect { bounds.insetBy(dx: Self.margin, dy: Self.margin) }

  override func layout() {
    super.layout()
    glass.frame = body; shade.frame = bounds
    guard let l = shade.layer, body.width > 0 else { return }
    let shape = CGPath(roundedRect: body, cornerWidth: radius, cornerHeight: radius, transform: nil)
    l.shadowPath = shape; l.shadowColor = .black; l.shadowOpacity = 0.26; l.shadowRadius = 14; l.shadowOffset = CGSize(width: 0, height: -7)
    // Only outside the glass, so the shadow never dirties what the glass shows.
    let hole = CAShapeLayer(), p = CGMutablePath(); p.addRect(bounds); p.addPath(shape); hole.path = p; hole.fillRule = .evenOdd; l.mask = hole
  }

  /// Places the window so the glass, not the shadow around it, lands on this rectangle.
  static func frame(for glass: NSRect) -> NSRect { glass.insetBy(dx: -margin, dy: -margin) }
}
