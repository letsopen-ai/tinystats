import Foundation
import Testing

@testable import TinyStatsCore

// MARK: - Band hysteresis

@Test func rotateBandsEnterMidHighOnlyAfterTenSustainedSeconds() {
  var tracker = RotateBandTracker()
  for now in stride(from: 0.0, through: 9.9, by: 0.5) {
    #expect(
      tracker.updateContinuous(80, midHigh: 75, high: 90, margin: 5, now: now) == .none)
  }
  #expect(tracker.updateContinuous(80, midHigh: 75, high: 90, margin: 5, now: 10) == .midHigh)
}

@Test func rotateBandsEnterHighDirectlyFromNone() {
  var tracker = RotateBandTracker()
  for now in stride(from: 0.0, through: 9.0, by: 1) {
    #expect(
      tracker.updateContinuous(95, midHigh: 75, high: 90, margin: 5, now: now) == .none)
  }
  #expect(tracker.updateContinuous(95, midHigh: 75, high: 90, margin: 5, now: 10) == .high)
}

@Test func rotateBandsHoldInsideTheRecoveryMargin() {
  var tracker = RotateBandTracker()
  _ = tracker.updateContinuous(80, midHigh: 75, high: 90, margin: 5, now: 0)
  _ = tracker.updateContinuous(80, midHigh: 75, high: 90, margin: 5, now: 10)
  #expect(tracker.current == .midHigh)
  // Above the exit line (70) the band holds, however long the value sits there.
  for now in stride(from: 11.0, through: 60.0, by: 1) {
    #expect(
      tracker.updateContinuous(72, midHigh: 75, high: 90, margin: 5, now: now) == .midHigh)
  }
  // Below the exit line the band is left only after ten sustained seconds.
  for now in stride(from: 61.0, through: 70.0, by: 1) {
    #expect(
      tracker.updateContinuous(69, midHigh: 75, high: 90, margin: 5, now: now) == .midHigh)
  }
  #expect(tracker.updateContinuous(69, midHigh: 75, high: 90, margin: 5, now: 71) == .none)
}

@Test func rotateBandsRecoverFromHighThroughMidHigh() {
  var tracker = RotateBandTracker()
  _ = tracker.updateContinuous(95, midHigh: 75, high: 90, margin: 5, now: 0)
  #expect(tracker.updateContinuous(95, midHigh: 75, high: 90, margin: 5, now: 10) == .high)
  // Below the high exit line (85) but still mid-high: drops one band after 10 s.
  for now in stride(from: 11.0, through: 20.0, by: 1) {
    #expect(
      tracker.updateContinuous(84, midHigh: 75, high: 90, margin: 5, now: now) == .high)
  }
  #expect(tracker.updateContinuous(84, midHigh: 75, high: 90, margin: 5, now: 21) == .midHigh)
}

@Test func rotateBandsClearPendingOnsetsWhenTheValueDips() {
  var tracker = RotateBandTracker()
  for now in stride(from: 0.0, through: 8.0, by: 2) {
    _ = tracker.updateContinuous(80, midHigh: 75, high: 90, margin: 5, now: now)
  }
  // A dip below the entry line restarts the sustained window.
  _ = tracker.updateContinuous(60, midHigh: 75, high: 90, margin: 5, now: 9)
  #expect(tracker.updateContinuous(80, midHigh: 75, high: 90, margin: 5, now: 10) == .none)
  #expect(tracker.updateContinuous(80, midHigh: 75, high: 90, margin: 5, now: 19) == .none)
  #expect(tracker.updateContinuous(80, midHigh: 75, high: 90, margin: 5, now: 20) == .midHigh)
}

@Test func rotateBandsTreatMissingReadingsAsNeitherOnsetNorRecovery() {
  var tracker = RotateBandTracker()
  _ = tracker.updateContinuous(80, midHigh: 75, high: 90, margin: 5, now: 0)
  _ = tracker.updateContinuous(80, midHigh: 75, high: 90, margin: 5, now: 10)
  #expect(tracker.current == .midHigh)
  // A missing reading clears a pending onset...
  var rising = RotateBandTracker()
  _ = rising.updateContinuous(95, midHigh: 75, high: 90, margin: 5, now: 0)
  _ = rising.updateContinuous(nil, midHigh: 75, high: 90, margin: 5, now: 9)
  #expect(rising.updateContinuous(95, midHigh: 75, high: 90, margin: 5, now: 10) == .none)
  // ...but never counts as recovery: the band survives missing readings.
  for now in stride(from: 11.0, through: 80.0, by: 7) {
    #expect(tracker.updateContinuous(nil, midHigh: 75, high: 90, margin: 5, now: now) == .midHigh)
  }
}

