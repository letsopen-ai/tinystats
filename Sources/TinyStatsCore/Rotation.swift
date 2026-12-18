import Foundation

// MARK: - Bands

/// Severity band for a readout in the Intelligent layout. `none` covers low, mid and unbanded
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

/// Rotation state for the Intelligent layout's single slot. The dwell is about 4 seconds,
/// advanced only by the caller's existing sampler ticks: a tick cuts at the first
/// opportunity at which at least `dwell` seconds of monotonic time have elapsed since
/// the last cut (with 5 s or 10 s cadence that is every tick). Unavailable readouts are
/// skipped and get no dot; Overview is excluded by the caller. While `frozen` (pointer
/// over the item, or the summary dropdown open) no cut is made and the dwell clock keeps
/// running, so the rotation resumes on the first eligible tick after unfreezing.
///
/// Anomaly priority: when one or more enabled/available readouts carry an elevated
/// (`midHigh` or `high`) band, the slot enters attention mode. An elevated readout that
/// appears while a normal readout is showing preempts at the next sampler tick without
/// waiting for the normal dwell; elevated readouts stay on screen while elevated and
/// rotate among themselves at the normal dwell, highest severity first with ties in
/// menu-bar order. When no available elevated readout remains, normal rotation resumes
/// from the readout on screen. Missing/unavailable elevated readouts are not shown and
/// never count as recovery (the band engine owns that hysteresis).
public struct RotateAdvancer: Sendable, Equatable {
  public static let dwell: Double = 4

  public private(set) var current: Module?
  /// Index into the module/readout order supplied on the last tick or scroll step.
  /// Duplicate modules (multiple custom clock entries) therefore remain distinct turns.
  public private(set) var currentIndex: Int?
  /// Outgoing index for the most recent cut, so a duplicate clock can animate its own
  /// outgoing content to its own incoming content.
  public private(set) var previousIndex: Int?
  private var lastCutAt: Double?

  public init() {}

  private static func availableIndices(order: [Module], unavailable: Set<Module>) -> [Int] {
    order.indices.filter { !unavailable.contains(order[$0]) }
  }

  private static func elevatedIndices(
    order: [Module], available: [Int], bands: [Module: RotateBand]
  ) -> [Int] {
    available.filter { (bands[order[$0]] ?? .none).isElevated }
      .sorted { left, right in
        let leftBand = bands[order[left]] ?? .none
        let rightBand = bands[order[right]] ?? .none
        if leftBand != rightBand { return leftBand > rightBand }
        return left < right
      }
  }

  private mutating func resolvedCurrentIndex(in order: [Module]) -> Int? {
    if let index = currentIndex, order.indices.contains(index), let current,
      order[index] == current
    {
      return index
    }
    guard let current, let index = order.firstIndex(of: current) else { return nil }
    currentIndex = index
    return index
  }

  private mutating func start(
    order: [Module], available: [Int], elevated: [Int], now: Double
  ) -> RotateCut? {
    let index = elevated.first ?? available.first
    currentIndex = index
    current = index.map { order[$0] }
    previousIndex = nil
    lastCutAt = now
    return nil
  }

