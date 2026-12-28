import Foundation

/// What macOS says a display is, in the terms the size ladder needs.
public struct PanelFacts: Hashable, Sendable {
  public var nativeWidth: Int, nativeHeight: Int
  public var widthMM: Double, heightMM: Double
  public var maxRefresh: Double
  /// Widest picture this Mac can send the panel directly, when the graphics driver reports it.
  public var directLimit: Int?
  public init(nativeWidth: Int, nativeHeight: Int, widthMM: Double, heightMM: Double, maxRefresh: Double, directLimit: Int? = nil) {
    self.nativeWidth = nativeWidth; self.nativeHeight = nativeHeight; self.maxRefresh = maxRefresh; self.directLimit = directLimit
    (self.widthMM, self.heightMM) = Self.plausible(widthMM, heightMM, nativeWidth, nativeHeight)
  }
  /// Some displays report a size that does not fit their shape (the Xeneon Edge claims to be twice as tall as it is).
  /// The width is kept and the height follows the pixels.
  static func plausible(_ w: Double, _ h: Double, _ pw: Int, _ ph: Int) -> (Double, Double) {
    guard pw > 0, ph > 0 else { return (600, 340) }
    let shape = Double(ph) / Double(pw)
    guard w > 50 else { let guess = Double(pw) / 109 * 25.4; return (guess, guess * shape) }
    return abs(h / w - shape) / shape > 0.08 ? (w, w * shape) : (w, h)
  }
}

public struct SizeChoice: Hashable, Identifiable, Sendable {
  public enum Text: Hashable, Sendable {
    /// One drawn pixel per panel pixel.
    case exact
    /// Drawn at exactly double, then halved: even edges everywhere.
    case even
    /// Drawn larger and squeezed by an uneven amount: slightly soft.
    case resampled
    /// Drawn smaller than the panel and stretched.
    case stretched
  }
  public var spec: SizeSpec
  public var text: Text
  /// Pixels drawn per frame against the panel's own count.
  public var drawing: Double
  /// Height of standard 13-point text on this panel, in millimetres.
  public var textMM: Double
  public var losesRefresh: Bool
  public var id: Int { spec.width * 2 + (spec.isSharp ? 1 : 0) }
}

public enum SizeLadder {
  /// The sizes worth offering, largest text first. One entry per size, each at its best refresh rate.
  public static func choices(modes: [SizeSpec], panel: PanelFacts, canMirror: Bool, current: SizeSpec?, own: [Int] = []) -> [SizeChoice] {
    let shape = Double(panel.nativeWidth) / Double(max(panel.nativeHeight, 1))
    let fits = modes.filter { abs(Double($0.width) / Double(max($0.height, 1)) - shape) / shape < 0.012 }
    var best: [Int: SizeSpec] = [:]
    for m in fits {
      if let b = best[m.width], (b.isSharp ? 1 : 0, b.refresh) >= (m.isSharp ? 1 : 0, m.refresh) { continue }
      best[m.width] = m
    }
    // Blurry sizes are left out unless they are the panel's own pixels or already in use.
    var list = best.values.filter { $0.isSharp || $0.pixelWidth == panel.nativeWidth }
    if canMirror {
      for w in mirrorWidths(panel) + own {
        let h = Int((Double(w) / shape).rounded()) / 2 * 2
        if let have = best[w], have.isSharp { continue }
        list.removeAll { $0.width == w }
        list.append(SizeSpec(width: w, height: h, pixelWidth: w * 2, pixelHeight: h * 2, refresh: panel.maxRefresh, viaVirtual: true))
      }
    }
    // Below about 40 % of the panel, nothing fits on screen any more.
    list = list.filter { $0.width >= Int(Double(panel.nativeWidth) * 0.4) && $0.width >= 960 || own.contains($0.width) }
    if let current, !list.contains(where: { $0.width == current.width && $0.isSharp == current.isSharp }) { list.append(current) }
    return thin(list.sorted { $0.width < $1.width }, keep: current, panel: panel, own: own).map { describe($0, panel: panel) }
  }

  /// Sizes only a mirrored virtual screen can give: full size, and for low-density panels the steps macOS leaves out.
  static func mirrorWidths(_ p: PanelFacts) -> [Int] {
    [1.0, 0.9375, 0.75, 0.625, 0.5].map { Int((Double(p.nativeWidth) * $0).rounded()) / 8 * 8 }.filter { $0 * 2 <= 8192 }
  }

  /// Neighbours closer than 5 % look the same, so only one stays. The size in use and its sharper twin are both kept.
  static func thin(_ s: [SizeSpec], keep: SizeSpec?, panel: PanelFacts, own: [Int] = []) -> [SizeSpec] {
    func weight(_ x: SizeSpec) -> Int {
      if let keep, keep.width == x.width { return 4 }
      if x.pixelWidth == panel.nativeWidth || x.pixelWidth == panel.nativeWidth * 2 { return 3 }
      return x.viaVirtual ? 1 : 2
    }
    var out: [SizeSpec] = []
    for x in s {
      if let last = out.last, !own.contains(x.width), !own.contains(last.width), x.width != last.width, Double(x.width) / Double(last.width) < 1.05 {
        if weight(x) > weight(last) { out[out.count - 1] = x }
      } else { out.append(x) }
    }
    return out
  }

  public static func describe(_ s: SizeSpec, panel: PanelFacts) -> SizeChoice {
    let r = Double(s.pixelWidth) / Double(max(panel.nativeWidth, 1))
    let text: SizeChoice.Text = abs(r - 1) < 0.002 ? .exact : abs(r - 2) < 0.002 ? .even : r > 1 ? .resampled : .stretched
    return SizeChoice(spec: s, text: text,
                      drawing: Double(s.pixelWidth * s.pixelHeight) / Double(max(panel.nativeWidth * panel.nativeHeight, 1)),
                      textMM: 13 * panel.widthMM / Double(s.width),
                      losesRefresh: s.refresh > 0 && s.refresh < panel.maxRefresh - 1)
  }
}