@Test func rotateBandsTrackCategoricalStatesWithTheSameSustain() {
  var tracker = RotateBandTracker()
  for now in stride(from: 0.0, through: 9.0, by: 1) {
    #expect(tracker.updateCategorical(.midHigh, available: true, now: now) == .none)
  }
  #expect(tracker.updateCategorical(.midHigh, available: true, now: 10) == .midHigh)
  #expect(tracker.updateCategorical(.high, available: true, now: 11) == .midHigh)
  #expect(tracker.updateCategorical(.high, available: true, now: 21) == .high)
  // A lower state must be sustained before the band drops.
  for now in stride(from: 22.0, through: 31.0, by: 1) {
    #expect(tracker.updateCategorical(.none, available: true, now: now) == .high)
  }
  #expect(tracker.updateCategorical(.none, available: true, now: 32) == .none)
}

// MARK: - Per-module mapping

private func snapshot(
  cpu: Double? = nil, gpu: Double? = nil, pressure: Int? = nil, disk: Double? = nil,
  thermal: String = "Nominal", battery: (percent: Double, externalPower: Bool)? = nil
) -> Snapshot {
  var value = Snapshot()
  value.cpu = CPUReading(usage: cpu, cores: [], load: [])
  if let gpu { value.gpus = [GPUReading(name: "GPU", usage: gpu, memory: nil)] }
  if let pressure {
    value.memory = MemoryReading(
      total: 100, active: 0, inactive: 0, wired: 0, compressed: 0, free: 0, speculative: 0,
      purgeable: 0, swapUsed: 0, swapTotal: 0, pressure: pressure)
  }
  if let disk {
    value.volumes = [
      VolumeReading(
        name: "Macintosh HD", path: "/", total: 100,
        available: UInt64(max(0, 100 - disk.rounded())))
    ]
  }
  value.thermalState = thermal
  if let battery {
    value.batteries = [
      BatteryReading(
        name: "InternalBattery-0", percent: battery.percent, charging: false,
        externalPower: battery.externalPower, minutesRemaining: nil, cycles: nil, health: nil,
        watts: nil)
    ]
  }
  return value
}

@Test func rotateBandEngineMapsEachModule() {
  var engine = RotateBandEngine()
  var bands: [Module: RotateBand] = [:]
  for now in stride(from: 0.0, through: 10.0, by: 2) {
    bands = engine.evaluate(
      snapshot(
        cpu: 76, gpu: 91, pressure: 2, disk: 91, thermal: "Fair",
        battery: (percent: 18, externalPower: false)),
      now: now)
  }
  #expect(bands[.cpu] == .midHigh)
  #expect(bands[.gpu] == .high)
  #expect(bands[.memory] == .midHigh)
  #expect(bands[.disks] == .midHigh)
  #expect(bands[.sensors] == .midHigh)
  #expect(bands[.battery] == .midHigh)
  #expect(bands[.network] == RotateBand.none && bands[.clock] == RotateBand.none)
  #expect(bands[.weather] == RotateBand.none)
}

@Test func rotateBandEngineUsesThermalSeriousAndCriticalStates() {
  var engine = RotateBandEngine()
  var bands = engine.evaluate(snapshot(thermal: "Serious"), now: 0)
  for now in stride(from: 2.0, through: 10.0, by: 2) {
    bands = engine.evaluate(snapshot(thermal: "Serious"), now: now)
  }
  #expect(bands[.sensors] == .midHigh)
  bands = engine.evaluate(snapshot(thermal: "Critical"), now: 12)
  #expect(bands[.sensors] == .midHigh)
  bands = engine.evaluate(snapshot(thermal: "Critical"), now: 22)
  #expect(bands[.sensors] == .high)
}

@Test func rotateBandEngineBandsPowerOnlyOnBatteryAndRecoversWhileCharging() {
  var engine = RotateBandEngine()
  var bands: [Module: RotateBand] = [:]
  // On power adapter there is never a Power band, whatever the level.
  for now in stride(from: 0.0, through: 30.0, by: 5) {
    bands = engine.evaluate(snapshot(battery: (percent: 8, externalPower: true)), now: now)
  }
  #expect(bands[.battery] == RotateBand.none)
  // On battery the level bands, but only after the sustained window.
  for now in stride(from: 31.0, through: 41.0, by: 1) {
    bands = engine.evaluate(snapshot(battery: (percent: 18, externalPower: false)), now: now)
  }
  #expect(bands[.battery] == .midHigh)
  // A deeper drop changes the onset target and restarts its sustained window.
  bands = engine.evaluate(snapshot(battery: (percent: 8, externalPower: false)), now: 42)
  #expect(bands[.battery] == .midHigh)
  bands = engine.evaluate(snapshot(battery: (percent: 8, externalPower: false)), now: 52)
  #expect(bands[.battery] == .high)
  // Plugging in is a known state, not a missing reading: the band recovers after the
  // same sustained window instead of sticking while the Mac charges.
  for now in stride(from: 53.0, through: 62.0, by: 1) {
    bands = engine.evaluate(snapshot(battery: (percent: 8, externalPower: true)), now: now)
  }
  #expect(bands[.battery] == .high)
  bands = engine.evaluate(snapshot(battery: (percent: 8, externalPower: true)), now: 63)
  #expect(bands[.battery] == RotateBand.none)
}

