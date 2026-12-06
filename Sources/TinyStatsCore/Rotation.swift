import Foundation

// MARK: - Bands

/// Severity band for a readout in the Rotate layout. `none` covers low, mid and unbanded
/// readouts: colour speaks only from mid-high up, by the approved round-5 design.
public enum RotateBand: Int, Comparable, Sendable, Equatable {
  case none = 0
  case midHigh = 1
  case high = 2

  public static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
  public var isElevated: Bool { self != .none }

  public var title: String {
    switch self {
    case .none: "Normal"
    case .midHigh: "Mid-high"
    case .high: "High"
    }
  }
}

/// One module's hysteresis state. Rising into a higher band needs its condition sustained
/// for `sustain` seconds of monotonic time; leaving needs the value below the band's exit
/// line (its entry threshold minus the module's recovery margin, or any lower state for
/// categorical sources) for the same `sustain`. A missing reading clears a pending onset
/// but never counts as recovery, matching the alert engine's semantics.
public struct RotateBandTracker: Sendable, Equatable {
  public var sustain: Double
  private var band: RotateBand = .none
  /// When the sample first met each band's own entry condition without a break. One timer
  /// per threshold: a value swinging across the high line (88/92%) keeps its mid-high
  /// clock running, because it has been at or above that line the whole time.
  private var midHighSince: Double?
  private var highSince: Double?
  private var recoveringSince: Double?

  public init(sustain: Double = 10) {
    self.sustain = sustain
  }

  public var current: RotateBand { band }

  public mutating func reset() {
    band = .none
    midHighSince = nil
    highSince = nil
    recoveringSince = nil
  }

  private func onset(_ target: RotateBand) -> Double? {
    target == .high ? highSince : midHighSince
  }

  private mutating func setOnset(_ target: RotateBand, _ value: Double?) {
    if target == .high { highSince = value } else { midHighSince = value }
  }

  /// `recovering` means the sample is below the current band's exit line.
  public mutating func update(_ sample: RotateBandSample, now: Double) -> RotateBand {
    guard now.isFinite else { return band }
    guard sample.available else {
      midHighSince = nil
      highSince = nil
      recoveringSince = nil
      return band
    }
    for target in [RotateBand.midHigh, .high] {
      if sample.instant >= target {
        if onset(target) == nil { setOnset(target, now) }
      } else {
        setOnset(target, nil)
      }
    }
    if sample.instant > band {
      recoveringSince = nil
      // Promote to the highest band whose own condition has held for the full window.
      for target in [RotateBand.high, .midHigh] where target > band {
        if let since = onset(target), now >= since + sustain {
          band = target
          break
        }
      }
    } else if sample.instant < band, sample.recovering {
      if recoveringSince == nil { recoveringSince = now }
      if let since = recoveringSince, now >= since + sustain {
        band = sample.instant
        recoveringSince = nil
      }
    } else {
      // Inside the hold region (at the band, or above the exit line): hold the band and
      // drop any pending recovery.
      recoveringSince = nil
    }
    // Onsets at or below the held band are spent.
    for target in [RotateBand.midHigh, .high] where target <= band { setOnset(target, nil) }
    return band
  }

  /// Continuous thresholds such as CPU/GPU utilization and disk capacity.
  /// `margin` is the recovery margin in the value's own unit: a band is left only after
  /// the value stayed below its entry line minus `margin` for `sustain` seconds.
  public mutating func updateContinuous(
    _ value: Double?, midHigh: Double, high: Double, margin: Double, now: Double,
    inverted: Bool = false
  ) -> RotateBand {
    guard let value, value.isFinite else {
      return update(.init(instant: .none, available: false, recovering: false), now: now)
    }
    let instant: RotateBand
    let recovering: Bool
    if inverted {
      // Lower is worse (battery level): entry lines are ceilings, exit lines add margin.
      instant = value <= high ? .high : value <= midHigh ? .midHigh : .none
      let exitLine = band == .high ? high + margin : midHigh + margin
      recovering = band.isElevated && value > exitLine
    } else {
      instant = value >= high ? .high : value >= midHigh ? .midHigh : .none
      let exitLine = band == .high ? high - margin : midHigh - margin
      recovering = band.isElevated && value < exitLine
    }
    return update(.init(instant: instant, available: true, recovering: recovering), now: now)
  }

  /// Categorical states such as memory pressure and thermal state. Recovery needs any
  /// lower state sustained for `sustain` seconds.
  public mutating func updateCategorical(
    _ instant: RotateBand, available: Bool, now: Double
  ) -> RotateBand {
    let recovering = instant < band
    return update(
      .init(instant: instant, available: available, recovering: recovering), now: now)
  }
}