  /// One sampler tick using bands. Kept as a separate overload so pure normal rotation
  /// remains independently testable.
  public mutating func tick(
    order: [Module], unavailable: Set<Module>, bands: [Module: RotateBand], now: Double,
    frozen: Bool
  ) -> RotateCut? {
    // Overview is never a readout; filter defensively so it can never rotate.
    let order = order.filter { $0 != .overview }
    let available = Self.availableIndices(order: order, unavailable: unavailable)
    guard !available.isEmpty, now.isFinite else { return nil }
    let elevated = Self.elevatedIndices(order: order, available: available, bands: bands)
    guard let showingIndex = resolvedCurrentIndex(in: order) else {
      // First display, or the current readout was removed from the menu bar.
      return start(order: order, available: available, elevated: elevated, now: now)
    }
    guard !frozen else { return nil }
    let from = order[showingIndex]
    if !elevated.isEmpty {
      guard let lastCutAt else {
        self.lastCutAt = now
        return nil
      }
      // A newly elevated (or unavailable elevated) readout is never left on screen
      // while normal rotation shows it: preempt immediately on this tick.
      if !elevated.contains(showingIndex) {
        let nextIndex = elevated[0]
        let next = order[nextIndex]
        self.lastCutAt = now
        previousIndex = showingIndex
        currentIndex = nextIndex
        current = next
        return RotateCut(from: from, to: next, wraps: nextIndex < showingIndex)
      }
      guard now >= lastCutAt + Self.dwell else { return nil }
      guard elevated.count > 1 else {
        self.lastCutAt = now
        return nil
      }
      let position = elevated.firstIndex(of: showingIndex)!
      let nextIndex = elevated[(position + 1) % elevated.count]
      let next = order[nextIndex]
      self.lastCutAt = now
      previousIndex = showingIndex
      currentIndex = nextIndex
      current = next
      return RotateCut(from: from, to: next, wraps: nextIndex < showingIndex)
    }
    guard let lastCutAt, now >= lastCutAt + Self.dwell else {
      if self.lastCutAt == nil { self.lastCutAt = now }
      return nil
    }
    guard available.count > 1 else {
      self.lastCutAt = now
      return nil
    }
    var nextIndex: Int?
    for offset in 1...order.count {
      let candidate = (showingIndex + offset) % order.count
      if !unavailable.contains(order[candidate]) {
        nextIndex = candidate
        break
      }
    }
    guard let nextIndex else { return nil }
    let next = order[nextIndex]
    self.lastCutAt = now
    // Wrap detection follows the enabled order: moving to an earlier readout is the
    // last → first crossfade.
    let wraps = nextIndex < showingIndex
    previousIndex = showingIndex
    currentIndex = nextIndex
    current = next
    return RotateCut(from: from, to: next, wraps: wraps)
  }

  public mutating func tick(
    order: [Module], unavailable: Set<Module>, now: Double, frozen: Bool
  ) -> RotateCut? {
    tick(order: order, unavailable: unavailable, bands: [:], now: now, frozen: frozen)
  }

  /// Priority list: available enabled elevated modules only, highest severity first and
  /// menu-bar order for ties.
  public static func elevatedPriority(
    order: [Module], cycle: [Module], bands: [Module: RotateBand]
  ) -> [Module] {
    var firstIndex: [Module: Int] = [:]
    for (index, module) in order.enumerated() where firstIndex[module] == nil {
      firstIndex[module] = index
    }
    return cycle.filter { (bands[$0] ?? .none).isElevated }
      .enumerated()
      .sorted { left, right in
        let leftBand = bands[left.element] ?? .none
        let rightBand = bands[right.element] ?? .none
        if leftBand != rightBand { return leftBand > rightBand }
        let leftIndex = firstIndex[left.element] ?? left.offset
        let rightIndex = firstIndex[right.element] ?? right.offset
        if leftIndex != rightIndex { return leftIndex < rightIndex }
        return left.offset < right.offset
      }
      .map(\.element)
  }

  /// Manual browsing (pointer-over scroll): previous/next over every enabled available
  /// readout in menu-bar order, wrapping around and ignoring anomaly priority so the user
  /// can inspect any metric (including each configured custom clock entry). Resets the
  /// dwell timer from `now`; `direction > 0` is next (scroll down), `direction < 0` is
  /// previous (scroll up).
  public mutating func manualStep(
    order: [Module], unavailable: Set<Module>, direction: Int, now: Double
  ) -> RotateCut? {
    guard direction != 0, now.isFinite else { return nil }
    let order = order.filter { $0 != .overview }
    let available = Self.availableIndices(order: order, unavailable: unavailable)
    guard !available.isEmpty else { return nil }
    guard let showingIndex = resolvedCurrentIndex(in: order), available.contains(showingIndex)
    else {
      // Establish a display on the first manual step without pretending to cut.
      let target = direction > 0 ? available.first! : available.last!
      previousIndex = nil
      currentIndex = target
      current = order[target]
      lastCutAt = now
      return nil
    }
    guard available.count > 1 else {
      lastCutAt = now
      return nil
    }
    let position = available.firstIndex(of: showingIndex)!
    let step = direction > 0 ? 1 : -1
    let nextPosition = (position + step + available.count) % available.count
    let nextIndex = available[nextPosition]
    let wraps =
      (direction > 0 && position == available.count - 1)
      || (direction < 0 && position == 0)
    let from = order[showingIndex]
    let next = order[nextIndex]
    lastCutAt = now
    previousIndex = showingIndex
    currentIndex = nextIndex
    current = next
    return RotateCut(from: from, to: next, wraps: wraps)
  }

