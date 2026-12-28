import Foundation
import SunmillCore
import SunmillDesk
import os

/// Starts and feeds the small process that undoes risky changes if Sunmill disappears.
final class SafetyHelper: SafetyNetHolder {
  private var process: Process?, pipe: Pipe?, last: SafetyNet?

  func hold(_ net: SafetyNet) -> Bool {
    if net == last, process?.isRunning == true { return true }
    if process?.isRunning != true { launch() }
    guard process?.isRunning == true else { return false }
    last = net; return send(.hold(net))
  }
  func release() {
    guard process != nil else { return }
    send(.release); try? pipe?.fileHandleForWriting.close()
    process = nil; pipe = nil; last = nil
  }

  private func launch() {
    let url = Bundle.main.bundleURL.appending(path: "Contents/Helpers/sunmill-guard")
    let p = Process(), i = Pipe()
    p.executableURL = url; p.standardInput = i; p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
    do { try p.run(); process = p; pipe = i } catch {
      DeskEngine.reportMissingHelper(error)
    }
  }
  @discardableResult private func send(_ m: GuardMessage) -> Bool {
    guard var d = try? JSONEncoder().encode(m), let h = pipe?.fileHandleForWriting else { return false }
    d.append(0x0A)
    do { try h.write(contentsOf: d); return true } catch { return false }
  }
}

extension DeskEngine {
  static func reportMissingHelper(_ e: Error) { Logger(subsystem: "io.github.mateuszhoffman.sunmill", category: "safety").fault("helper missing: \(e.localizedDescription, privacy: .public)") }
}