public struct RotateBandSample: Sendable, Equatable {
  public var instant: RotateBand
  public var available: Bool
  public var recovering: Bool

  public init(instant: RotateBand, available: Bool, recovering: Bool) {
    self.instant = instant
    self.available = available
    self.recovering = recovering
  }
}

/// Evaluates every banded readout from one snapshot, on the sampler's monotonic clock.
/// Network, Time and Weather are unbanded by design. All thresholds and recovery margins
/// follow the approved round-5 proposal: CPU and GPU utilization enter at 75% (mid-high)
/// and 90% (high) sustained 10 s and leave 5 points below the entry line sustained 10 s;
/// memory follows the kernel pressure states; the startup disk enters at 90%/95% used and
/// leaves 2 points below the entry line; sensors follow the OS thermal state; Power bands
/// exist only on battery, entering at 20% (mid-high) and 10% (high) and leaving 3 points
/// above the entry line sustained 10 s.
public struct RotateBandEngine: Sendable {
  private var cpu = RotateBandTracker()
  private var gpu = RotateBandTracker()
  private var disk = RotateBandTracker()
  private var memory = RotateBandTracker()
  private var thermal = RotateBandTracker()
  private var power = RotateBandTracker()
  /// The last source an internal battery reading confirmed, so a failed read on a laptop
  /// keeps the source it had.
  private var lastSource: PowerSourceKind?

  public init() {}

  public mutating func evaluate(_ snapshot: Snapshot, now: Double) -> [Module: RotateBand] {
    var bands: [Module: RotateBand] = [
      .network: .none, .clock: .none, .weather: .none, .overview: .none,
    ]
    bands[.cpu] = cpu.updateContinuous(
      snapshot.cpu?.usage, midHigh: 75, high: 90, margin: 5, now: now)
    bands[.gpu] = gpu.updateContinuous(
      snapshot.gpus.compactMap(\.usage).max(), midHigh: 75, high: 90, margin: 5, now: now)
    bands[.memory] = memory.updateCategorical(
      Self.memoryBand(snapshot.memory), available: snapshot.memory != nil, now: now)
    bands[.disks] = disk.updateContinuous(
      snapshot.startupVolume?.percent, midHigh: 90, high: 95, margin: 2, now: now)
    bands[.sensors] = thermal.updateCategorical(
      Self.thermalBand(snapshot.thermalState), available: true, now: now)
    bands[.battery] = evaluatePower(snapshot.batteries, now: now)
    return bands
  }

  private static func memoryBand(_ memory: MemoryReading?) -> RotateBand {
    switch memory?.pressure {
    case 4: .high
    case 2: .midHigh
    default: .none
    }
  }

  private static func thermalBand(_ state: String) -> RotateBand {
    switch state.lowercased() {
    case "critical": .high
    case "fair", "serious": .midHigh
    default: .none
    }
  }

  /// A confirmed AC source (or a Mac that never reported a battery) has no Power band and
  /// recovers an elevated one like any lower state. On battery the level bands; an empty
  /// list or invalid percent while last known on battery is a failed read, which is a
  /// missing reading: it clears a pending onset and never counts as recovery.
  private mutating func evaluatePower(_ batteries: [BatteryReading], now: Double) -> RotateBand {
    if let confirmed = PowerSourceKind.confirmed(batteries) { lastSource = confirmed }
    switch PowerSourceKind.current(batteries, lastKnown: lastSource) {
    case .adapter:
      return power.updateCategorical(.none, available: true, now: now)
    case .battery:
      let level = batteries.first.flatMap { reading -> Double? in
        reading.percent.isFinite && (0...100).contains(reading.percent) ? reading.percent : nil
      }
      return power.updateContinuous(
        level, midHigh: 20, high: 10, margin: 3, now: now, inverted: true)
    }
  }

  /// The Power glyph's low face: on battery at 20% or below the slot never shows a fuller
  /// battery than the number (round-6 Q12, as designed in the round-5 mockups).
  public static func powerUsesLowFace(_ batteries: [BatteryReading]) -> Bool {
    guard let battery = batteries.first, !battery.externalPower else { return false }
    return battery.percent.isFinite && battery.percent <= 20
  }
}

// MARK: - Rotation

public struct RotateCut: Equatable, Sendable {
  public var from: Module
  public var to: Module
  /// The last → first cut crossfades in place instead of advancing.
  public var wraps: Bool

  public init(from: Module, to: Module, wraps: Bool) {
    self.from = from
    self.to = to
    self.wraps = wraps
  }
}

