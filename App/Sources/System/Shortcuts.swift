import AppKit
import Carbon.HIToolbox

enum ShortcutAction: Hashable {
  case panel, brighter, darker, rescue, share, hold, black, dark, night, awake, sleep, clean, scene(Int)
  static let desk: [ShortcutAction] = [.panel, .brighter, .darker, .rescue, .share, .hold, .black], mac: [ShortcutAction] = [.dark, .night, .awake, .sleep, .clean]
  static let all: [ShortcutAction] = desk + mac + (1...9).map { .scene($0) }
  var key: String { switch self { case .panel: "panel"; case .brighter: "brighter"; case .darker: "darker"; case .rescue: "rescue"; case .share: "share"; case .hold: "hold"; case .black: "black"; case .dark: "dark"; case .night: "night"; case .awake: "awake"; case .sleep: "sleep"; case .clean: "clean"; case .scene(let n): "scene\(n)" } }
  var title: String {
    switch self {
    case .panel: "Open Sunmill"; case .brighter: "Whole desk brighter"; case .darker: "Whole desk darker"
    case .rescue: "Bring every screen back"; case .share: "Share a screen"; case .hold: "Hold the shared picture"; case .black: "Black out all but the main display"
    case .dark: "Dark Mode"; case .night: "Night Shift"; case .awake: "Keep awake"; case .sleep: "Sleep displays"; case .clean: "Cleaning Mode"; case .scene(let n): "Scene \(n)"
    }
  }
}

struct Shortcut: Codable, Hashable {
  var code: UInt32
  var flags: UInt32
  static let base = UInt32(controlKey | optionKey | cmdKey)
  static var defaults: [ShortcutAction: Shortcut?] {
    var d: [ShortcutAction: Shortcut?] = [
      .panel: Shortcut(code: UInt32(kVK_ANSI_L), flags: base), .brighter: Shortcut(code: UInt32(kVK_UpArrow), flags: base),
      .darker: Shortcut(code: UInt32(kVK_DownArrow), flags: base), .rescue: Shortcut(code: UInt32(kVK_ANSI_R), flags: base),
      .share: Shortcut(code: UInt32(kVK_ANSI_P), flags: base), .hold: Shortcut(code: UInt32(kVK_ANSI_H), flags: base)]
    let digits = [kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5, kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9]
    for (i, k) in digits.enumerated() { d[.scene(i + 1)] = Shortcut(code: UInt32(k), flags: base) }
    return d
  }
  init(code: UInt32, flags: UInt32) { self.code = code; self.flags = flags }
  /// Nil unless at least one of ⌘ ⌥ ⌃ is held, so plain typing is never captured.
  init?(_ e: NSEvent) {
    var f: UInt32 = 0; let m = e.modifierFlags
    if m.contains(.command) { f |= UInt32(cmdKey) }; if m.contains(.option) { f |= UInt32(optionKey) }
    if m.contains(.control) { f |= UInt32(controlKey) }
    guard f != 0 else { return nil }
    if m.contains(.shift) { f |= UInt32(shiftKey) }
    code = UInt32(e.keyCode); flags = f
  }
  var label: String {
    var s = ""
    if flags & UInt32(controlKey) != 0 { s += "⌃" }; if flags & UInt32(optionKey) != 0 { s += "⌥" }
    if flags & UInt32(shiftKey) != 0 { s += "⇧" }; if flags & UInt32(cmdKey) != 0 { s += "⌘" }
    return s + Self.name(code)
  }
  private static func name(_ c: UInt32) -> String {
    let fixed = [kVK_UpArrow: "↑", kVK_DownArrow: "↓", kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_Return: "↩", kVK_Space: "Space", kVK_Escape: "⎋", kVK_Delete: "⌫", kVK_Tab: "⇥"]
    if let f = fixed[Int(c)] { return f }
    guard let src = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(), let p = TISGetInputSourceProperty(src, kTISPropertyUnicodeKeyLayoutData) else { return "?" }
    let data = Unmanaged<CFData>.fromOpaque(p).takeUnretainedValue() as Data
    var dead: UInt32 = 0, n = 0, out = [UniChar](repeating: 0, count: 4)
    data.withUnsafeBytes { _ = UCKeyTranslate($0.bindMemory(to: UCKeyboardLayout.self).baseAddress, UInt16(c), UInt16(kUCKeyActionDisplay), 0, UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysMask), &dead, 4, &n, &out) }
    return String(utf16CodeUnits: out, count: n).uppercased()
  }
}

/// System-wide shortcuts. Needs no permission.
final class ShortcutCenter {
  private var refs: [EventHotKeyRef] = [], actions: [UInt32: ShortcutAction] = [:]
  private let prefs: Preferences, fire: (ShortcutAction) -> Void
  /// Shortcuts another app already owns.
  private(set) static var taken: Set<ShortcutAction> = []

  init(prefs: Preferences, fire: @escaping (ShortcutAction) -> Void) {
    self.prefs = prefs; self.fire = fire
    var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
    InstallEventHandler(GetApplicationEventTarget(), { _, e, me in
      var id = EventHotKeyID()
      GetEventParameter(e, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
      let center = Unmanaged<ShortcutCenter>.fromOpaque(me!).takeUnretainedValue(), n = id.id
      MainActor.assumeIsolated { if let a = center.actions[n] { center.fire(a) } }
      return noErr
    }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), nil)
    register(); prefs.changed = { [weak self] in self?.register() }
  }
  private func register() {
    refs.forEach { UnregisterEventHotKey($0) }; refs = []; actions = [:]; Self.taken = []
    for (i, a) in ShortcutAction.all.enumerated() {
      guard let s = prefs.shortcuts[a] ?? nil else { continue }
      var r: EventHotKeyRef?
      let e = RegisterEventHotKey(s.code, s.flags, EventHotKeyID(signature: 0x4C57_454C, id: UInt32(i)), GetApplicationEventTarget(), 0, &r)
      if e == noErr, let r { refs.append(r); actions[UInt32(i)] = a } else { Self.taken.insert(a) }
    }
  }
}