  /// Reset rotation and dwell state (leaving/entering Intelligent).
  public mutating func reset() {
    current = nil
    currentIndex = nil
    previousIndex = nil
    lastCutAt = nil
  }
}

// MARK: - Scroll gesture gate

public enum RotateScrollPhase: Equatable, Sendable {
  case none, began, changed, ended, cancelled
}

/// Pure scroll-wheel/trackpad gesture gate: discrete wheels step once per detent, precise
/// trackpads accumulate a threshold and take at most one step per phased gesture while
/// ignoring momentum. Positive vertical delta (scroll up) is previous (-1); negative
/// (scroll down) is next (+1). No state outside this value and no timer.
public struct RotateScrollGate: Sendable, Equatable {
  public var threshold: Double = 16
  public var debounce: Double = 0.35
  private var accumulated: Double = 0
  private var consumed = false
  private var lastStepAt: Double = -.infinity

  public init(threshold: Double = 16, debounce: Double = 0.35) {
    self.threshold = threshold
    self.debounce = debounce
  }

  public mutating func reset() {
    accumulated = 0
    consumed = false
    lastStepAt = -.infinity
  }

  /// Returns -1 for previous, +1 for next, or nil when the event is ignored.
  public mutating func step(
    deltaY: Double, precise: Bool, phase: RotateScrollPhase, momentum: Bool, timestamp: Double
  ) -> Int? {
    guard deltaY.isFinite, timestamp.isFinite else { return nil }
    // Trackpad/mouse momentum never advances several readouts after one gesture.
    if momentum { return nil }
    if !precise {
      accumulated = 0
      consumed = false
      guard abs(deltaY) > 0 else { return nil }
      lastStepAt = timestamp
      return deltaY > 0 ? -1 : 1
    }
    switch phase {
    case .began:
      accumulated = 0
      consumed = false
    case .ended, .cancelled:
      accumulated = 0
      consumed = false
      return nil
    case .changed, .none:
      break
    }
    accumulated += deltaY
    guard abs(accumulated) >= threshold else { return nil }
    if phase != .none {
      // One step per phased gesture, however far the user swipes.
      guard !consumed else { return nil }
      consumed = true
    } else {
      // Precise deltas without phases (some mice): debounce continuous streams.
      guard timestamp - lastStepAt >= debounce else { return nil }
    }
    let direction = accumulated > 0 ? -1 : 1
    accumulated = 0
    lastStepAt = timestamp
    return direction
  }
}

// MARK: - Slot plan

public enum RotateDotRow: Equatable, Sendable {
  /// Readouts before the current one, drawn above it on the vertical rail.
  case top
  /// Readouts after the current one, drawn below it on the vertical rail.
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
  /// Rotation distance from the current slot, clamped to 1...4.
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

/// Geometry for the Intelligent layout: a slim vertical position rail with at most four
/// dots total (shared by the readouts before/after the current one) and the approved
/// distance-fading values. The face itself uses the full menu-bar height beside the rail.
public enum RotateSlotMetrics: Sendable {
  public static let railCapacity = 4
  /// Slim leading rail reserve (dot centres plus breathing room before the face).
  public static let railReserve: Double = 7
  public static let railCenterX: Double = 3
  public static let trailingPadding: Double = 4
  /// Diameter by rotation distance 1...4.
  public static let diameters = [2.2, 2.0, 1.8, 1.6]
  /// An elevated waiting dot never drops below 2.0 pt.
  public static let elevatedFloor: Double = 2.0
  /// Grey ink opacity by distance 1...4; Increase Contrast uses the second ramp.
  public static let inkAlpha = [0.36, 0.31, 0.26, 0.22]
  public static let inkAlphaContrast = [0.60, 0.55, 0.50, 0.46]
}

/// The resting rail for one position of the rotation. At most four dots share the vertical
/// rail: readouts before the current one sit above it, readouts after it below, each side
/// capped and its outermost dot folding every hidden readout beyond it with their worst
/// severity. The nearest dots keep distance 1 and the approved diameters/opacities.
public struct RotateSlotPlan: Equatable, Sendable {
  public var cycle: [Module]
  public var index: Int
  public var dots: [RotateDot]