/// Rotation state for the Rotate layout's single slot. The dwell is about 4 seconds,
/// advanced only by the caller's existing sampler ticks: a tick cuts at the first
/// opportunity at which at least `dwell` seconds of monotonic time have elapsed since
/// the last cut (with 5 s or 10 s cadence that is every tick). Unavailable readouts are
/// skipped and get no dot; Overview is excluded by the caller. While `frozen` (pointer
/// over the item, or the summary dropdown open) no cut is made and the dwell clock keeps
/// running, so the rotation resumes on the first eligible tick after unfreezing.
public struct RotateAdvancer: Sendable, Equatable {
  public static let dwell: Double = 4

  public private(set) var current: Module?
  private var lastCutAt: Double?

  public init() {}

  /// One sampler tick. `order` is the enabled menu-bar order; `unavailable` readouts are
  /// skipped for that turn. The first tick shows the first available readout without a
  /// cut. A readout that left the enabled order entirely is replaced silently.
  public mutating func tick(
    order: [Module], unavailable: Set<Module>, now: Double, frozen: Bool
  ) -> RotateCut? {
    // Overview is never a readout; filter defensively so it can never rotate.
    let order = order.filter { $0 != .overview }
    let cycle = order.filter { !unavailable.contains($0) }
    guard !cycle.isEmpty, now.isFinite else { return nil }
    guard let showing = current, order.contains(showing) else {
      // First display, or the current readout was removed from the menu bar.
      current = cycle.first
      lastCutAt = now
      return nil
    }
    guard !frozen else { return nil }
    guard let lastCutAt, now >= lastCutAt + Self.dwell else {
      if self.lastCutAt == nil { self.lastCutAt = now }
      return nil
    }
    guard cycle.count > 1 else {
      self.lastCutAt = now
      return nil
    }
    let position = order.firstIndex(of: showing)!
    var next: Module?
    for offset in 1...order.count {
      let candidate = order[(position + offset) % order.count]
      if !unavailable.contains(candidate) {
        next = candidate
        break
      }
    }
    guard let next else { return nil }
    self.lastCutAt = now
    // Wrap detection follows the enabled order: moving to an earlier readout is the
    // last → first crossfade.
    let wraps = order.firstIndex(of: next)! < position
    current = next
    return RotateCut(from: showing, to: next, wraps: wraps)
  }
}

// MARK: - Slot plan

public enum RotateDotRow: Equatable, Sendable {
  /// Readouts before the current one, in rotation order (drawn above the icon).
  case top
  /// Readouts after the current one (drawn below the icon).
  case bottom
}

/// Semantic colour for a waiting dot. Grey dots fade with rotation distance; elevated
/// dots ignore the ramp: always the full muted tan or rose, never smaller than the floor.
public enum RotateMarkColor: Equatable, Sendable {
  case ink(alpha: Double)
  case waiting(RotateBand)
}

public struct RotateDot: Equatable, Sendable {
  public var row: RotateDotRow
  /// Slot in the shared track, 0..<trackSlots.
  public var slot: Int
  /// Centre x in slot-local points (0 = the icon column's leading edge).
  public var x: Double
  /// Rotation distance from the icon, clamped to 1...4.
  public var distance: Int
  /// The visible readout plus, for an edge dot, every hidden readout beyond it.
  public var members: [Module]
  public var diameter: Double
  public var color: RotateMarkColor
  public var isEdge: Bool { members.count > 1 }

  /// The worst severity carried by this dot (itself plus hidden members).
  public func worstBand(_ bands: [Module: RotateBand]) -> RotateBand {
    members.map { bands[$0] ?? .none }.max() ?? .none
  }
}

/// Approved round-5 geometry, in points of the 24 pt menu bar.
public enum RotateSlotMetrics: Sendable {
  /// Leading column: 0.5 lead + 13 icon + 1.5 gap; never changes between readouts.
  public static let leadingColumn: Double = 15
  public static let trailingPadding: Double = 4
  public static let iconSize: Double = 13
  public static let iconCenterX: Double = 7
  /// Row centres sit 3.1 pt from the bar's edges (y 3.1 and 20.9 in a 24 pt bar); the
  /// product snaps them to backing pixels (y 3 and 21 at 1×).
  public static let rowInset: Double = 3.1
  public static let rowCap = 4
  public static let slotPitch: Double = 3.6
  /// Diameter by rotation distance 1...4.
  public static let diameters = [2.2, 2.0, 1.8, 1.6]
  /// An elevated waiting dot never drops below 2.0 pt.
  public static let elevatedFloor: Double = 2.0
  /// Grey ink opacity by distance 1...4; Increase Contrast uses the second ramp.
  public static let inkAlpha = [0.36, 0.31, 0.26, 0.22]
  public static let inkAlphaContrast = [0.60, 0.55, 0.50, 0.46]
}

