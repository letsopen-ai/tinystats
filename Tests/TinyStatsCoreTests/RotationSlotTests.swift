import Foundation
import Testing

@testable import TinyStatsCore

private let nine = [
  Module.cpu, .memory, .gpu, .disks, .network, .sensors, .battery, .clock, .weather,
]

@Test func rotateAdvancerShowsTheFirstReadoutWithoutACut() {
  var advancer = RotateAdvancer()
  #expect(advancer.tick(order: nine, unavailable: [], now: 0, frozen: false) == nil)
  #expect(advancer.current == .cpu)
}

@Test func rotateAdvancerAdvancesAtTheFirstTickPastTheDwell() {
  var advancer = RotateAdvancer()
  _ = advancer.tick(order: nine, unavailable: [], now: 0, frozen: false)
  #expect(advancer.tick(order: nine, unavailable: [], now: 3.9, frozen: false) == nil)
  let cut = advancer.tick(order: nine, unavailable: [], now: 4, frozen: false)
  #expect(cut == RotateCut(from: .cpu, to: .memory, wraps: false))
  #expect(advancer.tick(order: nine, unavailable: [], now: 7.9, frozen: false) == nil)
  #expect(
    advancer.tick(order: nine, unavailable: [], now: 8, frozen: false)
      == RotateCut(from: .memory, to: .gpu, wraps: false))
}

@Test func rotateAdvancerCutsOnEveryTickAtSlowCadences() {
  var advancer = RotateAdvancer()
  _ = advancer.tick(order: nine, unavailable: [], now: 0, frozen: false)
  #expect(advancer.tick(order: nine, unavailable: [], now: 5, frozen: false) != nil)
  #expect(advancer.tick(order: nine, unavailable: [], now: 10, frozen: false) != nil)
  #expect(advancer.tick(order: nine, unavailable: [], now: 15, frozen: false) != nil)
}

@Test func rotateAdvancerWrapsFromLastToFirst() {
  var advancer = RotateAdvancer()
  var now = 0.0
  var last: RotateCut?
  for _ in 0..<9 {
    last = advancer.tick(order: nine, unavailable: [], now: now, frozen: false)
    now += 4
  }
  #expect(last == RotateCut(from: .clock, to: .weather, wraps: false))
  #expect(advancer.current == .weather)
  let wrap = advancer.tick(order: nine, unavailable: [], now: now, frozen: false)
  #expect(wrap == RotateCut(from: .weather, to: .cpu, wraps: true))
}

@Test func rotateAdvancerSkipsUnavailableReadouts() {
  var advancer = RotateAdvancer()
  _ = advancer.tick(order: nine, unavailable: [.memory], now: 0, frozen: false)
  let cut = advancer.tick(order: nine, unavailable: [.memory], now: 4, frozen: false)
  #expect(cut == RotateCut(from: .cpu, to: .gpu, wraps: false))
  // A readout that regains its reading mid-dwell changes nothing until the next cut.
  #expect(advancer.tick(order: nine, unavailable: [], now: 6, frozen: false) == nil)
  #expect(advancer.current == .gpu)
  let skip = advancer.tick(order: nine, unavailable: [.disks, .network], now: 8, frozen: false)
  #expect(skip == RotateCut(from: .gpu, to: .sensors, wraps: false))
}

@Test func rotateAdvancerStaysOnASingleReadout() {
  var advancer = RotateAdvancer()
  _ = advancer.tick(order: [.cpu], unavailable: [], now: 0, frozen: false)
  for now in stride(from: 4.0, through: 40.0, by: 4) {
    #expect(advancer.tick(order: [.cpu], unavailable: [], now: now, frozen: false) == nil)
  }
  #expect(advancer.current == .cpu)
}

