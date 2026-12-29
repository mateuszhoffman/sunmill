#if DEBUG
import AppKit
import SunmillCore
import SunmillDesk
import SunmillHardware
import SwiftUI

/// Stages the real windows for screenshots, over a chosen backdrop and with invented desks. Debug builds only.
/// Sunmill.app/Contents/MacOS/Sunmill -stage panel -fixture two -backdrop bright -appearance dark
enum Shots {
  private static func arg(_ k: String) -> String? { UserDefaults.standard.string(forKey: k) }
  static var isActive: Bool { arg("stage") != nil }

  static func fixture() -> FakeHardware? {
    typealias F = FakeHardware
    let laptop = { (x: Int, y: Int, main: Bool) in F.monitor(1, "Built-in Display", native: (3024, 1964), mm: (302, 196), at: (x, y), looksLike: nil, hz: 120, output: 0, port: "builtin", serial: 1, main: main, builtin: true) }
    let wide = F.monitor(2, "Dell U3225QE", native: (3840, 2160), mm: (699, 390), at: (0, 0), looksLike: 3360, hz: 120, output: 1, serial: 22, main: true)
    switch arg("fixture") {
    case "one": return F([laptop(0, 0, true)])
    case "single": return F([wide])
    case "two": var wide = wide, slow = wide.size; slow.refresh = 60; wide.modes.append(slow); let f = F([wide, F.monitor(3, "Xeneon Edge", native: (2560, 720), mm: (337, 95), at: (400, 1890), hz: 60, output: 2, serial: 33)]); f.modesOfColor = [ColorMode(id: 0, name: "RGB, full range, 10-bit", isCurrent: true), ColorMode(id: 1, name: "YCbCr 4:4:4, limited range, 8-bit", isCurrent: false)]; return f
    case "slow": var d = wide; var fast = d.size; fast.refresh = 144; d.modes.append(fast); return F([d])
    case "twins": return F([F.monitor(2, "LG UltraFine", native: (3840, 2160), mm: (600, 340), at: (0, 0), looksLike: 2560, output: 1, serial: 0, main: true), F.monitor(3, "LG UltraFine", native: (3840, 2160), mm: (600, 340), at: (2560, 0), looksLike: 2560, output: 2, serial: 0)])
    case "six": return F([
      F.monitor(2, "Studio Display", native: (5120, 2880), mm: (597, 336), at: (0, 0), looksLike: 2560, output: 1, serial: 2, main: true),
      F.monitor(3, "LG UltraFine Left", native: (3840, 2160), mm: (600, 340), at: (-2560, 0), looksLike: 2560, output: 2, serial: 3),
      F.monitor(4, "LG UltraFine Right", native: (3840, 2160), mm: (600, 340), at: (2560, 0), looksLike: 2560, output: 3, serial: 4),
      F.monitor(5, "Portrait Reader", native: (1440, 2560), mm: (336, 597), at: (5120, -600), output: 4, serial: 5),
      F.monitor(6, "Xeneon Edge", native: (2560, 720), mm: (337, 95), at: (0, 1440), output: 5, serial: 6),
      laptop(2560, 1440, false)])
    default: return nil
    }
  }

  /// -access contrast,solid,still: how the panel looks with those system settings on, without touching the settings.
  static func accessibility(_ e: inout EnvironmentValues) {
    let on = (arg("access") ?? "").split(separator: ",")
    if on.contains("contrast") { e._colorSchemeContrast = .increased }
    if on.contains("solid") { e._accessibilityReduceTransparency = true }
    if on.contains("still") { e._accessibilityReduceMotion = true }
  }

  private static func page(_ name: String, _ e: DeskEngine) -> SettingsPage { Int(name).flatMap { e.screens.indices.contains($0) ? .display(e.screens[$0].id) : nil } ?? SettingsPage(name: name) ?? .general }
  private static var backdrop: NSWindow?