@Test func rotateBandEngineUsesTheMaximumGPUUtilization() {
  var engine = RotateBandEngine()
  var value = snapshot(gpu: 30)
  value.gpus.append(GPUReading(name: "GPU 2", usage: 92, memory: nil))
  var bands: [Module: RotateBand] = [:]
  for now in stride(from: 0.0, through: 10.0, by: 2) {
    bands = engine.evaluate(value, now: now)
  }
  #expect(bands[.gpu] == .high)
}

@Test func rotateBandEngineLeavesTheDiskTwoPointsBelowItsEntryLines() {
  var engine = RotateBandEngine()
  var bands: [Module: RotateBand] = [:]
  for now in stride(from: 0.0, through: 10.0, by: 2) {
    bands = engine.evaluate(snapshot(disk: 96), now: now)
  }
  #expect(bands[.disks] == .high)
  // Below the high exit line (93) but still mid-high: the drop completes only after the
  // sustained window; until then the high band holds.
  for now in stride(from: 12.0, through: 21.0, by: 1) {
    bands = engine.evaluate(snapshot(disk: 92), now: now)
    #expect(bands[.disks] == .high)
  }
  bands = engine.evaluate(snapshot(disk: 92), now: 22)
  #expect(bands[.disks] == .midHigh)
  // 89 sits inside the mid-high hold region (entry 90, exit 88): the band persists.
  for now in stride(from: 23.0, through: 31.0, by: 1) {
    bands = engine.evaluate(snapshot(disk: 89), now: now)
    #expect(bands[.disks] == .midHigh)
  }
  // Below the mid-high exit line the band is left after another sustained window.
  for now in stride(from: 32.0, through: 41.0, by: 1) {
    bands = engine.evaluate(snapshot(disk: 87), now: now)
    #expect(bands[.disks] == .midHigh)
  }
  bands = engine.evaluate(snapshot(disk: 87), now: 42)
  #expect(bands[.disks] == RotateBand.none)
}

@Test func rotateBandEngineTreatsUnavailableMemoryAsMissingNotNormal() {
  var engine = RotateBandEngine()
  var bands: [Module: RotateBand] = [:]
  for now in stride(from: 0.0, through: 10.0, by: 2) {
    bands = engine.evaluate(snapshot(pressure: 2), now: now)
  }
  #expect(bands[.memory] == .midHigh)
  // A missing memory reading holds the band: it is never counted as recovery.
  for now in stride(from: 12.0, through: 50.0, by: 2) {
    bands = engine.evaluate(snapshot(), now: now)
  }
  #expect(bands[.memory] == .midHigh)
}

@Test func rotatePowerLowFaceFollowsTheBatteryLevel() {
  func battery(_ percent: Double, externalPower: Bool) -> BatteryReading {
    BatteryReading(
      name: "InternalBattery-0", percent: percent, charging: false, externalPower: externalPower,
      minutesRemaining: nil, cycles: nil, health: nil, watts: nil)
  }
  #expect(RotateBandEngine.powerUsesLowFace([battery(18, externalPower: false)]))
  #expect(!RotateBandEngine.powerUsesLowFace([battery(21, externalPower: false)]))
  #expect(!RotateBandEngine.powerUsesLowFace([battery(8, externalPower: true)]))
  #expect(!RotateBandEngine.powerUsesLowFace([]))
}

// MARK: - Per-threshold onset timers

@Test func rotateBandsEnterMidHighWhileTheValueSwingsAcrossTheHighLine() {
  var tracker = RotateBandTracker()
  var bands: [RotateBand] = []
  // 88 and 92 alternate every second: the value is at or above 75 the whole time, so mid-high
  // must start after 10 s even though the instantaneous band flips between mid-high and high.
  for second in 0...10 {
    let value: Double = second % 2 == 0 ? 88 : 92
    bands.append(
      tracker.updateContinuous(value, midHigh: 75, high: 90, margin: 5, now: Double(second)))
  }
  #expect(bands[9] == RotateBand.none)
  #expect(bands[10] == .midHigh)
  // High is never entered: its own condition (>= 90) never holds for 10 s in a row.
  for second in 11...40 {
    let value: Double = second % 2 == 0 ? 88 : 92
    #expect(
      tracker.updateContinuous(value, midHigh: 75, high: 90, margin: 5, now: Double(second))
        == .midHigh)
  }
}

