import AppKit
import SunmillCore
import ScreenCaptureKit
import Vision

/// The live picture of one display. macOS sends a frame only when something on it changed.
nonisolated final class ScreenFeed: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
  struct Cover: Equatable, Sendable { var box: CGRect, kind: PrivateText.Kind }
  private let queue = DispatchQueue(label: "io.github.mateuszhoffman.sunmill.feed", qos: .userInteractive), eyes = DispatchQueue(label: "io.github.mateuszhoffman.sunmill.read", qos: .userInitiated)
  private let onFrame: @MainActor (IOSurface) -> Void, onCovers: @MainActor ([Cover], Duration) -> Void, onEnd: @MainActor (String) -> Void
  private var stream: SCStream?
  // Touched only on `queue`.
  private var last: CVPixelBuffer?, reads = false, lastLook = ContinuousClock.now - .seconds(1), isReading = false, isStale = false, isWaiting = false

  init(onFrame: @escaping @MainActor (IOSurface) -> Void, onCovers: @escaping @MainActor ([Cover], Duration) -> Void, onEnd: @escaping @MainActor (String) -> Void) {
    self.onFrame = onFrame; self.onCovers = onCovers; self.onEnd = onEnd
  }

  func start(_ display: CGDirectDisplayID, width: Int, height: Int) async throws { try await start(Self.source(display), Setup(width: width, height: height)) }
  func start(_ from: Source, _ how: Setup) async throws {
    let s = SCStream(filter: from.filter, configuration: how.made, delegate: self)
    try s.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
    try await s.startCapture(); stream = s
  }
  func change(_ how: Setup) async { try? await stream?.updateConfiguration(how.made) }
  struct Setup: Sendable {
    var width: Int, height: Int, fps = 60, pointer = true
    var made: SCStreamConfiguration {
      let c = SCStreamConfiguration()
      c.width = width; c.height = height; c.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(fps)); c.pixelFormat = kCVPixelFormatType_32BGRA; c.showsCursor = pointer; c.queueDepth = 4
      return c
    }
  }
  /// What to show. The filter never changes once made, so it may cross threads.
  struct Source: @unchecked Sendable { let filter: SCContentFilter }
  static func source(_ display: CGDirectDisplayID) async throws -> Source {
    let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
    guard let d = content.displays.first(where: { $0.displayID == display }) else { throw Problem.notFound }
    // Sunmill's own windows are left out, so what it covers for the audience stays readable here.
    let me = content.applications.filter { $0.processID == getpid() }
    return Source(filter: SCContentFilter(display: d, excludingApplications: me, exceptingWindows: []))
  }
  func stop() async { let s = stream; stream = nil; try? await s?.stopCapture() }
  enum Problem: LocalizedError { case notFound; var errorDescription: String? { "macOS did not list the shared screen." } }

  /// Turns the reading of text on or off. Reading happens on this Mac, on the Neural Engine where there is one.
  func read(_ on: Bool) { queue.async { self.reads = on; if on { self.look() } else { Task { @MainActor in self.onCovers([], .zero) } } } }
  /// The newest picture, with the private details in that very picture. The live screen may have moved on by the time it is shown.
  func still(_ done: @escaping @MainActor (CGImage?, [Cover]) -> Void) {
    queue.async {
      nonisolated(unsafe) let last = self.last
      self.eyes.async {
        let i = last.flatMap { b in CIContext().createCGImage(CIImage(cvPixelBuffer: b), from: CGRect(x: 0, y: 0, width: CVPixelBufferGetWidth(b), height: CVPixelBufferGetHeight(b))) }
        let found = last.map(Self.covers) ?? []
        Task { @MainActor in done(i, found) }
      }
    }
  }
  private static func covers(in picture: CVPixelBuffer) -> [Cover] {
    let r = VNRecognizeTextRequest()
    r.recognitionLevel = .accurate; r.usesLanguageCorrection = false; r.minimumTextHeight = 0.008
    try? VNImageRequestHandler(cvPixelBuffer: picture).perform([r])
    var out: [Cover] = []
    for line in r.results ?? [] {
      guard let words = line.topCandidates(1).first else { continue }
      for f in PrivateText.find(in: words.string) {
        let b = (try? words.boundingBox(for: f.range))?.boundingBox ?? line.boundingBox
        out.append(Cover(box: CoverBox.fromRecognition(b), kind: f.kind))
      }
    }
    return out
  }

  func stream(_ s: SCStream, didOutputSampleBuffer b: CMSampleBuffer, of type: SCStreamOutputType) {
    guard type == .screen, let info = (CMSampleBufferGetSampleAttachmentsArray(b, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]])?.first,
          (info[.status] as? Int).flatMap(SCFrameStatus.init) == .complete, let p = b.imageBuffer, let surface = CVPixelBufferGetIOSurface(p)?.takeUnretainedValue() else { return }
    last = p
    let s = unsafeBitCast(surface, to: IOSurface.self)
    Task { @MainActor in self.onFrame(s) }
    // A moving pointer repaints a small patch, and so does one typed digit. Small changes are read too, but once a second at most.
    let dirty = (info[.dirtyRects] as? [[String: Any]])?.compactMap { CGRect(dictionaryRepresentation: $0 as CFDictionary) }.reduce(0) { $0 + $1.width * $1.height } ?? .infinity
    if reads { if dirty > 4_000 { look() } else if dirty > 0 { lookSoon() } }
  }
  func stream(_ s: SCStream, didStopWithError e: any Error) { let t = e.localizedDescription; Task { @MainActor in self.onEnd(t) } }

  private func lookSoon() {
    guard !isWaiting else { return }
    isWaiting = true
    let since = ContinuousClock.now - lastLook, wait = max(0.3, 1 - Double(since.components.seconds) - Double(since.components.attoseconds) / 1e18)
    queue.asyncAfter(deadline: .now() + wait) { self.isWaiting = false; if self.reads { self.look() } }
  }
  /// Reads the newest picture. While one is being read, later ones wait and only the last of them counts.
  private func look() {
    guard let p = last else { return }
    if isReading { isStale = true; return }
    // Five looks a second at most: a playing video changes every frame and has nothing new to say each time.
    let wait = .milliseconds(200) - (ContinuousClock.now - lastLook)
    if wait > .zero { isReading = true; queue.asyncAfter(deadline: .now() + Double(wait.components.attoseconds) / 1e18) { self.isReading = false; if self.reads { self.look() } }; return }
    lastLook = .now; isReading = true; isStale = false
    nonisolated(unsafe) let picture = p
    eyes.async {
      let t = ContinuousClock.now, found = Self.covers(in: picture), took = ContinuousClock.now - t
      Task { @MainActor in self.onCovers(found, took) }
      self.queue.async { self.isReading = false; if self.isStale, self.reads { self.look() } }
    }
  }
}
