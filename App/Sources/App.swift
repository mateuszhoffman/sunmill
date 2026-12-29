import AppKit
import SunmillCore
import SunmillDesk
import SunmillHardware
import ServiceManagement
import SwiftUI

@main final class SunmillApp: NSObject, NSApplicationDelegate {
  static private(set) var shared: SunmillApp!
  let engine: DeskEngine
  let ui = PanelState()
  let prefs = Preferences()
  private(set) var panel: PanelController!
  private(set) var hud: HUD!
  let edge = EdgeLight(), updater = Updater()
  private(set) var share: SharedScreen!
  private(set) var copies: CopyWindows!, mac: MacSwitches!, cleaning: CleaningMode!
  private var trialWindows: TrialWindows!, server: ControlServer!, keys: ShortcutCenter!
  private(set) var brightnessKeys: BrightnessKeys!
  private var settings: SettingsWindow?, welcome: WelcomeWindow?, identify: IdentifyWindows?

  private(set) var seam: SeamController?

  static func main() {
    // Shows that the finished app starts at all, without touching a display. check.sh asks for it.
    if CommandLine.arguments.contains("--version") { print(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"); return }
    let app = NSApplication.shared, me = SunmillApp()
    shared = me; app.delegate = me; app.setActivationPolicy(.accessory)
    app.run()
  }

  override init() {
    var hardware: any DeskHardware = LiveHardware(), store = Store.standard(), safety: any SafetyNetHolder = SafetyHelper()
    #if DEBUG
    if let fixture = Shots.fixture() { hardware = fixture; safety = FakeSafety(); store = Store(url: FileManager.default.temporaryDirectory.appending(path: "sunmill-shots-\(getpid())/desks.json")) }
    #endif
    engine = DeskEngine(hardware: hardware, store: store, safety: safety)
    super.init()
  }

  func applicationDidFinishLaunching(_ note: Notification) {
    // An unclean end means full size may have been the cause, so it is not re-entered by itself this time.
    let d = UserDefaults.standard
    var staged = false
    #if DEBUG
    staged = Shots.isActive
    #endif
    if d.bool(forKey: "running") { engine.restoresFullSize = false }
    if !staged { d.set(true, forKey: "running") }

    hud = HUD(engine: engine, prefs: prefs); share = SharedScreen(engine: engine); copies = CopyWindows(); mac = MacSwitches(engine: engine)
    cleaning = CleaningMode(engine: engine) { [unowned self] in mac.sleepDisplays() }
    engine.arrived = { [weak self] in self?.arrived($0) }
    panel = PanelController(engine: engine, ui: ui, prefs: prefs)
    trialWindows = TrialWindows(engine: engine)
    server = ControlServer { [unowned self] in await answer($0) }
    keys = ShortcutCenter(prefs: prefs) { [weak self] in self?.perform($0) }
    brightnessKeys = BrightnessKeys(engine: engine, hud: hud)
    let keysWork = !prefs.brightnessKeys || brightnessKeys.start(askIfNeeded: false)
    Task {
      await engine.start()
      panel.prepare()
      #if DEBUG
      if Shots.isActive { await Shots.run(self); return }
      #endif
      updater.start()
      // An update signed without a certificate loses the permission, and dead keys would look like a fault.
      if !keysWork { engine.ask("The brightness keys need Accessibility access", .allowKeys) }
      if !d.bool(forKey: "welcomed") { showWelcome() }
    }
  }

  private var leaving = false
  func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    if leaving { return .terminateLater }
    leaving = true
    Task { cleaning.stop(); share.stop(); copies.stopAll(); await engine.shutDown(); UserDefaults.standard.set(false, forKey: "running"); server.stop(); NSApp.reply(toApplicationShouldTerminate: true) }
    return .terminateLater
  }
  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool { panel.toggle(); return false }

  /// sunmill:// links. Only what cannot hide a screen, see Command.
  func application(_ app: NSApplication, open urls: [URL]) {
    for u in urls {
      Task { let r = Command.parse(link: u); let a = r == nil ? Reply(ok: false, text: "That link asks for something Sunmill does not allow from a link.") : await answer(r!); if !a.ok { engine.say(a.text) } }
    }
  }
  /// What someone asked to happen when a display is connected.
  private func arrived(_ id: UUID) {
    let a = engine.extras(id).arrival
    if let s = a.scene.flatMap({ s in engine.scenes.first { $0.id == s } }) { recall(s) }
    if let n = a.shortcut, !n.isEmpty { MacSwitches.runShortcut(n) }
  }
  func rescue() async { cleaning.stop(); copies.leaveFullScreen(); await engine.rescue() }

  /// Says what is in the way, or nil when every screen is black.
  @discardableResult func clean() -> String? {
    let problem = cleaning.start()
    if let problem { engine.say(problem); if !panel.isOpen { panel.open() } } else { panel.close() }
    return problem
  }

  /// What has a window or belongs to the Mac is answered here. Everything else is the desk's.
  func answer(_ r: Request) async -> Reply {
    let on = r.value == 1
    switch r.verb {
    case .share: return await answerShare(r)
    case .rescue: await rescue(); return Reply(ok: true, text: "All screens on and bright.")
    case .dark: guard mac.canSetDark else { return Reply(ok: false, text: "This macOS does not let Sunmill switch Dark Mode.") }; mac.setDark(on); return Reply(ok: true, text: "Dark Mode is \(on ? "on" : "off").")
    case .night: guard mac.nightShift != nil else { return Reply(ok: false, text: "Night Shift is not available on this Mac.") }; mac.setNightShift(on); return Reply(ok: true, text: "Night Shift is \(mac.nightShift == true ? "on" : "off").")
    case .awake: mac.setAwake(on); return Reply(ok: true, text: on ? "The displays stay on until you say otherwise." : "The displays may sleep again.")
    case .clean: let problem = clean(); return Reply(ok: problem == nil, text: problem ?? "Every screen is black and the keyboard is off. Press Command five times to come back.")
    case .copy:
      guard let s = r.target.flatMap(engine.find) else { return Reply(ok: false, text: "No display called \(r.target ?? "that").") }
      copies.show(.display(s.drawID, s.title), on: nil); return Reply(ok: true, text: "\(s.title) is shown in a window.")
    default: return await engine.answer(r)
    }
  }
  private func answerShare(_ r: Request) async -> Reply {
    switch r.target {
    case nil, "on":
      await share.start(); return share.state.isOn ? Reply(ok: true, text: "Shared Screen is on. Share it from your meeting app.") : Reply(ok: false, text: engine.notice?.text ?? "That did not work.")
    case "off": share.stop(); return Reply(ok: true, text: "Shared Screen is off.")
    case "hold", "live":
      guard share.state.isOn else { return Reply(ok: false, text: "Nothing is being shared. Start with: sunmill share") }
      guard share.canHold else { return Reply(ok: false, text: "Holding the picture needs Screen Recording access. The Shared Screen window asks for it.") }
      share.hold(r.target == "hold"); return Reply(ok: true, text: r.target == "hold" ? "Your audience sees a still picture." : "Your audience sees the live screen.")
    default: return Reply(ok: false, text: "Use: sunmill share, share hold, share live or share off")
    }
  }
  func perform(_ a: ShortcutAction) {
    switch a {
    case .panel: panel.toggle()
    case .brighter: nudge(1)
    case .darker: nudge(-1)
    case .rescue: Task { await rescue() }
    case .dark: mac.setDark(!mac.isDark)
    case .night: mac.refresh(); mac.setNightShift(mac.nightShift != true)
    case .awake: mac.setAwake(!mac.isAwake)
    case .sleep: mac.sleepDisplays()
    case .clean: clean()
    case .black: let rest = engine.screens.filter { !$0.live.isMain && !$0.live.isVirtual }, on = !rest.contains(where: \.isBlack); for s in rest { engine.setBlack(s, on) }
    case .share: panel.close(); share.toggle()
    case .hold: share.hold(!share.state.isHolding)
    case .scene(let n): if engine.scenes.indices.contains(n - 1) { recall(engine.scenes[n - 1]) }
    }
  }
  /// One press moves a sixteenth of the control, like the Mac's own brightness keys.
  func nudge(_ dir: Double, fine: Bool = false) {
    let boost = engine.screens.contains(where: \.canBoost)
    engine.setDesk(LightScale.level(at: LightScale.position(engine.level, boost: boost) + dir / (fine ? 64 : 16), boost: boost))
    if !panel.isOpen { hud.show() }
  }
  func recall(_ s: DeskScene) { Task { await engine.recall(s); if !panel.isOpen { hud.show(scene: s.name) } } }

  func showSettings(_ page: SettingsPage? = nil) {
    panel.close()
    if settings == nil { settings = SettingsWindow(engine: engine, prefs: prefs, brightnessKeys: brightnessKeys) }
    settings!.show(page)
  }
  func showWelcome() {
    welcome = WelcomeWindow(engine: engine) { [weak self] in UserDefaults.standard.set(true, forKey: "welcomed"); self?.welcome = nil; self?.panel.open() }
    welcome!.show()
  }
  func startSeam(_ a: Screen, _ b: Screen) { panel.close(); seam = SeamController(engine: engine, a, b) { [weak self] in self?.seam = nil } }
  func showIdentify() {
    panel.close()
    guard engine.screens.contains(where: { $0.certainty == .needsHelp }) else { edge.nameAll(engine.screens.map { ($0.drawID, $0.title) }); return }
    identify = IdentifyWindows(engine: engine) { [weak self] in self?.identify = nil }
  }
}

@Observable final class Preferences {
  enum HUDPlace: String, CaseIterable, Identifiable { case right = "Top right, like macOS", top = "Top", bottom = "Bottom", off = "Do not show"; var id: Self { self }; static let standard = right }
  /// Left out until someone wants them. All of it is in Settings either way.
  static let shortMenu = Set([PanelItem.contrast, .mode, .preset, .colorMode, .hdr, .rotation, .main].map(\.rawValue))
  /// Rows left out of the panel, by PanelItem.
  var hiddenItems: Set<String> { didSet { UserDefaults.standard.set(Array(hiddenItems), forKey: "hiddenItems") } }
  var hidesTools: Bool { didSet { UserDefaults.standard.set(hidesTools, forKey: "hidesTools") } }
  var hidesScenes: Bool { didSet { UserDefaults.standard.set(hidesScenes, forKey: "hidesScenes") } }
  /// One fader carries every display.
  var together: Bool { didSet { UserDefaults.standard.set(together, forKey: "together") } }
  var hud: HUDPlace { didSet { UserDefaults.standard.set(hud.rawValue, forKey: "hud") } }
  var brightnessKeys: Bool { didSet { UserDefaults.standard.set(brightnessKeys, forKey: "brightnessKeys") } }
  var shortcuts: [ShortcutAction: Shortcut?] { didSet { save(); changed?() } }
  @ObservationIgnored var changed: (() -> Void)?

