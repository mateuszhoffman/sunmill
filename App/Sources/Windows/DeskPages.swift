import AppKit
import SunmillCore
import SunmillDesk
import SunmillHardware
import SwiftUI

/// The desk as macOS sees it. Drag a display and it settles against its nearest neighbour.
struct ArrangePage: View {
  let engine: DeskEngine
  @State private var held: UUID?
  @State private var move = CGSize.zero
  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      GeometryReader { g in
        let all = engine.screens.filter { $0.live.copies == nil }, box = all.map(\.live.bounds).reduce(CGRect.null) { $0.union($1) }
        let k = box.isNull ? 1 : min((g.size.width - 60) / box.width, (g.size.height - 60) / box.height) * 0.86
        let at = { (p: CGPoint) in CGPoint(x: (p.x - box.midX) * k + g.size.width / 2, y: (p.y - box.midY) * k + g.size.height / 2) }
        ForEach(all) { s in
          let r = s.live.bounds, p = at(CGPoint(x: r.midX, y: r.midY)), up = held == s.id
          VStack(spacing: 2) {
            Text(s.title).font(.system(size: 13, weight: .semibold)).lineLimit(2).multilineTextAlignment(.center)
            Text("\(String(Int(r.width))) × \(String(Int(r.height)))\(s.live.isMain ? ", main" : "")").font(.system(size: 11, weight: .medium)).monospacedDigit().lineLimit(1)
          }
          .minimumScaleFactor(0.6).padding(4).foregroundStyle(Look.onWell).frame(width: max(r.width * k - 3, 20), height: max(r.height * k - 3, 16)).background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(up ? Color(white: 0.3) : Look.well))
          .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(up ? Color.accentColor : .primary.opacity(0.35), lineWidth: up ? 2 : 1))
          .position(p).offset(up ? move : .zero).zIndex(up ? 1 : 0)
          .gesture(DragGesture().onChanged { held = s.id; move = $0.translation }.onEnded { d in
            let to = CGPoint(x: r.minX + d.translation.width / k, y: r.minY + d.translation.height / k)
            Task { await engine.drop(s, at: to); held = nil; move = .zero }
          })
          .accessibilityElement(children: .combine)
          .accessibilityActions { ForEach(all.filter { $0.id != s.id }) { o in ForEach(Side.allCases, id: \.self) { side in Button("Move \(side.rawValue.lowercased()) \(o.title)") { Task { await engine.place(s, side, of: o) } } } } }
        }
      }
      .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(.primary.opacity(0.05))).disabled(engine.trial != nil || engine.isCopying)
      HStack {
        Text(engine.isCopying ? "Displays cannot be moved while one repeats another." : "Drag a display to where it stands on your desk.").foregroundStyle(.secondary)
        Spacer()
        Picker("Main display", selection: Binding(get: { engine.screens.first(where: \.live.isMain)?.id }, set: { id in if let s = engine.screens.first(where: { $0.id == id }) { Task { await engine.makeMain(s) } } })) { ForEach(engine.screens) { Text($0.title).tag(UUID?.some($0.id)) } }.fixedSize().disabled(engine.trial != nil)
      }
    }.padding(20)
  }
}

struct GroupsPage: View {
  let engine: DeskEngine
  private var known: [(id: UUID, title: String)] { engine.library.known.filter { k in engine.screens.first { $0.id == k.id }?.live.isVirtual != true }.map { ($0.id, $0.title) } }
  var body: some View {
    Form {
      ForEach(engine.groups) { g in
        Section {
          NameField(name: g.name, prompt: "Group name") { n in var x = g; if !n.isEmpty { x.name = n; engine.saveGroup(x) } }
          ForEach(known, id: \.id) { k in Toggle(k.title, isOn: Binding(get: { g.members.contains(k.id) }, set: { on in var x = g; if on { x.members.insert(k.id) } else { x.members.remove(k.id) }; engine.saveGroup(x) })) }
          HStack { Spacer(); Button("Delete Group", role: .destructive) { engine.deleteGroup(g.id) } }
        }
      }
      Section { Button("New Group") { engine.saveGroup(DisplayGroup(name: "Group \(engine.groups.count + 1)", members: Set(engine.screens.filter { !$0.live.isVirtual }.map(\.id)))) } } footer: { Text("Each group gets a brightness slider of its own under the faders, and works by name from the command line.") }
    }
  }
}

