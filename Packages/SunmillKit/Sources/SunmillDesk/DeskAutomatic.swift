import CoreGraphics
import Foundation
import SunmillCore
import SunmillHardware

// MARK: Learned light

public extension DeskEngine {
  var habit: LightHabit { desk?.habit ?? LightHabit() }
  private func minute(_ d: Date) -> Int { let c = Calendar.current.dateComponents([.hour, .minute], from: d); return c.hour! * 60 + c.minute! }

  /// Someone moved the light by hand. Where it rests is what they wanted, so that is what gets learned.
  internal func handMoved() {
    fadeTask?.cancel(); fadeTask = nil
    if habit.isOn { heldUntil = now().addingTimeInterval(3600) }
    handTask?.cancel()
    handTask = Task { [habitDelay] in
      try? await Task.sleep(for: habitDelay)
      guard !Task.isCancelled, !asleep, trial == nil, desk != nil else { return }
      var h = habit
      h.learn(level: level, minute: minute(now()), lux: hw.roomLight(), at: now())
      if !h.isOn, !h.offered, let g = h.guess(minute: minute(now()), lux: hw.roomLight(), at: now()), abs(g.level - level) < 0.12 {
        h.offered = true; notice = Notice(kind: .info, text: "Sunmill has learned your usual light", action: .useHabit)
      }
      editDesk { $0.habit = h }
    }
  }

  func useHabit(_ on: Bool) {
    editDesk { d in var h = d.habit ?? LightHabit(); h.isOn = on; h.offered = true; d.habit = h }
    if notice?.action == .useHabit { notice = nil }
    heldUntil = nil; watchHabit()
    if on { followHabit(slowly: false) }
  }
  func forgetHabit() { editDesk { $0.habit = nil }; watchHabit() }

  /// Looks every ten minutes, loosely, and only while this is switched on.
  internal func watchHabit() {
    habitTask?.cancel(); habitTask = nil
    guard habit.isOn else { return }
    habitTask = Task {
      while !Task.isCancelled {
        try? await Task.sleep(for: .seconds(600), tolerance: .seconds(120))
        if !Task.isCancelled, !asleep { followHabit(slowly: true) }
      }
    }
  }

  internal func followHabit(slowly: Bool) {
    let h = habit
    guard h.isOn, trial == nil, !isBusy, heldUntil.map({ now() >= $0 }) ?? true, let g = h.guess(minute: minute(now()), lux: hw.roomLight(), at: now()), abs(g.level - level) > 0.04 else { return }
    notice = Notice(kind: .good, text: "Light set to \(Int((g.level * 100).rounded())), your usual \(g.usedRoom ? "in this light" : "at this hour")")
    fadeTask?.cancel()
    fadeTask = Task {
      let from = level, steps = max(1, Int((abs(g.level - from) * 100).rounded()))
      for i in 1...steps {
        guard !Task.isCancelled else { return }
        setDesk(from + (g.level - from) * Double(i) / Double(steps), byHand: false)
        try? await Task.sleep(for: slowly ? .milliseconds(400) : .milliseconds(30))
      }
      fadeTask = nil
    }
  }
}

// MARK: Knowing the monitor

public extension DeskEngine {
  func suggested(_ s: Screen) -> SizeChoice? { s.live.isVirtual ? nil : Advisor.suggested(s.choices, panel: s.live.panel) }
  func problem(_ s: Screen) -> Advisor.Problem? {
    s.live.isVirtual || s.live.mirrorOf != nil ? nil : Advisor.problem(size: s.live.size, modes: s.live.modes, choices: s.choices, panel: s.live.panel)
  }
  /// Fixes what is plainly wrong with a display. Like every change, it goes back unless kept.
  func improve(_ s: Screen) async {
    notice = nil
    switch problem(s) {
    case .slow(_, let best): if let r = refreshRates(s).first(where: { abs($0 - Double(best)) < 1 }) { await setRefresh(s, r) }
    case .blurry: if let c = suggested(s) { await tryOut(c, on: s) }
    case nil: break
    }
  }
  /// Said once, when a desk is new.
  internal func greet() {
    for s in screens {
      switch problem(s) {
      case .slow(let now, let best): notice = Notice(kind: .info, text: "\(s.title) runs at \(now) Hz and can do \(best)", action: .improve(s.id)); return
      case .blurry: notice = Notice(kind: .info, text: "\(s.title) is stretching a small picture", action: .improve(s.id)); return
      case nil: continue
      }
    }
  }
}

// MARK: The shared screen

public extension DeskEngine {
  /// Always the same identity, so macOS and Sunmill remember where it sits.
  static let sharedKey = UUID(uuidString: "5C4EE27E-51A6-4E0C-9B1D-7A3C2F60D9E1")!

  func startShared(width: Int, height: Int) async -> CGDirectDisplayID? {
    if sharedDisplay != nil { stopShared() }
    let size = SizeSpec(width: width, height: height, pixelWidth: width * 2, pixelHeight: height * 2, refresh: 60)
    do {
      let id = try await hw.makeScreen(Self.sharedKey, name: "Shared Screen", size: size, mm: CGSize(width: Double(width) / 109 * 25.4, height: Double(height) / 109 * 25.4), hidden: false)
      sharedDisplay = id; return id
    } catch { notice = Notice(kind: .problem, text: error.localizedDescription); return nil }
  }
  func stopShared() { hw.dropScreen(Self.sharedKey); sharedDisplay = nil }
}