  static func run(_ app: SunmillApp) async {
    let e = app.engine
    if let a = arg("appearance") {
      let names: [String: NSAppearance.Name] = ["dark": .darkAqua, "light": .aqua, "dark-contrast": .accessibilityHighContrastDarkAqua, "light-contrast": .accessibilityHighContrastAqua]
      NSApp.appearance = names[a].flatMap(NSAppearance.init(named:))
    }
    try? await Task.sleep(for: .milliseconds(500))
    if arg("fixture") != nil {
      if e.screens.count > 1 { for (i, s) in e.screens.enumerated() { e.setLight(s, [0.72, 0.41, 0.64, 0.3, 0.9, 0.55][i % 6]) } }
      if arg("scenes") != "none" { e.saveScene("Focus"); e.saveScene("Evening"); e.saveScene("Presenting") }
      if let l = arg("light").flatMap({ Double($0.replacingOccurrences(of: "m", with: "-")) }), let s = e.screens.first { e.setLight(s, l) }
    }
    if arg("stage") == "seam", e.screens.count > 1 {
      app.startSeam(e.screens[0], e.screens[1])
      for i in 0..<3 { try? await Task.sleep(for: .milliseconds(i == 0 ? 1500 : 4000)); print("SEAM \(i) light \(e.screens.map(\.light))"); fflush(stdout); try? await Task.sleep(for: .milliseconds(2500)); app.seam?.press() }
      return
    }
    if arg("stage") == "ax" {
      switch arg("show") {
      case "trial": if let s = e.screens.first, let c = s.choices.first(where: { $0.id != s.currentChoice.id }) { await e.tryOut(c, on: s) }
      case "seam": app.startSeam(e.screens[0], e.screens[1])
      case let p?: app.showSettings(page(p, e))
      default: app.panel.keepsOpen = true; app.panel.open(); if arg("more") != nil { app.ui.showsAll = true }; if arg("tools") != nil { app.ui.showsTools = true }
      }
      try? await Task.sleep(for: .milliseconds(900)); let me = AXUIElementCreateApplication(getpid())
        AXUIElementSetAttributeValue(me, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue); try? await Task.sleep(for: .milliseconds(400))
        var w: CFTypeRef?; AXUIElementCopyAttributeValue(me, "AXWindows" as CFString, &w); for x in w as? [AXUIElement] ?? [] { speak(x, 0) }
      print("SHOT done"); fflush(stdout); return
    }
    if arg("stage") == "drag" { await drag(app); return }
    if arg("stage") == "keys" { await keys(app); return }
    if arg("stage") == "clean" { await clean(app); return }
    if arg("stage") == "exercise" { await exercise(e); return }
    if arg("stage") == "controls" { await controls(app); return }
    if arg("stage") == "pointer" { await app.share.start(); try? await Task.sleep(for: .seconds(1)); await app.share.exercisePointer(); app.share.stop(); print("SHOT done"); fflush(stdout); NSApp.perform(#selector(NSApplication.terminate(_:)), with: nil, afterDelay: 0); return }
    if arg("stage") == "bench" { await bench(app); return }
    var frame: NSRect
    switch arg("stage")! {
    case "settings":
      app.showSettings(page(arg("page") ?? "General", e))
      if arg("tall") != nil, let w = NSApp.windows.first(where: { $0.frameAutosaveName == "Settings 2" }) { w.setFrameAutosaveName(""); w.setFrame(NSRect(x: 900, y: 60, width: 820, height: 1780), display: true) }
      try? await Task.sleep(for: .milliseconds(700))
      frame = NSApp.windows.first { $0.title == "Sunmill" && $0.styleMask.contains(.titled) || $0.contentViewController is NSHostingController<SettingsView> }?.frame ?? .zero
    case "welcome":
      app.showWelcome(); try? await Task.sleep(for: .milliseconds(1800)); frame = NSApp.windows.first { $0.title == "Welcome to Sunmill" }?.frame ?? .zero
    case "copy":
      // A drawn picture with named corners, shown plain, cropped, turned, mirrored and tinted. Crops are chosen the way a drag chooses them.
      let w = NSWindow(contentRect: NSRect(x: 300, y: 400, width: 990, height: 420), styleMask: .borderless, backing: .buffered, defer: false); w.isReleasedWhenClosed = false; w.level = .floating
      let all = NSView(frame: NSRect(x: 0, y: 0, width: 990, height: 420)); w.contentView = all; w.orderFrontRegardless()
      let looks: [(CopyLook) -> CopyLook] = [{ $0 }, { var l = $0; l.turns = 1; return l }, { var l = $0; l.flipsSide = true; return l }, { var l = $0; l.tint = .invert; return l }, { var l = $0; l.turns = 3; l.flipsTop = true; return l }, { var l = $0; l.fit = .fill; return l }]
      for (i, f) in looks.enumerated() { for crop in [false, true] {
        let v = CopyView(); v.frame = NSRect(x: 5 + i * 165, y: crop ? 5 : 215, width: 155, height: 200); v.shape = CGSize(width: 320, height: 180); all.addSubview(v); v.look = f(CopyLook()); v.show(corners()); v.layoutSubtreeIfNeeded()
        // Always the top left quarter of what is on show.
        if crop { let s = v.shown, k = v.look.fit == .fill ? max(155 / s.width, 200 / s.height) : min(155 / s.width, 200 / s.height), W = min(s.width * k, 155), H = min(s.height * k, 200); v.look.crop = v.part(CGRect(x: (155 - W) / 2, y: 100, width: W / 2, height: H / 2)); v.layoutSubtreeIfNeeded() }
      } }
      try? await Task.sleep(for: .milliseconds(500)); frame = w.frame
    case "share":
      let (s, box) = slide(); app.share.stage(s, covered: [box]); try? await Task.sleep(for: .milliseconds(500)); frame = app.share.frame ?? .zero
    case "icons":
      let w = NSWindow(contentRect: NSRect(x: 300, y: 500, width: 720, height: 330), styleMask: .borderless, backing: .buffered, defer: false)
      w.isReleasedWhenClosed = false; w.contentView = NSHostingView(rootView: Icons()); w.level = .floating; w.orderFrontRegardless(); frame = w.frame
    case "hud":
      if let l = arg("light").flatMap({ Double($0.replacingOccurrences(of: "m", with: "-")) }) { for s in e.screens { e.setLight(s, l) } }
      if arg("volume") != nil { app.hud.show(volumeOf: e.screens.first { x in x.volume != nil && NSScreen.screens.contains { $0.displayID == x.drawID } } ?? e.screens[0]) } else { app.hud.show() }
      try? await Task.sleep(for: .milliseconds(150)); frame = NSApp.windows.first { $0.level == .screenSaver && $0.isVisible }?.frame.insetBy(dx: 36, dy: 36) ?? .zero
    case "trial":
      if let s = e.screens.first, let c = s.choices.first(where: { $0.id != s.currentChoice.id }) { await e.tryOut(c, on: s) }
      try? await Task.sleep(for: .milliseconds(600)); frame = NSApp.windows.first { $0.level == .screenSaver && $0.isVisible }?.frame.insetBy(dx: 36, dy: 36) ?? .zero
    default:
      app.panel.keepsOpen = true
      let s = e.screens[min(arg("select").flatMap(Int.init) ?? 0, e.screens.count - 1)]
      app.panel.open()
      app.ui.pick(s.id); if arg("more") != nil { app.ui.showsAll = true }
      if let w = arg("warm").flatMap(Double.init) { e.setPicture(s, Tuning(warmth: w)) }
      if arg("grip") != nil { app.ui.grip = "\(s.id) light" }
      if arg("image") != nil { app.ui.openImage = s.id }
      app.updater.available = arg("newer")
      if arg("tools") != nil { app.ui.showsTools = true }
      if let d = arg("draft").flatMap({ Int($0.replacingOccurrences(of: "m", with: "-")) }), let i = s.choices.firstIndex(where: { $0.id == s.currentChoice.id }), s.choices.indices.contains(i + d) { app.ui.drafts[s.id] = s.choices[i + d] }
      try? await Task.sleep(for: .milliseconds(300))
      try? await Task.sleep(for: .milliseconds(700)); app.panel.place(); frame = app.panel.window.frame.insetBy(dx: 36, dy: 36)
    }
    for w in NSApp.windows where w.isVisible && w.styleMask.contains(.titled) { w.level = .floating; w.orderFrontRegardless() }
    show(behind: frame.insetBy(dx: -40, dy: -40))
    try? await Task.sleep(for: .milliseconds(500))
    if arg("stage") == "hud" { if arg("volume") != nil { app.hud.show(volumeOf: e.screens.first { x in x.volume != nil && NSScreen.screens.contains { $0.displayID == x.drawID } } ?? e.screens[0]) } else { app.hud.show() }; try? await Task.sleep(for: .milliseconds(120)) }
    let top = (NSScreen.screens.first?.frame.maxY ?? 0), r = frame.insetBy(dx: -24, dy: -24)
    print("SHOT \(Int(r.minX)),\(Int(top - r.maxY)),\(Int(r.width)),\(Int(r.height)) item=\(app.panel.itemFrame ?? .zero) open=\(app.panel.lastOpen.map { "\($0)" } ?? "-")"); fflush(stdout)
  }

  /// Walks through the features that change real displays, reading the result back from macOS after each step, and ends where it began.
  private static func exercise(_ e: DeskEngine) async {
    func say(_ t: String) {
      print("STEP \(t): " + e.screens.map { s in "\(s.title) \(s.live.size.width)x\(s.live.size.height)/\(s.live.size.pixelWidth) @\(s.live.size.refresh) at \(Int(s.live.bounds.minX)),\(Int(s.live.bounds.minY)) \((s.live.colorProfile as NSString?)?.lastPathComponent ?? "no profile")" }.joined(separator: " | ") + (e.notice.map { " NOTICE \($0.text)" } ?? "")); fflush(stdout)
    }
    func rest(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
    guard let big = e.screens.first(where: \.live.isMain) else { return }
    say("start")
    if let was = big.live.colorProfile, let other = ColorProfiles.installed().first(where: { $0.name.contains("sRGB") }) {
      await e.setColor(big, other.path); say("color \(other.name)"); await rest(1.5); await e.setColor(big, was); say("color back")
    }
    let rates = e.refreshRates(big); print("RATES \(rates)")
    if let r = rates.first(where: { abs($0 - 60) < 0.1 }) { await e.setRefresh(big, r); say("60 Hz"); await rest(3); await e.putTrialBack(); say("rate back"); await rest(3) }
    let v = VirtualScreen(name: "Extra Screen", width: 1920, height: 1080)
    await e.addVirtual(v); await rest(2); say("virtual on"); await e.setVirtual(v.id, on: false); await rest(2); say("virtual off"); await e.setVirtual(v.id, on: true); await rest(2); say("virtual on again"); e.removeVirtual(v.id); await rest(2); say("virtual removed")
    let home = big.currentChoice
    if let c = big.choices.first(where: { $0.spec.width == 2560 }) {
      await e.tryOut(c, on: big); say("2560 tried"); await e.keep(); await rest(2); say("2560 kept")
      if let h = big.choices.first(where: { $0.id == home.id }) { await e.tryOut(h, on: big); await e.keep(); await rest(2); say("home kept") }
    }
    print("SHOT done"); fflush(stdout)
    NSApp.perform(#selector(NSApplication.terminate(_:)), with: nil, afterDelay: 0) // outside this task, which would otherwise wait for itself
  }

  /// The controls of one real display, each read back from the monitor or from macOS, and put back. Uses the display that is not the main one.
  private static func controls(_ app: SunmillApp) async {
    let e = app.engine
    func rest(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
    func say(_ t: String) { print("STEP \(t)" + (e.notice.map { "  NOTICE \($0.text)" } ?? "")); fflush(stdout) }
    func end() { print("SHOT done"); fflush(stdout); NSApp.perform(#selector(NSApplication.terminate(_:)), with: nil, afterDelay: 0) }
    func table(_ id: CGDirectDisplayID) -> String {
      var r = [Float](repeating: 0, count: 256), g = r, b = r, n: UInt32 = 0; CGGetDisplayTransferByTable(id, 256, &r, &g, &b, &n); guard n > 1 else { return "none" }
      let m = Int(n) / 2, l = Int(n) - 1; return String(format: "middle %.3f %.3f %.3f top %.3f %.3f %.3f", r[m], g[m], b[m], r[l], g[l], b[l])
    }
    await rest(3)
    guard let s = e.screens.first(where: { !$0.live.isMain && !$0.live.isVirtual }), let main = e.screens.first(where: \.live.isMain) else { say("no second display"); end(); return }
    say("testing \(s.title), dials \(s.dials.map { "\($0.key.title) \(Int($0.value * 100))" }.sorted())")
    for c in [MonitorLink.Control.contrast, .blue, .sharpness] {
      guard let was = s.dials[c], let raw = await e.readCode(s, c.rawValue) else { continue }
      e.setDial(s, c, was - 0.1); await rest(1.6); let there = await e.readCode(s, c.rawValue)
      e.setDial(s, c, Double(raw.value) / Double(raw.maximum)); await rest(1.6); let back = await e.readCode(s, c.rawValue)
      say("\(c.title): \(raw.value) -> \(there?.value ?? -1) -> \(back?.value ?? -1)")
    }
    let old = e.extras(s.id).picture; say("color table: \(table(s.live.id))")
    var p = old; p.warmth = 0.4; p.contrast = 0.2; e.setPicture(s, p); await rest(0.5); say("warmer: \(table(s.live.id))")
    e.setPicture(s, old); await rest(0.5); say("back: \(table(s.live.id))")
    func sheets() -> Int { let f = NSScreen.screens.first { $0.displayID == s.drawID }?.frame; return NSApp.windows.filter { $0.isVisible && $0.frame == f }.count }
    e.setCorners(s, 24); await rest(0.6); say("corners: \(sheets()) sheet"); e.setCorners(s, 0); await rest(0.2); say("corners off: \(sheets()) sheets")
    e.setBlack(s, true); await rest(2); say("black: \(s.isBlack), \(sheets()) sheet"); e.setBlack(s, false); await rest(0.3); say("visible: \(!s.isBlack), \(sheets()) sheets")
    let sheet = await e.dataSheet(s); say("data sheet: \(sheet?.count ?? 0) bytes, header ok \(sheet?.prefix(8) == Data([0, 255, 255, 255, 255, 255, 255, 0]))")
    app.mac.setAwake(true); say("awake on"); await rest(2); app.mac.setAwake(false); say("awake off")
    let modes = e.colorModes(s), now = modes.first(where: \.isCurrent); say("color modes: \(modes.map { ($0.isCurrent ? "*" : "") + $0.name })")
    if let o = modes.first(where: { !$0.isCurrent && !$0.name.contains("HDR") }) {
      await e.setColorMode(s, o); await rest(3); say("tried \(o.name), now \(e.colorModes(s).first(where: \.isCurrent)?.name ?? "?"), asking \(e.trial != nil)")
      await e.putTrialBack(); await rest(3); say("put back, now \(e.colorModes(s).first(where: \.isCurrent)?.name ?? "?"), was \(now?.name ?? "?")")
    }
    // A picture of an empty virtual screen, so nothing private is shown or read.
    let v = VirtualScreen(name: "Extra Screen", width: 1280, height: 800); await e.addVirtual(v); await rest(2.5)
    if let x = e.screens.first(where: \.live.isVirtual) {
      say("virtual screen at \(x.live.bounds)")
      app.copies.show(.display(x.drawID, x.title), on: nil); await rest(2.5); say("picture: \(app.copies.list.first?.report ?? "none")"); app.copies.stopAll(); say("pictures left: \(app.copies.list.count)")
      await e.copy(main, onto: x); await rest(2); say("repeats main: \(x.live.copies == main.drawID)"); await e.stopCopying(x); await rest(2); say("ended: \(x.live.copies == nil)")
    }
    e.removeVirtual(v.id); await rest(2)
    say("end " + e.screens.map { "\($0.title) \($0.live.size.width)x\($0.live.size.height) @\($0.live.size.refresh) at \(Int($0.live.bounds.minX)),\(Int($0.live.bounds.minY)) light \($0.light)" }.joined(separator: " | ")); end()
  }

  private static func corners() -> IOSurface {
    let s = IOSurface(properties: [.width: 320, .height: 180, .bytesPerElement: 4, .bytesPerRow: 1280, .pixelFormat: kCVPixelFormatType_32BGRA])!
    s.lock(options: [], seed: nil); defer { s.unlock(options: [], seed: nil) }
    let c = CGContext(data: s.baseAddress, width: 320, height: 180, bitsPerComponent: 8, bytesPerRow: 1280, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
    NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: false)
    for (i, t) in ["BL", "BR", "TL", "TR"].enumerated() {
      let r = NSRect(x: i % 2 * 160, y: i / 2 * 90, width: 160, height: 90); NSColor(white: [0.2, 0.4, 0.6, 0.8][i], alpha: 1).setFill(); r.fill()
      (t as NSString).draw(at: NSPoint(x: r.minX + 40, y: r.minY + 15), withAttributes: [.font: NSFont.boldSystemFont(ofSize: 48), .foregroundColor: NSColor.white])
    }
    NSGraphicsContext.current = nil; return s
  }

  /// Hands made-up key presses to the code that listens to the keyboard, in each form a keyboard sends them. Nothing reaches other apps.
  private static func keys(_ app: SunmillApp) async {
    let plain = PlainKeys { app.nudge($0, fine: $1) }
    func media(_ c: Int) -> Bool { [0x0A, 0x0B].map { s in app.brightnessKeys.handle(NSEvent.otherEvent(with: .systemDefined, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, subtype: 8, data1: c << 16 | s << 8, data2: -1)!.cgEvent!) }.allSatisfy { $0 } }
    func key(_ c: Int) -> Bool { [true, false].map { d in let e = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(c), keyDown: d)!; e.flags = []; return plain.handle(e, d ? .keyDown : .keyUp) }.allSatisfy { $0 } }
    for (name, up, down) in [("media", { media(2) }, { media(3) }), ("plain", { key(144) }, { key(145) })] {
      app.engine.setDesk(0.5); var seen = [app.engine.level]
      for press in [up, up, down] { let took = press(); try? await Task.sleep(for: .milliseconds(120)); seen.append(took ? app.engine.level : -9) }
      print("KEYS \(name) \(seen[1] > seen[0] && seen[2] > seen[1] && abs(seen[3] - seen[1]) < 0.001 ? "ok" : "BAD") \(seen)")
    }
    // The read-out hangs from the top of the screen, to the right, and one press is one step of its bar.
    let shown = NSApp.windows.filter { $0.isVisible && $0.level == .screenSaver }.map { $0.frame.insetBy(dx: 36, dy: 36) }
    let hangs = !shown.isEmpty && shown.allSatisfy { r in NSScreen.screens.contains { let f = $0.visibleFrame; return f.contains(r) && f.maxY - r.maxY <= 12 && f.maxX - r.maxX <= 12 } }
    let full = [0, 0.5, 9.0 / 16, 1].map { Steps.fill($0).filter { $0 == 1 }.count }
    print("HUD \(hangs && Preferences.HUDPlace.standard == .right && full == [0, 8, 9, 16] ? "ok" : "BAD") \(shown) \(full)")
    print("KEYS others \(!key(0) && !key(49) && !media(16) ? "ok" : "BAD")"); print("SHOT done"); fflush(stdout)
  }

  /// Cleaning Mode on one small sheet, with made-up keys handed to it. The real screens and keyboard are left alone.
  private static func clean(_ app: SunmillApp) async {
    let c = app.cleaning!
    func key(_ code: Int) -> Bool { let e = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(code), keyDown: true)!; e.flags = []; return c.handle(.keyDown, e) }
    func command() -> Bool { [CGEventFlags.maskCommand, []].map { f in let e = CGEvent(keyboardEventSource: nil, virtualKey: 55, keyDown: true)!; e.flags = f; return c.handle(.flagsChanged, e) }.allSatisfy { $0 } }
    let before = key(0), f = c.stage(), move = CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: .zero, mouseButton: .left)!
    let kept = key(0) && key(49) && c.handle(.mouseMoved, move)
    for _ in 0..<4 { _ = command() }; let four = c.presses; _ = key(0); let wiped = c.presses
    for _ in 0..<3 { _ = command() }
    let top = NSScreen.screens.first?.frame.maxY ?? 0; print("SHOT \(Int(f.minX)),\(Int(top - f.maxY)),\(Int(f.width)),\(Int(f.height))"); fflush(stdout)
    try? await Task.sleep(for: .seconds(1.5)); let stays = c.isOn
    _ = command(); _ = command(); try? await Task.sleep(for: .milliseconds(200))
    print("CLEAN \(!before && kept && four == 4 && wiped == 0 && stays && !c.isOn && !key(0) ? "ok" : "BAD") swallowed \(kept), presses \(four) then \(wiped), stayed \(stays), ended \(!c.isOn)")
    print("SHOT done"); fflush(stdout)
  }

  /// An invented slide with an invented password on it, and where that password is.
  private static func slide() -> (IOSurface, CGRect) {
    let W = 1920, H = 1080, s = IOSurface(properties: [.width: W, .height: H, .bytesPerElement: 4, .bytesPerRow: W * 4, .pixelFormat: kCVPixelFormatType_32BGRA])!
    s.lock(options: [], seed: nil); defer { s.unlock(options: [], seed: nil) }
    let c = CGContext(data: s.baseAddress, width: W, height: H, bitsPerComponent: 8, bytesPerRow: W * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
    NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: false); defer { NSGraphicsContext.current = nil }
    let ink = NSColor(white: 0.12, alpha: 1), soft = NSColor(white: 0.38, alpha: 1)
    func write(_ t: String, _ x: Double, _ y: Double, _ size: Double, _ w: NSFont.Weight = .regular, _ k: NSColor? = nil) { (t as NSString).draw(at: NSPoint(x: x, y: y), withAttributes: [.font: NSFont.systemFont(ofSize: size, weight: w), .foregroundColor: k ?? ink]) }
    NSColor(red: 0.98, green: 0.96, blue: 0.92, alpha: 1).setFill(); NSRect(x: 0, y: 0, width: W, height: H).fill()
    write("The harbour library opens in May", 130, 850, 84, .bold); write("What is left to do", 134, 770, 44, .regular, soft)
    for (i, t) in ["Reading room: shelves arrive on 12 April", "Ferry timetable on the wall by the door", "Tablets for the children's corner, set up on the day"].enumerated() { write(t, 134, 610 - Double(i) * 84, 44, .medium) }
    NSColor(white: 1, alpha: 1).setFill(); NSBezierPath(roundedRect: NSRect(x: 130, y: 130, width: 1000, height: 220), xRadius: 18, yRadius: 18).fill()
    write("Tablet login", 170, 270, 34, .semibold, soft); write("Name: reader", 170, 210, 40, .medium); write("Password: paper-lantern-41", 170, 152, 40, .medium)
    let lead = ("Password: " as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 40, weight: .medium)]).width, word = ("paper-lantern-41" as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 40, weight: .medium)])
    return (s, CGRect(x: (170 + lead) / Double(W), y: 1 - (152 + word.height) / Double(H), width: word.width / Double(W), height: (word.height - 4) / Double(H)))
  }