@Test func rotateAdvancerPausesWhileHoveredOrOpenAndResumesOnTheNextTick() {
  var advancer = RotateAdvancer()
  _ = advancer.tick(order: nine, unavailable: [], now: 0, frozen: false)
  for now in stride(from: 4.0, through: 60.0, by: 4) {
    #expect(advancer.tick(order: nine, unavailable: [], now: now, frozen: true) == nil)
  }
  #expect(advancer.current == .cpu)
  // The dwell clock kept running: the first tick after unfreezing cuts immediately.
  #expect(
    advancer.tick(order: nine, unavailable: [], now: 61, frozen: false)
      == RotateCut(from: .cpu, to: .memory, wraps: false))
}

@Test func rotateAdvancerExcludesOverview() {
  var advancer = RotateAdvancer()
  let order: [Module] = [.overview, .cpu, .memory]
  _ = advancer.tick(order: order, unavailable: [], now: 0, frozen: false)
  #expect(advancer.current == .cpu)
  #expect(
    advancer.tick(order: order, unavailable: [], now: 4, frozen: false)
      == RotateCut(from: .cpu, to: .memory, wraps: false))
  #expect(
    advancer.tick(order: order, unavailable: [], now: 8, frozen: false)
      == RotateCut(from: .memory, to: .cpu, wraps: true))
}

@Test func rotateAdvancerReplacesAReadoutRemovedFromTheBar() {
  var advancer = RotateAdvancer()
  _ = advancer.tick(order: nine, unavailable: [], now: 0, frozen: false)
  _ = advancer.tick(order: nine, unavailable: [], now: 4, frozen: false)
  #expect(advancer.current == .memory)
  let shorter = Array(nine.filter { $0 != .memory })
  #expect(advancer.tick(order: shorter, unavailable: [], now: 8, frozen: false) == nil)
  #expect(advancer.current == .cpu)
}

// MARK: - Anomaly priority, manual browsing and scroll gate

@Test func rotateAdvancerPrioritizesAnomaliesAndPreemptsNormalRotation() {
  var advancer = RotateAdvancer()
  let bands: [Module: RotateBand] = [.sensors: .midHigh, .cpu: .high, .disks: .midHigh]
  // First display with elevated bands starts on the highest severity, tie in menu order.
  #expect(
    advancer.tick(order: nine, unavailable: [], bands: bands, now: 0, frozen: false) == nil)
  #expect(advancer.current == .cpu)
  // Elevated items rotate at the normal dwell, highest first then menu-bar order.
  #expect(
    advancer.tick(order: nine, unavailable: [], bands: bands, now: 4, frozen: false)
      == RotateCut(from: .cpu, to: .disks, wraps: false))
  #expect(
    advancer.tick(order: nine, unavailable: [], bands: bands, now: 8, frozen: false)
      == RotateCut(from: .disks, to: .sensors, wraps: false))
  #expect(
    advancer.tick(order: nine, unavailable: [], bands: bands, now: 12, frozen: false)
      == RotateCut(from: .sensors, to: .cpu, wraps: true))
}

@Test func rotateAdvancerPreemptsANormalReadoutAsSoonAsAnAnomalyAppears() {
  var advancer = RotateAdvancer()
  _ = advancer.tick(order: nine, unavailable: [], now: 0, frozen: false)
  _ = advancer.tick(order: nine, unavailable: [], now: 4, frozen: false)
  #expect(advancer.current == .memory)
  // An anomaly appearing after 1 second preempts at the very next tick, not after dwell.
  #expect(
    advancer.tick(
      order: nine, unavailable: [], bands: [.sensors: .midHigh], now: 5, frozen: false)
      == RotateCut(from: .memory, to: .sensors, wraps: false))
  // While elevated it stays until dwell; with one anomaly it does not churn.
  #expect(
    advancer.tick(
      order: nine, unavailable: [], bands: [.sensors: .midHigh], now: 7, frozen: false) == nil)
  #expect(
    advancer.tick(
      order: nine, unavailable: [], bands: [.sensors: .midHigh], now: 9, frozen: false) == nil)
  // Recovery resumes normal rotation from the readout on screen at the next dwell.
  #expect(advancer.tick(order: nine, unavailable: [], bands: [:], now: 10, frozen: false) == nil)
  #expect(
    advancer.tick(order: nine, unavailable: [], bands: [:], now: 13, frozen: false)
      == RotateCut(from: .sensors, to: .battery, wraps: false))
}

