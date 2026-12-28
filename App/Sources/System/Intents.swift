import AppIntents
import SunmillCore
import SunmillDesk

struct SceneEntity: AppEntity {
  static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Scene")
  static let defaultQuery = SceneQuery()
  let id: UUID
  let name: String
  var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }
}
struct SceneQuery: EntityQuery {
  @MainActor private var all: [SceneEntity] { (SunmillApp.shared?.engine.library.desks.flatMap(\.scenes) ?? []).map { SceneEntity(id: $0.id, name: $0.name) } }
  func entities(for ids: [UUID]) async throws -> [SceneEntity] { await all.filter { ids.contains($0.id) } }
  func suggestedEntities() async throws -> [SceneEntity] { await all }
}

struct RecallSceneIntent: AppIntent {
  static let title: LocalizedStringResource = "Recall Scene"
  static let description = IntentDescription("Puts the whole desk into a saved scene.")
  @Parameter(title: "Scene") var scene: SceneEntity
  static var parameterSummary: some ParameterSummary { Summary("Set the desk to \(\.$scene)") }
  @MainActor func perform() async throws -> some IntentResult {
    let e = SunmillApp.shared.engine
    guard let s = e.scenes.first(where: { $0.id == scene.id }) ?? e.scenes.first(where: { $0.name == scene.name }) else { throw DeskIntentError.otherDesk }
    await e.recall(s); return .result()
  }
}
struct SetDeskLightIntent: AppIntent {
  static let title: LocalizedStringResource = "Set Desk Light"
  static let description = IntentDescription("Sets the brightness of every display, keeping them matched. Below zero dims further than the backlight can.")
  @Parameter(title: "Light", default: 50, inclusiveRange: (-100, 100)) var light: Int
  @Parameter(title: "Display", description: "Leave empty for the whole desk.") var display: String?
  static var parameterSummary: some ParameterSummary { Summary("Set desk light to \(\.$light)") { \.$display } }
  @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
    let r = await SunmillApp.shared.engine.answer(Request(.light, target: display, value: Double(light)))
    if !r.ok { throw DeskIntentError.message(r.text) }
    return .result(dialog: "\(r.text)")
  }
}
struct SaveSceneIntent: AppIntent {
  static let title: LocalizedStringResource = "Save Scene"
  static let description = IntentDescription("Saves the desk as it is now.")
  @Parameter(title: "Name") var name: String
  @MainActor func perform() async throws -> some IntentResult & ReturnsValue<SceneEntity> {
    let s = SunmillApp.shared.engine.saveScene(name); return .result(value: SceneEntity(id: s.id, name: s.name))
  }
}
struct ShareScreenIntent: AppIntent {
  static let title: LocalizedStringResource = "Share a Screen"
  static let description = IntentDescription("Starts or stops a separate screen for an audience, shown to you as a window.")
  static let openAppWhenRun = true
  @Parameter(title: "On", default: true) var on: Bool
  static var parameterSummary: some ParameterSummary { Summary("Turn the shared screen \(\.$on)") }
  @MainActor func perform() async throws -> some IntentResult { if on { await SunmillApp.shared.share.start() } else { SunmillApp.shared.share.stop() }; return .result() }
}
enum DeskIntentError: Error, CustomLocalizedStringResourceConvertible {
  case otherDesk, message(String)
  var localizedStringResource: LocalizedStringResource { switch self { case .otherDesk: "That scene belongs to another desk."; case .message(let m): "\(m)" } }
}
struct SunmillShortcuts: AppShortcutsProvider {
  static var appShortcuts: [AppShortcut] {
    AppShortcut(intent: RecallSceneIntent(), phrases: ["Set my desk to \(\.$scene) with \(.applicationName)"], shortTitle: "Recall Scene", systemImageName: "rectangle.on.rectangle")
    AppShortcut(intent: SetDeskLightIntent(), phrases: ["Set desk light with \(.applicationName)"], shortTitle: "Desk Light", systemImageName: "sun.max")
    AppShortcut(intent: ShareScreenIntent(), phrases: ["Share a screen with \(.applicationName)"], shortTitle: "Share a Screen", systemImageName: "rectangle.inset.filled.and.person.filled")
  }
}