@Test func rotateBandsCountTheFirstWindowTowardMidHighBeforeALaterRise() {
  var tracker = RotateBandTracker()
  _ = tracker.updateContinuous(0, midHigh: 75, high: 90, margin: 5, now: 0)
  // 80 from t=1: mid-high is due at t=11 even though the value moves to 95 at t=6.
  for second in 1...5 {
    #expect(
      tracker.updateContinuous(80, midHigh: 75, high: 90, margin: 5, now: Double(second))
        == RotateBand.none)
  }
  for second in 6...10 {
    #expect(
      tracker.updateContinuous(95, midHigh: 75, high: 90, margin: 5, now: Double(second))
        == RotateBand.none)
  }
  #expect(tracker.updateContinuous(95, midHigh: 75, high: 90, margin: 5, now: 11) == .midHigh)
  // High has held since t=6 and is due at t=16.
  for second in 12...15 {
    #expect(
      tracker.updateContinuous(95, midHigh: 75, high: 90, margin: 5, now: Double(second))
        == .midHigh)
  }
  #expect(tracker.updateContinuous(95, midHigh: 75, high: 90, margin: 5, now: 16) == .high)
}

// MARK: - Failed battery reads

@Test func rotateBandEngineKeepsThePowerBandThroughFailedBatteryReads() {
  var engine = RotateBandEngine()
  var bands: [Module: RotateBand] = [:]
  for now in stride(from: 0.0, through: 10.0, by: 1) {
    bands = engine.evaluate(snapshot(battery: (percent: 8, externalPower: false)), now: now)
  }
  #expect(bands[.battery] == .high)
  // An empty list (the shape of a failed read) while last known on battery is a missing
  // reading: the band survives it however long it lasts.
  for now in stride(from: 11.0, through: 60.0, by: 1) {
    bands = engine.evaluate(snapshot(), now: now)
  }
  #expect(bands[.battery] == .high)
  // An invalid percent is the same kind of failed read.
  for now in stride(from: 61.0, through: 90.0, by: 1) {
    bands = engine.evaluate(snapshot(battery: (percent: .nan, externalPower: false)), now: now)
  }
  #expect(bands[.battery] == .high)
  // A confirmed AC source still recovers after the sustained window.
  for now in stride(from: 91.0, through: 100.0, by: 1) {
    bands = engine.evaluate(snapshot(battery: (percent: 8, externalPower: true)), now: now)
  }
  #expect(bands[.battery] == .high)
  bands = engine.evaluate(snapshot(battery: (percent: 8, externalPower: true)), now: 101)
  #expect(bands[.battery] == RotateBand.none)
}

@Test func rotateBandEngineClearsAPendingPowerOnsetOnAFailedRead() {
  var engine = RotateBandEngine()
  _ = engine.evaluate(snapshot(battery: (percent: 8, externalPower: false)), now: 0)
  // The failed read at t=9 clears the pending onset, so t=10 is not yet an onset.
  _ = engine.evaluate(snapshot(), now: 9)
  var bands = engine.evaluate(snapshot(battery: (percent: 8, externalPower: false)), now: 10)
  #expect(bands[.battery] == RotateBand.none)
  bands = engine.evaluate(snapshot(battery: (percent: 8, externalPower: false)), now: 20)
  #expect(bands[.battery] == .high)
}

@Test func rotateBandEngineHasNoPowerBandOnAMacThatNeverReportedABattery() {
  var engine = RotateBandEngine()
  var bands: [Module: RotateBand] = [:]
  for now in stride(from: 0.0, through: 30.0, by: 5) {
    bands = engine.evaluate(snapshot(), now: now)
  }
  #expect(bands[.battery] == RotateBand.none)
}

// MARK: - Saved layout decoding

@Test func settingsKeepOnlyRotateFromTheSavedMenuBarLayoutKey() throws {
  func decode(_ json: String) throws -> Settings {
    try JSONDecoder().decode(Settings.self, from: Data(json.utf8))
  }
  // Damaged or newer "separate"/"one" values never override `separateItems`.
  let one = try decode(#"{"separateItems":false,"menuBarLayout":"separate"}"#)
  #expect(one.menuBarLayout == nil && one.layout == .one)
  let separate = try decode(#"{"separateItems":true,"menuBarLayout":"one"}"#)
  #expect(separate.menuBarLayout == nil && separate.layout == .separate)
  #expect(try decode(#"{"separateItems":true,"menuBarLayout":"rotate"}"#).layout == .rotate)
  #expect(try decode(#"{"separateItems":false,"menuBarLayout":"bogus"}"#).layout == .one)
}