@Test func rotateAdvancerSkipsUnavailableAnomaliesWithoutCountingRecovery() {
  var advancer = RotateAdvancer()
  let elevated: [Module: RotateBand] = [.cpu: .high, .memory: .midHigh]
  // Memory is unavailable: it cannot be shown and CPU is the only available anomaly.
  _ = advancer.tick(
    order: nine, unavailable: [.memory], bands: elevated, now: 0, frozen: false)
  #expect(advancer.current == .cpu)
  // A missing elevated readout still never counts as recovery: CPU keeps its band and
  // stays on screen; when memory returns it re-enters without a dwell preemption delay.
  #expect(
    advancer.tick(
      order: nine, unavailable: [.memory], bands: [.cpu: .high], now: 4, frozen: false) == nil)
  // Memory re-entering as a second anomaly joins the attention rotation on its next dwell.
  #expect(
    advancer.tick(
      order: nine, unavailable: [], bands: elevated, now: 8, frozen: false)
      == RotateCut(from: .cpu, to: .memory, wraps: false))
}

@Test func rotateAdvancerManualStepCoversAllAvailableReadoutsIgnoringAnomalies() {
  var advancer = RotateAdvancer()
  let bands: [Module: RotateBand] = [.cpu: .high]
  _ = advancer.tick(order: nine, unavailable: [.memory], bands: bands, now: 0, frozen: false)
  #expect(advancer.current == .cpu)
  // Scroll down = next, wrapping around, including normal readouts while anomalies exist.
  let next = advancer.manualStep(order: nine, unavailable: [.memory], direction: 1, now: 1)
  #expect(next == RotateCut(from: .cpu, to: .gpu, wraps: false))
  #expect(advancer.current == .gpu)
  // Frozen hover does not yank the manual selection away.
  #expect(
    advancer.tick(order: nine, unavailable: [.memory], bands: bands, now: 2, frozen: true)
      == nil)
  #expect(advancer.current == .gpu)
  // On pointer exit, anomaly priority preempts the normal manual selection immediately.
  #expect(
    advancer.tick(order: nine, unavailable: [.memory], bands: bands, now: 4.9, frozen: false)
      == RotateCut(from: .gpu, to: .cpu, wraps: true))
  // Previous from the first wraps to the last available readout.
  _ = advancer.manualStep(order: nine, unavailable: [.memory], direction: -1, now: 6)
  #expect(advancer.current == .weather)
  let wrap = advancer.manualStep(order: nine, unavailable: [.memory], direction: 1, now: 7)
  #expect(wrap == RotateCut(from: .weather, to: .cpu, wraps: true))
  // A single available readout does not cut but still resets its dwell anchor.
  var single = RotateAdvancer()
  _ = single.tick(order: [.cpu], unavailable: [], now: 0, frozen: false)
  #expect(single.manualStep(order: [.cpu], unavailable: [], direction: 1, now: 2) == nil)
  #expect(single.current == .cpu)
}

