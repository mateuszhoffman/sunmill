import AppKit
import Foundation
import SunmillCore
import SunmillHardware

func ask(_ r: Request) -> Reply? {
  let fd = socket(AF_UNIX, SOCK_STREAM, 0); guard fd >= 0 else { return nil }
  defer { close(fd) }
  var a = sockaddr_un(); a.sun_family = sa_family_t(AF_UNIX)
  let path = Array(Paths.socket.path.utf8CString)
  guard path.count <= MemoryLayout.size(ofValue: a.sun_path) else { return nil }
  withUnsafeMutableBytes(of: &a.sun_path) { d in path.withUnsafeBytes { d.copyMemory(from: $0) } }
  let ok = withUnsafePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
  guard ok == 0, var out = try? JSONEncoder().encode(r) else { return nil }
  out.append(0x0A)
  guard out.withUnsafeBytes({ write(fd, $0.baseAddress, $0.count) }) == out.count else { return nil }
  var data = Data(), b = [UInt8](repeating: 0, count: 4096)
  while true { let n = read(fd, &b, b.count); if n <= 0 { break }; data.append(contentsOf: b[0..<n]) }
  return try? JSONDecoder().decode(Reply.self, from: data)
}

func finish(_ r: Reply?) -> Never {
  guard let r else { FileHandle.standardError.write(Data("Sunmill is not running. Open it and try again.\n".utf8)); exit(2) }
  print(r.text); exit(r.ok ? 0 : 1)
}

let args = Array(CommandLine.arguments.dropFirst())
switch args.first {
case nil, "help", "-h", "--help": print(Command.help); exit(0)
case "mcp": Assistant.run()
case "rescue":
  if let r = ask(Request(.rescue)) { finish(r) }
  print(Rescue.run(brightens: true).joined(separator: "\n")); exit(0)
default:
  if let r = Command.parse(args) { finish(ask(r)) }
  FileHandle.standardError.write(Data((Command.help + "\n").utf8)); exit(64)
}