  /// Presses and drags the first fader and the text size slider with made-up mouse events, sent to the menu's own window. The pointer stays where it is.
  private static func drag(_ app: SunmillApp) async {
    let e = app.engine, s = e.screens[0]
    app.panel.keepsOpen = true; app.panel.open(); app.ui.pick(s.id); try? await Task.sleep(for: .milliseconds(900))
    let w = app.panel.window
    func send(_ t: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat) async {
      if let v = NSEvent.mouseEvent(with: t, location: NSPoint(x: 36 + x, y: w.frame.height - 36 - y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) { w.sendEvent(v) }
      try? await Task.sleep(for: .milliseconds(25))
    }
    // The fader stands 82 points below the top and is 208 tall.
    func y(_ p: Double) -> CGFloat { 82 + Console.height * (1 - p) }
    var seen: [Double] = []
    let start = LightScale.position(s.light), other = e.screens[1].light
    await send(.leftMouseDown, 70, y(0.3)); seen.append(LightScale.position(s.light))
    for i in 1...10 { await send(.leftMouseDragged, 70, y(0.3 + Double(i) * 0.05)); seen.append(LightScale.position(s.light)) }
    await send(.leftMouseUp, 70, y(0.8))
    let steady = zip(seen, seen.dropFirst()).allSatisfy { $1 > $0 - 0.001 }
    print("DRAG fader \(steady && abs(seen[0] - 0.3) < 0.02 && abs(seen.last! - 0.8) < 0.02 ? "ok" : "BAD") from \(start) through \(seen.map { ($0 * 100).rounded() / 100 }), other \(other) to \(e.screens[1].light)")
    // Text size: a slim line with a handle. The label takes 76 points and the number 90.
    let x0 = Look.pad + 76 + 6.5, long = Look.width - 2 * Look.pad - 76 - 90 - 13, line = y(0) + 48 + 8 + 13, n = Double(s.choices.count - 1)
    func at() -> Int { app.ui.drafts[s.id].flatMap { d in s.choices.firstIndex { $0.id == d.id } } ?? s.choices.firstIndex { $0.id == s.currentChoice.id } ?? -1 }
    var steps: [Int] = []
    await send(.leftMouseDown, x0, line); steps.append(at())
    for i in 1...8 { await send(.leftMouseDragged, x0 + long * Double(i) / 16, line); steps.append(at()) }
    print("DRAG size \(steps[0] == 0 && zip(steps, steps.dropFirst()).allSatisfy { $1 >= $0 } && abs(Double(steps.last!) - n / 2) <= 1 ? "ok" : "BAD") \(steps) of \(Int(n))")
    print("SHOT done"); fflush(stdout); app.ui.drafts = [:]
  }

  /// What VoiceOver would find, in order, asked the way VoiceOver asks.
  private static func speak(_ e: AXUIElement, _ depth: Int) {
    func get(_ k: String) -> Any? { var v: CFTypeRef?; return AXUIElementCopyAttributeValue(e, k as CFString, &v) == .success ? v : nil }
    guard depth < 30 else { return }
    let role = get("AXRole") as? String ?? "-", label = get("AXDescription") as? String ?? "", title = get("AXTitle") as? String ?? "", value = get("AXValue").map { "\($0)" } ?? ""
    var actions: CFArray?; AXUIElementCopyActionNames(e, &actions)
    if role != "AXGroup" || !label.isEmpty { print(String(repeating: " ", count: depth) + "AX \(role) selected=\(get("AXSelected") ?? "") says=[\(get("AXValueDescription") ?? "")] label=[\(label)] title=[\(title)] value=[\(value)] help=[\(get("AXHelp") as? String ?? "")] can=\((actions as? [String] ?? []).map { String($0.prefix(40)) })") }
    for c in get("AXChildren") as? [AXUIElement] ?? [] { speak(c, depth + 1) }
  }

  /// How long the panel takes to appear, and what one step of a slider costs, on the displays that are really connected.
  private static func bench(_ app: SunmillApp) async {
    func ms(_ d: Duration) -> Double { Double(d.components.attoseconds) / 1e15 + Double(d.components.seconds) * 1000 }
    app.panel.keepsOpen = true
    var opens: [Double] = []
    for _ in 0..<20 { app.panel.open(); opens.append(app.panel.lastOpen.map(ms) ?? -1); try? await Task.sleep(for: .milliseconds(120)); app.panel.close(); try? await Task.sleep(for: .milliseconds(60)) }
    app.panel.open(); try? await Task.sleep(for: .milliseconds(400))
    let was = app.engine.level; var steps: [Double] = [], engine: [Double] = []
    for i in 0..<240 {
      let t = ContinuousClock.now
      var still = Transaction(); still.disablesAnimations = true // as under a finger
      withTransaction(still) { app.engine.setDesk(was - 0.1 + 0.1 * abs(sin(Double(i) / 40))) }; engine.append(ms(ContinuousClock.now - t)); app.panel.window.contentView?.layoutSubtreeIfNeeded(); app.panel.window.displayIfNeeded(); CATransaction.flush()
      steps.append(ms(ContinuousClock.now - t)); try? await Task.sleep(for: .milliseconds(8))
    }
    app.engine.setDesk(was); try? await Task.sleep(for: .milliseconds(800)); app.panel.close()
    let o = opens.dropFirst().sorted(), s = steps.sorted()
    print(String(format: "SHOT bench first %.1f median %.1f worst %.1f | step median %.2f p95 %.2f worst %.2f | of that engine median %.2f p95 %.2f ms", opens[0], o[o.count / 2], o.last!, s[120], s[228], s.last!, engine.sorted()[120], engine.sorted()[228])); fflush(stdout)
  }

  private static func show(behind r: NSRect) {
    guard let kind = arg("backdrop") else { return }
    let w = NSWindow(contentRect: r, styleMask: .borderless, backing: .buffered, defer: false)
    w.isReleasedWhenClosed = false; w.ignoresMouseEvents = true; w.contentView = NSHostingView(rootView: Backdrop(kind: kind)); w.collectionBehavior = [.canJoinAllSpaces, .ignoresCycle]
    let front = NSApp.windows.filter { $0.isVisible && $0.level.rawValue >= 0 && $0.frame.intersects(r) && $0.className != "NSStatusBarWindow" }.min { $0.level.rawValue < $1.level.rawValue }
    w.level = front.map(\.level) ?? .floating
    if let front { w.order(.below, relativeTo: front.windowNumber) } else { w.orderFrontRegardless() }
    backdrop = w
  }
}

/// The app icon and the menu bar mark at the sizes people really see them.
private struct Icons: View {
  var body: some View {
    let icon = NSWorkspace.shared.icon(forFile: Bundle.main.bundlePath)
    VStack(spacing: 0) {
      ForEach([ColorScheme.light, .dark], id: \.self) { c in
        HStack(alignment: .bottom, spacing: 18) { ForEach([16, 24, 32, 64, 128], id: \.self) { n in Image(nsImage: icon).resizable().frame(width: CGFloat(n), height: CGFloat(n)) }; Spacer()
          HStack(spacing: 14) { Image(systemName: "wifi"); Image(nsImage: Glyph.menuBar()); Image(systemName: "magnifyingglass"); Image(systemName: "switch.2") }.font(.system(size: 14)).foregroundStyle(c == .dark ? .white : .black)
          Image(nsImage: Glyph.menuBar()).foregroundStyle(.tint).tint(.orange)
        }.padding(18).frame(height: 165).background(c == .dark ? Color(white: 0.12) : Color(white: 0.93)).environment(\.colorScheme, c)
      }
    }.frame(width: 720, height: 330)
  }
}

private struct Backdrop: View {
  let kind: String
  var body: some View {
    switch kind {
    case "dark": Color(white: 0.05)
    case "busy": Canvas { c, s in
      var r = SystemRandomNumberGenerator2(seed: 7)
      for y in stride(from: 0, to: s.height, by: 26) { for x in stride(from: 0, to: s.width, by: 26) {
        c.fill(Path(CGRect(x: x, y: y, width: 26, height: 26)), with: .color(Color(hue: Double.random(in: 0...1, using: &r), saturation: Double.random(in: 0.3...1, using: &r), brightness: Double.random(in: 0.1...1, using: &r)))) } }
    }
    default: Color.white
    }
  }
}
private struct SystemRandomNumberGenerator2: RandomNumberGenerator {
  var s: UInt64; init(seed: UInt64) { s = seed }
  mutating func next() -> UInt64 { s &+= 0x9E3779B97F4A7C15; var z = s; z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9; z = (z ^ (z >> 27)) &* 0x94D049BB133111EB; return z ^ (z >> 31) }
}
#endif
