import CoreGraphics
import Foundation
import SunmillCore
import SunmillHardware
import Observation

/// One display on the desk, as the interface sees it.
@MainActor @Observable public final class Screen: Identifiable {
  public enum LightSource: Sendable { case monitor, apple, software }

  public let id: UUID
  public internal(set) var live: LiveDisplay
  public internal(set) var title: String
  public internal(set) var certainty: Certainty
  /// Where the light is meant to be. Follows the hand at once; the monitor catches up behind it.
  public internal(set) var light: Double = 1
  public internal(set) var lightSource: LightSource = .software
  public internal(set) var headroom: Double = 1
  /// Nil when the monitor reports no volume control.
  public internal(set) var volume: Double?
  public internal(set) var muted = false
  public internal(set) var input: Int?
  public internal(set) var inputs: [MonitorLink.Input] = []
  public internal(set) var choices: [SizeChoice] = []
  /// Set when the monitor was asked for a value and did not take it.
  public internal(set) var complaint: String?

  /// Contrast, sharpness and the color channels, each from 0 to 1. Only what the monitor answered to.
  public internal(set) var dials: [MonitorLink.Control: Double] = [:]
  public internal(set) var colorPreset: Int?
  public internal(set) var colorPresets: [Int] = []
  public internal(set) var canStandBy = false
  public internal(set) var isBlack = false
  @ObservationIgnored var dialMax: [MonitorLink.Control: Int] = [:]
  /// The highest value each dial accepts. Some monitors report 0 to 255 and take 0 to 100.
  @ObservationIgnored var dialScale: [MonitorLink.Control: Int] = [:]
  @ObservationIgnored var dialsLearning: Set<MonitorLink.Control> = []
  @ObservationIgnored var hasDials = false

  @ObservationIgnored var link: (any MonitorDials)?
  @ObservationIgnored var brightnessMax = 100
  /// The highest brightness the monitor accepts, once that is known. Some report 0 to 255 and take 0 to 100.
  @ObservationIgnored var brightnessScale: Int?
  /// True once it is settled whether this display has a backlight of its own to set.
  @ObservationIgnored var knowsSource = false
  func backlight(_ l: Double) -> Int { Int((min(max(l, 0), 1) * Double(brightnessScale ?? min(brightnessMax, 100))).rounded()) }
  @ObservationIgnored var volumeMax = 100
  public internal(set) var checked = false
  /// Questions in a row this monitor did not answer.
  @ObservationIgnored var silent = 0

  init(id: UUID, live: LiveDisplay, title: String, certainty: Certainty) {
    self.id = id; self.live = live; self.title = title; self.certainty = certainty
  }

  /// The display windows actually live on: the hidden screen while full size is on, otherwise the panel.
  public var drawID: CGDirectDisplayID { live.mirrorOf ?? live.id }
  public var canBoost: Bool { headroom > 1.05 }
  public var currentChoice: SizeChoice { SizeLadder.describe(live.size, panel: live.panel) }
  /// Dimming is software when the monitor cannot do it, or below its lowest backlight.
  public var isSoftwareDimmed: Bool { light < 0 || lightSource == .software }

  var state: DisplayState {
    DisplayState(origin: Spot(Int(live.bounds.minX), Int(live.bounds.minY)), size: live.size, rotation: live.rotation,
                 light: checked ? light : nil, volume: volume, muted: muted, colorProfile: live.colorProfile)
  }
}

/// A short, plain message for the footer of the panel. There are no pop-ups.
public struct Notice: Equatable, Identifiable, Sendable {
  public enum Kind: Sendable { case good, info, problem }
  public enum Action: Sendable, Equatable { case whichIsWhich, reconnect(UUID), useHabit, improve(UUID), allowKeys }
  public var id = UUID()
  public var kind: Kind
  public var text: String
  public var action: Action?
  public static func == (a: Self, b: Self) -> Bool { a.kind == b.kind && a.text == b.text && a.action == b.action }
}
