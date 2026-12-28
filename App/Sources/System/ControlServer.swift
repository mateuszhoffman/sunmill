import Foundation
import SunmillCore

/// Answers the command line tool over a private socket in the user's own folder. Sleeps until someone connects.
final class ControlServer {
  private var source: DispatchSourceRead?, fd: Int32 = -1
  private let answer: @MainActor (Request) async -> Reply

  init(_ answer: @escaping @MainActor (Request) async -> Reply) {
    self.answer = answer
    signal(SIGPIPE, SIG_IGN)
    try? FileManager.default.createDirectory(at: Paths.support, withIntermediateDirectories: true)
    let path = Paths.socket.path; unlink(path)
    fd = socket(AF_UNIX, SOCK_STREAM, 0); guard fd >= 0 else { return }
    var a = sockaddr_un(); a.sun_family = sa_family_t(AF_UNIX)
    let bytes = Array(path.utf8CString); guard bytes.count <= MemoryLayout.size(ofValue: a.sun_path) else { return }
    withUnsafeMutableBytes(of: &a.sun_path) { d in bytes.withUnsafeBytes { d.copyMemory(from: $0) } }
    let bound = withUnsafePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
    guard bound == 0, listen(fd, 4) == 0 else { close(fd); fd = -1; return }
    chmod(path, 0o600)
    let s = DispatchSource.makeReadSource(fileDescriptor: fd, queue: .main), listener = fd
    s.setEventHandler { [weak self] in
      let c = accept(listener, nil, nil); guard c >= 0 else { return }
      MainActor.assumeIsolated { self?.serve(c) }
    }
    s.resume(); source = s
  }

  private func serve(_ c: Int32) {
    var wait = timeval(tv_sec: 2, tv_usec: 0); setsockopt(c, SOL_SOCKET, SO_RCVTIMEO, &wait, socklen_t(MemoryLayout<timeval>.size))
    Task.detached { [answer] in
      defer { close(c) }
      var data = Data(), b = [UInt8](repeating: 0, count: 2048)
      while data.count < 16_384, !data.contains(0x0A) { let n = read(c, &b, b.count); if n <= 0 { break }; data.append(contentsOf: b[0..<n]) }
      guard let end = data.firstIndex(of: 0x0A), let r = try? JSONDecoder().decode(Request.self, from: data[..<end]) else { return }
      let reply = await answer(r)
      if let out = try? JSONEncoder().encode(reply) { _ = out.withUnsafeBytes { write(c, $0.baseAddress, $0.count) } }
    }
  }
  func stop() { source?.cancel(); if fd >= 0 { close(fd) }; unlink(Paths.socket.path) }
}