@Test func rotateAdvancerGivesEachDuplicateClockEntryItsOwnTurn() {
  let order: [Module] = [.cpu, .clock, .clock, .memory]
  var advancer = RotateAdvancer()
  _ = advancer.tick(order: order, unavailable: [], bands: [:], now: 0, frozen: false)
  #expect(advancer.current == .cpu && advancer.currentIndex == 0)
  #expect(
    advancer.tick(order: order, unavailable: [], bands: [:], now: 4, frozen: false)
      == RotateCut(from: .cpu, to: .clock, wraps: false))
  #expect(advancer.current == .clock && advancer.currentIndex == 1)
  // The second configured clock entry is its own turn, not the first repeated.
  #expect(
    advancer.tick(order: order, unavailable: [], bands: [:], now: 8, frozen: false)
      == RotateCut(from: .clock, to: .clock, wraps: false))
  #expect(advancer.current == .clock && advancer.currentIndex == 2)
  #expect(
    advancer.tick(order: order, unavailable: [], bands: [:], now: 12, frozen: false)
      == RotateCut(from: .clock, to: .memory, wraps: false))
  #expect(advancer.current == .memory && advancer.currentIndex == 3)
  #expect(
    advancer.tick(order: order, unavailable: [], bands: [:], now: 16, frozen: false)
      == RotateCut(from: .memory, to: .cpu, wraps: true))
  #expect(advancer.current == .cpu && advancer.currentIndex == 0)
}

@Test func rotateAdvancerManualScrollWalksEveryDuplicateClockEntryAndWraps() {
  let order: [Module] = [.cpu, .clock, .clock, .memory]
  var advancer = RotateAdvancer()
  _ = advancer.tick(order: order, unavailable: [], bands: [:], now: 0, frozen: false)
  // Scroll down: cpu -> clock 1 -> clock 2 -> memory -> cpu (wrap).
  let down = [
    RotateCut(from: .cpu, to: .clock, wraps: false),
    RotateCut(from: .clock, to: .clock, wraps: false),
    RotateCut(from: .clock, to: .memory, wraps: false),
    RotateCut(from: .memory, to: .cpu, wraps: true),
  ]
  for (index, expected) in down.enumerated() {
    #expect(
      advancer.manualStep(order: order, unavailable: [], direction: 1, now: Double(index + 1))
        == expected)
    #expect(advancer.currentIndex == (index + 1) % order.count)
  }
  // Scroll up from cpu wraps to memory, then visits the second and first clocks backwards.
  let up = [
    RotateCut(from: .cpu, to: .memory, wraps: true),
    RotateCut(from: .memory, to: .clock, wraps: false),
    RotateCut(from: .clock, to: .clock, wraps: false),
    RotateCut(from: .clock, to: .cpu, wraps: false),
  ]
  for (index, expected) in up.enumerated() {
    #expect(
      advancer.manualStep(order: order, unavailable: [], direction: -1, now: Double(index + 10))
        == expected)
    #expect(advancer.currentIndex == [3, 2, 1, 0][index])
  }
}

@Test func rotateAdvancerKeepsClockIndicesWhenUnavailableItemsAreSkipped() {
  let order: [Module] = [.cpu, .clock, .clock, .memory]
  var advancer = RotateAdvancer()
  _ = advancer.tick(
    order: order, unavailable: [.memory], bands: [:], now: 0, frozen: false)
  _ = advancer.tick(
    order: order, unavailable: [.memory], bands: [:], now: 4, frozen: false)
  #expect(advancer.currentIndex == 1)
  _ = advancer.tick(
    order: order, unavailable: [.memory], bands: [:], now: 8, frozen: false)
  #expect(advancer.currentIndex == 2)
  // Skips the unavailable memory and wraps to cpu.
  #expect(
    advancer.tick(order: order, unavailable: [.memory], bands: [:], now: 12, frozen: false)
      == RotateCut(from: .clock, to: .cpu, wraps: true))
  #expect(advancer.currentIndex == 0)
}

@Test func rotateAdvancerResetsOnLayoutTransitions() {
  var advancer = RotateAdvancer()
  _ = advancer.tick(order: nine, unavailable: [], bands: [.cpu: .high], now: 0, frozen: false)
  #expect(advancer.current == .cpu)
  advancer.reset()
  #expect(advancer.current == nil)
  _ = advancer.tick(order: nine, unavailable: [], now: 10, frozen: false)
  #expect(advancer.current == .cpu)
}