  public var current: Module { cycle[index] }

  public static func plan(
    order: [Module], unavailable: Set<Module>, current: Module,
    bands: [Module: RotateBand], increaseContrast: Bool = false,
    currentIndex: Int? = nil
  ) -> Self {
    let available = order.enumerated().filter {
      $0.element != .overview && !unavailable.contains($0.element)
    }
    var cycle = available.map(\.element)
    var currentPosition: Int?
    if current == .overview {
      // Safe fallback when every enabled readout is hidden/unavailable.
      cycle = [.overview]
      currentPosition = 0
    } else if let currentIndex, order.indices.contains(currentIndex),
      order[currentIndex] == current,
      let position = available.firstIndex(where: { $0.offset == currentIndex })
    {
      currentPosition = position
    } else if let position = available.firstIndex(where: { $0.element == current }) {
      currentPosition = position
    } else {
      // The readout on screen during a mid-dwell missing reading stays on the rail.
      let position = min(order.firstIndex(of: current) ?? 0, cycle.count)
      cycle.insert(current, at: position)
      currentPosition = position
    }
    let index = currentPosition ?? 0
    let before = Array(cycle[..<index])
    let after = Array(cycle[(index + 1)...])
    let total = min(RotateSlotMetrics.railCapacity, before.count + after.count)
    guard total > 0 else {
      return Self(cycle: cycle, index: index, dots: [])
    }
    var beforeCap = min(before.count, 2)
    var afterCap = min(after.count, 2)
    var remaining = total - beforeCap - afterCap
    while remaining > 0 {
      let beforeHidden = before.count - beforeCap
      let afterHidden = after.count - afterCap
      if beforeHidden <= 0 && afterHidden <= 0 { break }
      if beforeHidden >= afterHidden && beforeCap < before.count {
        beforeCap += 1
      } else if afterCap < after.count {
        afterCap += 1
      } else if beforeCap < before.count {
        beforeCap += 1
      } else {
        break
      }
      remaining -= 1
    }

    func style(members: [Module], distance: Int) -> (diameter: Double, color: RotateMarkColor) {
      let clamped = min(max(distance, 1), RotateSlotMetrics.railCapacity) - 1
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

    var dots: [RotateDot] = []
    if beforeCap > 0 {
      let hiddenCount = before.count - beforeCap
      let visible = Array(before.suffix(beforeCap))
      for (offset, module) in visible.enumerated() {
        let distance = visible.count - offset
        let members: [Module]
        if offset == 0 && hiddenCount > 0 {
          members = Array(before.prefix(hiddenCount)) + [module]
        } else {
          members = [module]
        }
        let (diameter, color) = style(members: members, distance: distance)
        dots.append(
          .init(
            row: .top, distance: distance, members: members, diameter: diameter, color: color))
      }
    }
    if afterCap > 0 {
      let hiddenCount = after.count - afterCap
      let visible = Array(after.prefix(afterCap))
      for (offset, module) in visible.enumerated() {
        let distance = offset + 1
        let members: [Module]
        if offset == visible.count - 1 && hiddenCount > 0 {
          members = [module] + Array(after.dropFirst(afterCap))
        } else {
          members = [module]
        }
        let (diameter, color) = style(members: members, distance: distance)
        dots.append(
          .init(
            row: .bottom, distance: distance, members: members, diameter: diameter, color: color))
      }
    }
    return Self(cycle: cycle, index: index, dots: dots)
  }

  /// The outermost dot of a folded side, or nil.
  public func edgeDot(in row: RotateDotRow) -> RotateDot? {
    dots.first { $0.row == row && $0.isEdge }
  }

  /// The dot a readout owns in this plan (its own dot, or the shared edge slot when the
  /// readout is hidden inside it).
  public func dot(for module: Module) -> RotateDot? {
    dots.first { $0.members.contains(module) }
  }
}
