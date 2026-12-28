// The safety helper. Sunmill starts it only while something would need undoing, and tells it what "normal" is.
// It sleeps on a pipe. If the pipe closes without a release, Sunmill is gone, and this puts the screens back.
import Foundation
import SunmillCore
import SunmillHardware

nonisolated(unsafe) var net: SafetyNet?
nonisolated(unsafe) var timer: DispatchSourceTimer?
nonisolated(unsafe) var buffer = Data()

func rescueAndLeave() -> Never {
  usleep(600_000) // macOS undoes app-only changes first
  let done = Rescue.run(net)
  NSLog("Sunmill helper: %@", done.joined(separator: ", "))
  exit(0)
}

func arm() {
  timer?.cancel(); timer = nil
  guard let deadline = net?.deadline else { return }
  let t = DispatchSource.makeTimerSource(queue: .main)
  t.schedule(deadline: .now() + max(0.1, deadline.timeIntervalSinceNow))
  t.setEventHandler { rescueAndLeave() } // the app is still running but stopped answering
  t.resume(); timer = t
}

signal(SIGPIPE, SIG_IGN)
signal(SIGINT, SIG_IGN)
let input = DispatchSource.makeReadSource(fileDescriptor: STDIN_FILENO, queue: .main)
input.setEventHandler {
  let chunk = FileHandle.standardInput.availableData
  if chunk.isEmpty { net == nil ? exit(0) : rescueAndLeave() }
  buffer.append(chunk)
  while let end = buffer.firstIndex(of: 0x0A) {
    let line = buffer[..<end]; buffer.removeSubrange(...end)
    guard let m = try? JSONDecoder().decode(GuardMessage.self, from: line) else { continue }
    switch m {
    case .hold(let n): net = n; arm()
    case .release: exit(0)
    }
  }
}
input.resume()
dispatchMain()