struct VirtualPage: View {
  let engine: DeskEngine
  @State private var name = "Extra Screen"
  @State private var size = "1920 × 1080"
  @State private var width = "1920"
  @State private var height = "1080"
  @State private var sharp = true
  @State private var rate = 60.0
  static let sizes = ["1280 × 800", "1920 × 1080", "2560 × 1440", "3440 × 1440", "3840 × 2160", "1080 × 1920"], own = "Another size"
  private var chosen: (Int, Int)? {
    let p = size == Self.own ? [Int(width), Int(height)] : size.split(separator: " × ").map { Int($0) }
    guard let w = p[0], let h = p[1], (320...7680).contains(w), (240...4320).contains(h) else { return nil }
    return (w / 2 * 2, h / 2 * 2)
  }
  var body: some View {
    Form {
      Section {
        ForEach(engine.library.virtualScreens) { v in
          LabeledContent {
            HStack { Toggle("On", isOn: Binding(get: { v.isOn }, set: { on in Task { await engine.setVirtual(v.id, on: on) } })).toggleStyle(.switch).labelsHidden(); Button("Remove", role: .destructive) { engine.removeVirtual(v.id) } }
          } label: { Text(v.name); Text("\(String(v.width)) × \(String(v.height)), \(v.sharp ? "sharp" : "standard"), \(Int(v.refresh)) Hz") }
        }
        if engine.library.virtualScreens.isEmpty { Text("None yet") }
      } footer: { Text("A virtual screen behaves like a real one but shows up nowhere. Use it for recording, streaming or a Mac without a monitor. It exists while Sunmill is open.") }
      Section("New virtual screen") {
        TextField("Name", text: $name)
        Picker("Size", selection: $size) { ForEach(Self.sizes + [Self.own], id: \.self) { Text($0) } }
        if size == Self.own { LabeledContent("Width and height") { HStack { TextField("Width", text: $width).labelsHidden().textFieldStyle(.roundedBorder).frame(width: 80); Text("×"); TextField("Height", text: $height).labelsHidden().textFieldStyle(.roundedBorder).frame(width: 80) } } }
        Toggle("Sharp (twice the pixels)", isOn: $sharp)
        Picker("Refresh rate", selection: $rate) { ForEach([30.0, 60, 120], id: \.self) { Text("\(Int($0)) Hz").tag($0) } }
        Button("Create") { if let (w, h) = chosen { Task { await engine.addVirtual(VirtualScreen(name: name.isEmpty ? "Extra Screen" : name, width: w, height: h, sharp: sharp, refresh: rate)) } } }.disabled(!VirtualScreens.isSupported || chosen == nil)
      }
    }
  }
}

struct SharingPage: View {
  let engine: DeskEngine
  var body: some View {
    let share = SunmillApp.shared.share!, copies = SunmillApp.shared.copies!
    Form {
      Section {
        LabeledContent { Button(share.state.isOn ? "Stop" : "Start") { share.toggle() }.disabled(share.state.isStarting) } label: { Text("Shared screen"); Text(share.state.isOn ? "On" : "Off") }
        Picker("Size", selection: Binding(get: { share.state.size }, set: { share.setSize($0) })) { ForEach(ShareState.Size.allCases) { Text("\($0.rawValue), \(String($0.points.0)) × \(String($0.points.1))").tag($0) } }
        Toggle("Cover passwords and card numbers", isOn: Binding(get: { share.state.guards }, set: { share.guardPrivate($0) }))
      } header: { Text("For an audience") } footer: { Text("A screen of its own, shown here as a window. In a meeting, share the screen called Shared Screen. Your notes stay on your own.") }
      Section {
        ForEach(engine.screens) { s in
          LabeledContent(s.title) {
            HStack {
              if copies.isShowing(s.drawID) { Button("Stop") { copies.stop(s.drawID) } } else { Button("In a Window") { copies.show(.display(s.drawID, s.title), on: nil) } }
              if engine.screens.count > 1 { Menu("Full Screen On") { ForEach(engine.screens.filter { $0.id != s.id }) { o in Button(o.title) { copies.show(.display(s.drawID, s.title), on: o.drawID) } } }.fixedSize() }
            }
          }
        }
        LabeledContent("One window of an app") { Button("Choose…") { copies.pick() } }
      } header: { Text("Live pictures") } footer: { Text("Right-click a picture to crop, turn, mirror or tint it, change its opacity, let clicks through or save it. Showing a display needs Screen Recording access. Choosing one window does not.") }
    }
  }
}

struct DesksPage: View {
  let engine: DeskEngine
  @State private var forgetting: Desk?
  var body: some View {
    Form {
      ForEach(engine.library.desks.sorted { $0.lastSeen > $1.lastSeen }) { d in
        Section {
          let mine = engine.desk?.id == d.id
          NameField(name: d.name, prompt: "Desk name") { engine.renameDesk(d.id, $0) }
          LabeledContent("Displays", value: d.members.compactMap { id in engine.library.known.first { $0.id == id }?.title }.sorted().joined(separator: ", "))
          if mine {
            ForEach(Array(d.scenes.enumerated()), id: \.element.id) { i, s in
              HStack(spacing: 10) {
                NameField(label: "Scene \(i + 1)", name: s.name, prompt: "Scene name") { n in if !n.isEmpty { engine.renameScene(s.id, n) } }
                Button { engine.deleteScene(s.id) } label: { Image(systemName: "trash") }.buttonStyle(.borderless).help("Delete this scene").accessibilityLabel("Delete scene \(s.name)")
              }
            }
          } else if !d.scenes.isEmpty { LabeledContent("Scenes", value: d.scenes.map(\.name).joined(separator: ", ")) }
          LabeledContent("Last used") {
            if mine { Text("Now") } else { HStack { Text(d.lastSeen.formatted(date: .abbreviated, time: .shortened)); Button("Forget…", role: .destructive) { forgetting = d } } }
          }
        }
      }
    }
    .confirmationDialog("Forget \(forgetting?.name ?? "")?", isPresented: Binding(get: { forgetting != nil }, set: { if !$0 { forgetting = nil } })) {
      Button("Forget", role: .destructive) { if let f = forgetting { engine.forgetDesk(f.id) } }
    } message: { Text("Its arrangement, light and scenes are removed. The next time these displays are connected they are treated as new.") }
  }
}

