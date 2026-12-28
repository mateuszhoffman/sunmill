import Foundation

public extension PanelFacts {
  var inches: Double { (widthMM * widthMM + heightMM * heightMM).squareRoot() / 25.4 }
  /// "32-inch 4K", the way a person would say it.
  var plainName: String {
    let long = max(nativeWidth, nativeHeight), short = min(nativeWidth, nativeHeight)
    let kind = switch (long, short) {
    case (3840, 2160): "4K"
    case (5120, 2880): "5K"
    case (6016, 3384), (6144, 3456): "6K"
    case (7680, 4320): "8K"
    case (2560, 1440): "1440p"
    case (1920, 1080): "1080p"
    default: Double(long) / Double(max(short, 1)) > 2.9 ? "strip" : Double(long) / Double(max(short, 1)) > 2 ? "ultrawide" : "\(long) × \(short)"
    }
    return "\(Int(inches.rounded()))-inch \(kind)"
  }
}

/// What would suit a display, judged from its real size and pixels.
public enum Advisor {
  /// How tall 13-point text should be. Desk monitors are read from about 65 cm; a television from across the room.
  static func comfortableText(_ p: PanelFacts) -> Double { p.inches >= 50 ? p.inches * 0.15 : p.inches >= 40 ? 3.5 : p.inches < 18 ? 2.6 : 3.0 }

  /// The size to start with. Clean pixels and full speed count for more than hitting the exact text height.
  public static func suggested(_ all: [SizeChoice], panel: PanelFacts) -> SizeChoice? {
    guard all.count > 1 else { return nil }
    let want = comfortableText(panel)
    func cost(_ c: SizeChoice) -> Double {
      var x = abs(log(c.textMM / want))
      switch c.text { case .exact, .even: break; case .resampled: x += 0.06; case .stretched: x += 0.4 }
      if c.losesRefresh { x += 0.4 }
      if c.spec.viaVirtual { x += 0.3 }
      return x
    }
    return all.min { cost($0) < cost($1) }
  }

  public enum Problem: Equatable, Sendable { case slow(now: Int, best: Int), blurry }
  /// Only things that are plainly worse than they need to be. A size someone may simply like is not a problem.
  public static func problem(size: SizeSpec, modes: [SizeSpec], choices: [SizeChoice], panel: PanelFacts) -> Problem? {
    let best = modes.filter { $0.width == size.width && $0.height == size.height && $0.pixelWidth == size.pixelWidth }.map(\.refresh).max() ?? 0
    if size.refresh > 0, best > size.refresh + 5 { return .slow(now: Int(size.refresh.rounded()), best: Int(best.rounded())) }
    if size.pixelWidth < panel.nativeWidth, choices.contains(where: { $0.text != .stretched && abs(log(Double($0.spec.width) / Double(size.width))) < 0.35 }) { return .blurry }
    return nil
  }
}