  init() {
    let d = UserDefaults.standard
    brightnessKeys = d.bool(forKey: "brightnessKeys"); hiddenItems = d.stringArray(forKey: "hiddenItems").map(Set.init) ?? Self.shortMenu
    together = d.object(forKey: "together") as? Bool ?? true
    hidesTools = d.bool(forKey: "hidesTools"); hidesScenes = d.bool(forKey: "hidesScenes"); hud = d.string(forKey: "hud").flatMap(HUDPlace.init) ?? .standard
    var all: [ShortcutAction: Shortcut?] = Shortcut.defaults
    if let d = UserDefaults.standard.data(forKey: "shortcuts"), let saved = try? JSONDecoder().decode([String: Shortcut?].self, from: d) {
      for a in ShortcutAction.all { if let s = saved[a.key] { all[a] = s } }
    }
    shortcuts = all
  }
  private func save() {
    let d = Dictionary(uniqueKeysWithValues: shortcuts.map { ($0.key.key, $0.value) })
    if let e = try? JSONEncoder().encode(d) { UserDefaults.standard.set(e, forKey: "shortcuts") }
  }
  var loginNeedsApproval: Bool { access(keyPath: \.opensAtLogin); return SMAppService.mainApp.status == .requiresApproval }
  var opensAtLogin: Bool {
    get { access(keyPath: \.opensAtLogin); return SMAppService.mainApp.status == .enabled }
    set { withMutation(keyPath: \.opensAtLogin) { try? newValue ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister() } }
  }
}
