import Foundation

/// Turns typed words into a request. The command line, the console in Settings and sunmill:// links all speak this.
public enum Command {
  public static let help = """
  sunmill: your desk from the command line

    sunmill status                      what every display is doing
    sunmill light <-100…100>            the whole desk (below 0 is software dimming)
    sunmill light <display> <n>         one display, by name
    sunmill group <name> <n>            a group of displays
    sunmill set <display> <what> <n>    contrast, sharpness, red, green, blue, volume, input, preset
                                          (the monitor), warmth, midtones, tone (this Mac, -100…100),
                                          corners (points)
    sunmill scene [name]                recall a scene, or list them
    sunmill save <name>                 save the desk as a scene
    sunmill size <display> <width>      try a size; it goes back by itself unless kept
    sunmill refresh <display> <hz>      try a refresh rate, the same way
    sunmill rotate <display> <0-270>    turn a picture, the same way
    sunmill hdr <display> on|off        switch HDR, the same way
    sunmill keep | back                 answer the question above
    sunmill main <display>              where the menu bar and new windows go
    sunmill mirror <display> <source>   repeat one display on another; "off" ends it
    sunmill off <display> | on          switch a display off without unplugging it
    sunmill black <display> on|off      a black screen that stays connected
    sunmill window <display>            show a display in a window of its own
    sunmill share [hold|live|off]       a screen of its own to share in a meeting
    sunmill dark on|off                 Dark Mode
    sunmill night on|off                Night Shift
    sunmill awake on|off                keep the Mac awake
    sunmill clean                       every screen black, keyboard off; ⌘ five times ends it
    sunmill rescue                      every screen on and visible, even if Sunmill has crashed
    sunmill mcp                         let an AI assistant use these commands
  """

  public static func parse(_ a: [String]) -> Request? {
    guard let first = a.first?.lowercased() else { return nil }
    let rest = Array(a.dropFirst()), words = rest.joined(separator: " "), last = rest.last.flatMap(Double.init).flatMap { Request.isUsable($0) ? $0 : nil }
    let named = rest.dropLast().joined(separator: " ")
    func switched(_ v: Request.Verb) -> Request? {
      guard let l = rest.last?.lowercased(), l == "on" || l == "off" else { return nil }
      return Request(v, target: named.isEmpty ? nil : named, value: l == "on" ? 1 : 0)
    }
    func numbered(_ v: Request.Verb) -> Request? { last != nil && !named.isEmpty ? Request(v, target: named, value: last) : nil }
    switch first {
    case "status": return Request(.status)
    case "light": return last == nil ? nil : Request(.light, target: named.isEmpty ? nil : named, value: last)
    case "scene", "scenes": return words.isEmpty ? Request(.scenes) : Request(.scene, target: words)
    case "save": return words.isEmpty ? nil : Request(.saveScene, target: words)
    case "size": return numbered(.size)
    case "refresh": return numbered(.refresh)
    case "rotate": return numbered(.rotate)
    case "group": return numbered(.group)
    case "set":
      guard rest.count >= 3, let v = last else { return nil }
      return Request(.set, target: rest.dropLast(2).joined(separator: " "), value: v, key: rest[rest.count - 2].lowercased())
    case "main": return words.isEmpty ? nil : Request(.main, target: words)
    case "off": return words.isEmpty ? nil : Request(.off, target: words)
    case "on": return Request(.on, target: words.isEmpty ? nil : words)
    case "mirror": return rest.count < 2 ? nil : Request(.mirror, target: named, key: rest.last)
    case "black": return named.isEmpty ? nil : switched(.black)
    case "hdr": return named.isEmpty ? nil : switched(.hdr)
    case "dark": return named.isEmpty ? switched(.dark) : nil
    case "night": return named.isEmpty ? switched(.night) : nil
    case "awake": return named.isEmpty ? switched(.awake) : nil
    case "window": return words.isEmpty ? nil : Request(.copy, target: words)
    case "share": return Request(.share, target: rest.first)
    case "keep": return Request(.keep)
    case "back": return Request(.putBack)
    case "clean": return words.isEmpty ? Request(.clean) : nil
    case "rescue": return Request(.rescue)
    default: return nil
    }
  }

  /// sunmill://light/Dell/70. A web page can open a link, so it may not hide a screen, answer "Keep this?" for its owner, or touch what an audience sees.
  public static func parse(link: URL) -> Request? {
    guard link.scheme?.lowercased() == "sunmill" else { return nil }
    let words = ([link.host(percentEncoded: false)] + link.pathComponents.filter { $0 != "/" }).compactMap { $0 }.filter { !$0.isEmpty }
    guard let r = parse(words), [.status, .light, .group, .scene, .scenes, .size, .refresh, .dark, .night, .awake, .copy].contains(r.verb) else { return nil }
    if r.verb == .light || r.verb == .group, let v = r.value, v < 10 { return nil }
    return r
  }
}
