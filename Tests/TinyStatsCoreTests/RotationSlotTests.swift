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

// MARK: - Dot rows

private func plan(
  _ current: Module, order: [Module] = nine, unavailable: Set<Module> = [],
  bands: [Module: RotateBand] = [:], contrast: Bool = false
) -> RotateSlotPlan {
  RotateSlotPlan.plan(
    order: order, unavailable: unavailable, current: current, bands: bands,
    increaseContrast: contrast)
}

@Test func rotatePlanPutsNearestDotsAtTheInnerEndsOfBothRows() {
  let five = [Module.cpu, .memory, .gpu, .disks, .network]
  let gpuPlan = RotateSlotPlan.plan(
    order: five, unavailable: [], current: .gpu, bands: [:])
  let top = gpuPlan.dots.filter { $0.row == .top }
  let bottom = gpuPlan.dots.filter { $0.row == .bottom }
  #expect(top.map(\.members) == [[.cpu], [.memory]])
  #expect(bottom.map(\.members) == [[.disks], [.network]])
  // The top row's nearest dot is its rightmost; the bottom row's nearest is its leftmost,
  // and it sits directly below the slot the outgoing icon takes on the cut (the slot at
  // the current index, one past the top row).
  #expect(top.last?.distance == 1)
  #expect(bottom.first?.distance == 1)
  #expect(bottom.first?.slot == 2)
  #expect(top.map(\.slot) == [0, 1] && bottom.map(\.slot) == [2, 3])
  // Both rows share one track: 2 dots before and 2 after occupy all four slots.
  #expect(gpuPlan.trackSlots == 4)
  #expect(Set(top.map(\.slot)).union(bottom.map(\.slot)).count == 4)
}

@Test func rotatePlanLeavesTheFirstTopRowAndLastBottomRowEmpty() {
  #expect(plan(.cpu).dots.filter { $0.row == .top }.isEmpty)
  #expect(plan(.weather).dots.filter { $0.row == .bottom }.isEmpty)
  // With nine readouts the remaining row is capped at the four nearest.
  #expect(plan(.cpu).dots.filter { $0.row == .bottom }.count == 4)
  #expect(plan(.cpu).dots.first { $0.row == .bottom }?.members == [.memory])
}

@Test func rotatePlanFadesAndShrinksGreyDotsWithDistance() {
  let weatherPlan = plan(.weather)
  let top = weatherPlan.dots.filter { $0.row == .top }.sorted { $0.slot < $1.slot }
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
    contrastPlan.dots.filter { $0.row == .top }.sorted { $0.slot < $1.slot }.map(\.color)
      == [
        RotateMarkColor.ink(alpha: 0.46), .ink(alpha: 0.5), .ink(alpha: 0.55),
        .ink(alpha: 0.6),
      ])
}

@Test func rotatePlanKeepsElevatedDotsAtFullColourAndAtLeastTwoPoints() {
  let five = [Module.cpu, .memory, .gpu, .disks, .network]
  let bands: [Module: RotateBand] = [.network: .midHigh]
  // Memory on screen leaves network at distance 3, below the 2.0 pt elevated floor.
  let elevated = RotateSlotPlan.plan(
    order: five, unavailable: [], current: .memory, bands: bands)
  let waiting = elevated.dots.first { $0.members == [.network] }
  #expect(waiting?.color == RotateMarkColor.waiting(.midHigh))
  #expect(waiting?.diameter == 2.0)
  let ramped = RotateSlotPlan.plan(order: five, unavailable: [], current: .memory, bands: [:])
  #expect(ramped.dots.first { $0.members == [.network] }?.diameter == 1.8)
  // A far elevated dot ignores the ramp entirely, even inside a capped edge.
  let capped = plan(.gpu, bands: [.battery: .high, .clock: .midHigh])
  let edge = capped.edgeDot(in: .bottom)
  #expect(edge?.members == [.battery, .clock, .weather])
  #expect(edge?.color == RotateMarkColor.waiting(.high))
  #expect(edge?.diameter == 2.0)
  #expect(edge?.distance == 4)
  // Normal grey dots still fade next to elevated ones.
  let plain = capped.dots.first { $0.members == [.sensors] }
  #expect(plain?.color == RotateMarkColor.ink(alpha: 0.26))
}

@Test func rotatePlanCapsEachRowAtTheFourNearestReadouts() {
  let sensorsPlan = plan(.sensors)
  let top = sensorsPlan.dots.filter { $0.row == .top }.sorted { $0.slot < $1.slot }
  #expect(top.count == 4)
  // The edge dot stands for itself and every hidden readout beyond it.
  #expect(top.first?.members == [.cpu, .memory])
  #expect(top.first?.isEdge == true)
  #expect(top.first?.distance == 4)
  #expect(top.dropFirst().map(\.members) == [[.gpu], [.disks], [.network]])
  let bottom = sensorsPlan.dots.filter { $0.row == .bottom }
  #expect(bottom.map(\.members) == [[.battery], [.clock], [.weather]])
  #expect(sensorsPlan.edgeDot(in: .bottom) == nil)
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

@Test func rotatePlanUnchangedDotsKeepTheirSlotsAcrossACut() {
  // With nine readouts, the cut GPU → disks moves no top-row dot; on the bottom row
  // only the incoming mark leaves and battery peels out of the slot-owned edge, which
  // stays in its slot and recolours.
  let before = plan(.gpu)
  let after = plan(.disks)
  for module in [Module.cpu, .memory] {
    #expect(before.dot(for: module)?.x == after.dot(for: module)?.x)
  }
  for module in [Module.clock, .weather] {
    #expect(before.dot(for: module)?.x == after.dot(for: module)?.x)
  }
  #expect(before.edgeDot(in: .top) == nil && after.edgeDot(in: .top) == nil)
  let edges = (before.edgeDot(in: .bottom), after.edgeDot(in: .bottom))
  #expect(edges.0 != nil && edges.1 != nil)
  #expect(edges.0?.slot == edges.1?.slot && edges.0?.x == edges.1?.x)
  #expect(edges.0?.members == [.battery, .clock, .weather])
  #expect(edges.1?.members == [.clock, .weather])
  // A readout peeling out of the edge gains its own dot one slot in.
  #expect(after.dot(for: .battery)?.members == [.battery])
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

  // Leaving Rotate restores the saved Separate/One choice exactly as before.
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
  for separate in [true, false] {
    let json = #"{"separateItems":\#(separate),"readouts":["cpu","memory"]}"#
    let settings = try JSONDecoder().decode(Settings.self, from: Data(json.utf8))
    #expect(settings.menuBarLayout == nil)
    #expect(settings.layout == (separate ? .separate : .one))
    #expect(settings.separateItems == separate)
    // Encoding an untouched profile does not add the Rotate key.
    let encoded = String(data: try JSONEncoder().encode(settings), encoding: .utf8) ?? ""
    #expect(!encoded.contains("menuBarLayout"))
  }
  // A malformed Rotate value falls back to the saved Separate/One choice.
  let malformed = #"{"separateItems":false,"menuBarLayout":"diagonal","readouts":["cpu"]}"#
  let settings = try JSONDecoder().decode(Settings.self, from: Data(malformed.utf8))
  #expect(settings.layout == .one && settings.separateItems == false)
  // An explicit Rotate survives the settings validator.
  var rotating = Settings()
  rotating.layout = .rotate
  rotating.validate()
  #expect(rotating.layout == .rotate)
}