@Test func rotateScrollGateHandlesDiscreteWheelDetentsAndDirection() {
  var gate = RotateScrollGate()
  // Positive vertical delta is scroll up/previous; negative is scroll down/next.
  #expect(
    gate.step(deltaY: 3, precise: false, phase: .none, momentum: false, timestamp: 0) == -1)
  #expect(
    gate.step(deltaY: -3, precise: false, phase: .none, momentum: false, timestamp: 0.01) == 1)
  #expect(
    gate.step(deltaY: 0, precise: false, phase: .none, momentum: false, timestamp: 0.02) == nil)
}

@Test func rotateScrollGateAccumulatesThresholdOncePerGestureAndIgnoresMomentum() {
  var gate = RotateScrollGate(threshold: 16, debounce: 0.35)
  // Phased trackpad gesture: small deltas accumulate to one step, extra motion ignored
  // until the gesture ends; momentum events never step.
  #expect(
    gate.step(deltaY: 8, precise: true, phase: .began, momentum: false, timestamp: 1) == nil)
  #expect(
    gate.step(deltaY: 9, precise: true, phase: .changed, momentum: false, timestamp: 1.05) == -1)
  #expect(
    gate.step(deltaY: 60, precise: true, phase: .changed, momentum: false, timestamp: 1.1) == nil)
  #expect(
    gate.step(deltaY: 0, precise: true, phase: .ended, momentum: false, timestamp: 1.2) == nil)
  #expect(
    gate.step(deltaY: -50, precise: true, phase: .none, momentum: true, timestamp: 1.25) == nil)
  // A new gesture can step again.
  #expect(
    gate.step(deltaY: -18, precise: true, phase: .began, momentum: false, timestamp: 2) == 1)
  #expect(
    gate.step(deltaY: -18, precise: true, phase: .ended, momentum: false, timestamp: 2.1) == nil)
  // Precise deltas without phases debounce continuous streams.
  #expect(
    gate.step(deltaY: 16, precise: true, phase: .none, momentum: false, timestamp: 3) == -1)
  #expect(
    gate.step(deltaY: 16, precise: true, phase: .none, momentum: false, timestamp: 3.1) == nil)
  #expect(
    gate.step(deltaY: 16, precise: true, phase: .none, momentum: false, timestamp: 3.5) == -1)
}

// MARK: - Vertical position rail

private func plan(
  _ current: Module, order: [Module] = nine, unavailable: Set<Module> = [],
  bands: [Module: RotateBand] = [:], contrast: Bool = false
) -> RotateSlotPlan {
  RotateSlotPlan.plan(
    order: order, unavailable: unavailable, current: current, bands: bands,
    increaseContrast: contrast)
}

@Test func rotatePlanPutsNearestDotsAroundTheCurrentPositionOnOneRail() {
  let five = [Module.cpu, .memory, .gpu, .disks, .network]
  let gpuPlan = RotateSlotPlan.plan(
    order: five, unavailable: [], current: .gpu, bands: [:])
  let top = gpuPlan.dots.filter { $0.row == .top }
  let bottom = gpuPlan.dots.filter { $0.row == .bottom }
  #expect(top.map(\.members) == [[.cpu], [.memory]])
  #expect(bottom.map(\.members) == [[.disks], [.network]])
  // Before readouts sit above the current one (far to near); after below (near to far).
  #expect(top.map(\.distance) == [2, 1])
  #expect(bottom.map(\.distance) == [1, 2])
  #expect(gpuPlan.dots.count == 4)
}

@Test func rotatePlanUsesAtMostFourRailDotsAndLeavesEndsEmpty() {
  #expect(plan(.cpu).dots.filter { $0.row == .top }.isEmpty)
  #expect(plan(.weather).dots.filter { $0.row == .bottom }.isEmpty)
  // Nine readouts: the rail caps at four total dots, preferring the nearest balanced
  // sides; at the start all four after dots are visible.
  #expect(plan(.cpu).dots.count == 4)
  #expect(plan(.cpu).dots.map(\.row) == [.bottom, .bottom, .bottom, .bottom])
  #expect(plan(.cpu).dots.map(\.distance) == [1, 2, 3, 4])
  #expect(plan(.weather).dots.map(\.row) == [.top, .top, .top, .top])
  #expect(plan(.weather).dots.map(\.distance) == [4, 3, 2, 1])
}