/// The resting dot rows for one position of the rotation: one plan per state, the exact
/// port of the approved renderer's `layout()`. Both rows share one track of at most four
/// slots inside the icon's 13 pt width: the top row fills it from the left (its nearest,
/// rightmost dot directly above the slot the outgoing icon takes) and the bottom row from
/// the right (its nearest, leftmost dot directly below that same slot). The first
/// readout's top row and the last readout's bottom row are empty. Above five readouts
/// each row is capped at the four nearest and the outermost (edge) dot stands for itself
/// and every hidden readout beyond it, carrying their worst severity.
public struct RotateSlotPlan: Equatable, Sendable {
  public var cycle: [Module]
  public var index: Int
  public var trackSlots: Int
  public var pitch: Double
  public var dots: [RotateDot]

  public var current: Module { cycle[index] }

  public static func plan(
    order: [Module], unavailable: Set<Module>, current: Module,
    bands: [Module: RotateBand], increaseContrast: Bool = false
  ) -> Self {
    // The icon is always in the layout, even in the mid-dwell edge case where the
    // current readout's own value just went missing.
    var cycle = order.filter { !unavailable.contains($0) }
    if !cycle.contains(current) {
      cycle.insert(current, at: min(order.firstIndex(of: current) ?? 0, cycle.count))
    }
    let index = cycle.firstIndex(of: current) ?? 0
    let before = Array(cycle[..<index])
    let after = Array(cycle[(index + 1)...])
    let slots = min(cycle.count - 1, RotateSlotMetrics.rowCap)
    let pitch =
      slots > 1
      ? min(
        RotateSlotMetrics.slotPitch,
        (RotateSlotMetrics.iconSize - RotateSlotMetrics.diameters[0]) / Double(slots - 1))
      : 0

    func style(members: [Module], distance: Int) -> (diameter: Double, color: RotateMarkColor) {
      let clamped = min(max(distance, 1), RotateSlotMetrics.rowCap) - 1
      let worst = members.map { bands[$0] ?? .none }.max() ?? .none
      if worst.isElevated {
        return (
          max(RotateSlotMetrics.diameters[clamped], RotateSlotMetrics.elevatedFloor),
          .waiting(worst)
        )
      }
      let ramp =
        increaseContrast
        ? RotateSlotMetrics.inkAlphaContrast : RotateSlotMetrics.inkAlpha
      return (RotateSlotMetrics.diameters[clamped], .ink(alpha: ramp[clamped]))
    }

    func slotX(_ slot: Int) -> Double {
      RotateSlotMetrics.iconCenterX
        + (Double(slot) - Double(slots - 1) / 2) * pitch
    }

    var dots: [RotateDot] = []
    let visibleTop = min(before.count, slots)
    for slot in 0..<visibleTop {
      let boundary = before.count - visibleTop + slot
      let members =
        slot == 0 && before.count > visibleTop
        ? Array(before[...boundary]) : [before[boundary]]
      let (diameter, color) = style(members: members, distance: visibleTop - slot)
      dots.append(
        .init(
          row: .top, slot: slot, x: slotX(slot), distance: visibleTop - slot,
          members: members, diameter: diameter, color: color))
    }
    let visibleBottom = min(after.count, slots)
    for position in 0..<visibleBottom {
      let slot = slots - visibleBottom + position
      let members =
        position == visibleBottom - 1 && after.count > visibleBottom
        ? Array(after[position...]) : [after[position]]
      let (diameter, color) = style(members: members, distance: position + 1)
      dots.append(
        .init(
          row: .bottom, slot: slot, x: slotX(slot), distance: position + 1,
          members: members, diameter: diameter, color: color))
    }
    return Self(cycle: cycle, index: index, trackSlots: slots, pitch: pitch, dots: dots)
  }

  /// The outermost dot of a fully capped row, or nil. The edge is owned by its slot, not
  /// by a readout: on a cut it stays in place and only recolours, while readouts peel out
  /// of it or merge into it.
  public func edgeDot(in row: RotateDotRow) -> RotateDot? {
    guard dots.filter({ $0.row == row }).count == RotateSlotMetrics.rowCap else { return nil }
    return row == .top ? dots.first { $0.row == .top } : dots.last { $0.row == .bottom }
  }

  /// The dot a readout owns in this plan (its own dot, or the shared edge slot when the
  /// readout is hidden inside it).
  public func dot(for module: Module) -> RotateDot? {
    dots.first { $0.members.contains(module) }
  }
}
