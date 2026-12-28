import CoreGraphics

/// Which bars go where: the audience's belong to the picture it sees, which may be a held one. The owner always sees the live screen.
public enum SharedCovers {
  public static func shown(live: [CGRect], held: [CGRect]?, guards: Bool) -> (audience: [CGRect], owner: [CGRect]) { guards ? (held ?? live, live) : ([], []) }
}

/// Where a private detail sits on a screen, as parts of its width and height counted from the top left.
/// Text recognition and layers both count from the bottom, so every flip happens here.
public enum CoverBox {
  public static func fromRecognition(_ b: CGRect) -> CGRect { CGRect(x: b.minX, y: 1 - b.maxY, width: b.width, height: b.height) }
  public static func inLayer(_ b: CGRect, _ size: CGSize) -> CGRect { inFlippedView(CGRect(x: b.minX, y: 1 - b.maxY, width: b.width, height: b.height), size) }
  public static func inFlippedView(_ b: CGRect, _ size: CGSize) -> CGRect { CGRect(x: b.minX * size.width, y: b.minY * size.height, width: b.width * size.width, height: b.height * size.height) }
}