@Test func rotatePlanFadesAndShrinksGreyDotsWithDistance() {
  let weatherPlan = plan(.weather)
  let top = weatherPlan.dots.filter { $0.row == .top }.sorted { $0.distance > $1.distance }
  #expect(top.map(\.distance) == [4, 3, 2, 1])
  #expect(top.map(\.diameter) == [1.6, 1.8, 2.0, 2.2])
  #expect(
    top.map(\.color)
      == [
        RotateMarkColor.ink(alpha: 0.22), .ink(alpha: 0.26), .ink(alpha: 0.31),
        .ink(alpha: 0.36),
      ])
  let contrastPlan = plan(.weather, contrast: true)
  #expect(
    contrastPlan.dots.filter { $0.row == .top }.sorted { $0.distance > $1.distance }.map(\.color)
      == [
        RotateMarkColor.ink(alpha: 0.46), .ink(alpha: 0.5), .ink(alpha: 0.55),
        .ink(alpha: 0.6),
      ])
}

@Test func rotatePlanKeepsElevatedDotsAtFullColourAndAtLeastTwoPoints() {
  let five = [Module.cpu, .memory, .gpu, .disks, .network]
  let bands: [Module: RotateBand] = [.network: .midHigh]
  // Network is two after slots from memory and remains a waiting tan dot.
  let elevated = RotateSlotPlan.plan(
    order: five, unavailable: [], current: .memory, bands: bands)
  let waiting = elevated.dots.first { $0.members == [.network] }
  #expect(waiting?.color == RotateMarkColor.waiting(.midHigh))
  #expect(waiting?.diameter == 2.0)
  let ramped = RotateSlotPlan.plan(order: five, unavailable: [], current: .memory, bands: [:])
  #expect(ramped.dots.first { $0.members == [.network] }?.diameter == 1.8)
  // Hidden members carry the worst severity into the folded edge dot.
  let capped = plan(.gpu, bands: [.weather: .high, .clock: .midHigh])
  let edge = capped.edgeDot(in: .bottom)
  #expect(edge?.members == [.network, .sensors, .battery, .clock, .weather])
  #expect(edge?.color == RotateMarkColor.waiting(.high))
  #expect(edge?.diameter == 2.0)
  // Normal grey dots still fade next to elevated ones.
  let plain = capped.dots.first { $0.members == [.disks] }
  #expect(plain?.color == RotateMarkColor.ink(alpha: 0.36))
}

@Test func rotatePlanFoldsHiddenMembersIntoTheOutermostDot() {
  let sensorsPlan = plan(.sensors)
  #expect(sensorsPlan.dots.count == 4)
  let top = sensorsPlan.dots.filter { $0.row == .top }.sorted { $0.distance > $1.distance }
  let bottom = sensorsPlan.dots.filter { $0.row == .bottom }
  // Before: cpu/mem/gpu hidden behind disks (distance 2), network is nearest (distance 1).
  #expect(top.map(\.members) == [[.cpu, .memory, .gpu, .disks], [.network]])
  #expect(top.map(\.distance) == [2, 1])
  // After: battery/clock visible, weather folded into clock as the outer edge.
  #expect(bottom.map(\.members) == [[.battery], [.clock, .weather]])
  #expect(bottom.map(\.distance) == [1, 2])
}

@Test func rotatePlanEdgeDotsCarryTheWorstHiddenSeverity() {
  let bands: [Module: RotateBand] = [.cpu: .high]
  let sensorsPlan = plan(.sensors, bands: bands)
  #expect(sensorsPlan.edgeDot(in: .top)?.color == RotateMarkColor.waiting(.high))
  let milder = plan(.sensors, bands: [.cpu: .midHigh, .memory: .high])
  #expect(milder.edgeDot(in: .top)?.color == RotateMarkColor.waiting(.high))
  let mixed = plan(.sensors, bands: [.memory: .midHigh, .cpu: .none])
  #expect(mixed.edgeDot(in: .top)?.color == RotateMarkColor.waiting(.midHigh))
}

