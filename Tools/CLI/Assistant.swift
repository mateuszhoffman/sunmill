import Foundation
import SunmillCore

/// Lets an AI assistant on this Mac use Sunmill, through the Model Context Protocol on standard input and output.
/// Nothing here opens a network connection.
enum Assistant {
  private struct Tool: Sendable { var name: String, about: String, needs: [String: (type: String, about: String)], required: [String], request: @Sendable ([String: Any]) -> Request? }
  private static func text(_ a: [String: Any], _ k: String) -> String? { a[k] as? String }
  private static func number(_ a: [String: Any], _ k: String) -> Double? { (a[k] as? NSNumber)?.doubleValue }
  private static let display = (type: "string", about: "Name of the display, as desk_status shows it")

  private static let tools: [Tool] = [
    Tool(name: "desk_status", about: "Lists the connected displays with brightness, size, refresh rate and volume.", needs: [:], required: []) { _ in Request(.status) },
    Tool(name: "set_brightness", about: "Sets brightness from 0 to 100 for one display, or for the whole desk when no display is given. Values down to -100 dim further in software.", needs: ["display": display, "percent": ("number", "-100 to 100")], required: ["percent"]) { a in number(a, "percent").map { Request(.light, target: text(a, "display"), value: $0) } },
    Tool(name: "adjust_display", about: "Changes one control of a display: contrast, sharpness, red, green, blue, volume, preset, warmth, midtones, tone or corners.", needs: ["display": display, "control": ("string", "Which control"), "value": ("number", "New value")], required: ["display", "control", "value"]) { a in
      guard let c = text(a, "control")?.lowercased(), c != "input", let v = number(a, "value") else { return nil }; return Request(.set, target: text(a, "display"), value: v, key: c) },
    Tool(name: "list_scenes", about: "Lists the saved scenes of this desk.", needs: [:], required: []) { _ in Request(.scenes) },
    Tool(name: "recall_scene", about: "Puts the desk into a saved scene.", needs: ["name": ("string", "Name of the scene")], required: ["name"]) { a in text(a, "name").map { Request(.scene, target: $0) } },
    Tool(name: "save_scene", about: "Saves the desk as it is now as a scene.", needs: ["name": ("string", "Name of the scene")], required: ["name"]) { a in text(a, "name").map { Request(.saveScene, target: $0) } },
    Tool(name: "set_size", about: "Tries another size on a display. It goes back by itself after 12 seconds unless the person keeps it.", needs: ["display": display, "width": ("number", "Width in points, for example 2560")], required: ["display", "width"]) { a in number(a, "width").map { Request(.size, target: text(a, "display"), value: $0) } },
  ]

  static func run() -> Never {
    while let line = readLine() {
      guard let m = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any], let method = m["method"] as? String, let id = m["id"] else { continue }
      let p = m["params"] as? [String: Any] ?? [:]
      switch method {
      case "initialize": send(id, ["protocolVersion": p["protocolVersion"] as? String ?? "2025-06-18", "capabilities": ["tools": [String: Any]()], "serverInfo": ["name": "sunmill", "version": "1.0"]])
      case "ping": send(id, [:])
      case "tools/list": send(id, ["tools": tools.map { t in ["name": t.name, "description": t.about, "inputSchema": ["type": "object", "properties": t.needs.mapValues { ["type": $0.type, "description": $0.about] }, "required": t.required] as [String: Any]] as [String: Any] }])
      case "tools/call":
        guard let t = tools.first(where: { $0.name == p["name"] as? String }), let r = t.request(p["arguments"] as? [String: Any] ?? [:]) else { fail(id, -32602, "Unknown tool, or something is missing."); continue }
        let answer = ask(r) ?? Reply(ok: false, text: "Sunmill is not running.")
        send(id, ["content": [["type": "text", "text": answer.text]], "isError": !answer.ok])
      default: fail(id, -32601, "Sunmill does not know \(method).")
      }
    }
    exit(0)
  }
  private static func send(_ id: Any, _ result: [String: Any]) { put(["jsonrpc": "2.0", "id": id, "result": result]) }
  private static func fail(_ id: Any, _ code: Int, _ text: String) { put(["jsonrpc": "2.0", "id": id, "error": ["code": code, "message": text]]) }
  private static func put(_ o: [String: Any]) {
    guard let d = try? JSONSerialization.data(withJSONObject: o, options: [.sortedKeys, .withoutEscapingSlashes]) else { return }
    FileHandle.standardOutput.write(d + Data([0x0A]))
  }
}