@Test func rotatePlanFoldsEveryHiddenSideIntoItsEdgeAndReassignsOnACut() {
  let before = plan(.gpu)
  let after = plan(.disks)
  // GPU→disks advances the rail; the outgoing readout moves into the top edge fold
  // while the incoming disk dot becomes nearest.
  #expect(before.dot(for: .network)?.row == .bottom)
  #expect(before.dot(for: .network)?.distance == 2)
  #expect(after.dot(for: .gpu)?.distance == 1)
  #expect(after.dot(for: .network)?.distance == 1)
  #expect(after.edgeDot(in: .top)?.members == [.cpu, .memory])
  #expect(after.edgeDot(in: .bottom)?.members == [.sensors, .battery, .clock, .weather])
  #expect(before.dot(for: .cpu)?.members == [.cpu])
  #expect(after.dot(for: .cpu)?.members == [.cpu, .memory])
}

// MARK: - Settings persistence

@Test func rotateLayoutPersistsWithoutChangingSeparateItems() throws {
  var settings = Settings()
  settings.readouts = [.cpu, .memory]
  settings.layout = .rotate
  #expect(settings.separateItems == true && settings.menuBarLayout == .rotate)
  let data = try JSONEncoder().encode(settings)
  let restored = try JSONDecoder().decode(Settings.self, from: data)
  #expect(restored.layout == .rotate)
  #expect(restored.separateItems == true && restored.menuBarLayout == .rotate)
  #expect(restored == settings)

  // Leaving Intelligent restores the saved Separate/One choice exactly as before.
  var rotated = restored
  rotated.layout = .separate
  #expect(rotated.separateItems == true && rotated.menuBarLayout == nil)
  let back = try JSONDecoder().decode(Settings.self, from: try JSONEncoder().encode(rotated))
  #expect(back.layout == .separate && back.separateItems == true)
  var single = back
  single.layout = .one
  #expect(single.separateItems == false && single.menuBarLayout == nil)
}

@Test func rotateLayoutNeverMigratesExistingProfiles() throws {
  #expect(MenuBarLayoutKind.allCases.map(\.title) == ["Separate", "One", "Intelligent"])
  #expect(MenuBarLayoutKind.rotate.rawValue == "rotate")
  let legacy = try JSONDecoder().decode(
    Settings.self, from: Data(#"{"separateItems":false,"menuBarLayout":"rotate"}"#.utf8))
  #expect(legacy.layout == .rotate && legacy.layout.title == "Intelligent")
  for separate in [true, false] {
    let json = #"{"separateItems":\#(separate),"readouts":["cpu","memory"]}"#
    let settings = try JSONDecoder().decode(Settings.self, from: Data(json.utf8))
    #expect(settings.menuBarLayout == nil)
    #expect(settings.layout == (separate ? .separate : .one))
    #expect(settings.separateItems == separate)
    // Encoding an untouched profile does not add the Intelligent key.
    let encoded = String(data: try JSONEncoder().encode(settings), encoding: .utf8) ?? ""
    #expect(!encoded.contains("menuBarLayout"))
  }
  // A malformed Intelligent value falls back to the saved Separate/One choice.
  let malformed = #"{"separateItems":false,"menuBarLayout":"diagonal","readouts":["cpu"]}"#
  let settings = try JSONDecoder().decode(Settings.self, from: Data(malformed.utf8))
  #expect(settings.layout == .one && settings.separateItems == false)
  // An explicit Intelligent survives the settings validator.
  var rotating = Settings()
  rotating.layout = .rotate
  rotating.validate()
  #expect(rotating.layout == .rotate)
}
