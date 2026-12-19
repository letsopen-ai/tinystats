import AppKit

@testable import TinyStats
@testable import TinyStatsCore

/// A deterministic, realistic 40-sample history curve for visual QA. The waveform plus a
/// small ripple reads as a trend rather than a sparse caret; tests that need gaps, valid
/// zeros or unavailable data set their own explicit samples.
private func historyCurve(
  base: Double, amplitude: Double, phase: Double, ripple: Double = 0.18, spikes: [Int: Double] = [:]
) -> [Double?] {
  (0..<40).map { index in
    let wave = sin((Double(index) + phase) / 6 * .pi) * amplitude
    let noise = sin(Double(index) * 1.9 + phase) * amplitude * ripple
    return max(0, base + wave + noise + (spikes[index] ?? 0))
  }
}

/// Deterministic fixtures for the Intelligent slot; nothing here touches the real menu bar.
@MainActor func rotateReadouts() -> [MenuBarReadout] {
  func readout(
    _ module: Module, label: String, value: String, secondary: String? = nil,
    progress: Double? = nil, charging: Bool = false, powerLowFace: Bool = false
  ) -> MenuBarReadout {
    var item = MenuBarReadout(label: label, value: value, secondary: secondary, style: .stacked)
    item.module = module
    item.progress = progress
    item.charging = charging
    item.powerLowFace = powerLowFace
    item.isNetwork = module == .network
    switch module {
    case .cpu:
      item.historyMaximum = 100
      item.values = historyCurve(base: 24, amplitude: 11, phase: 0.4)
    case .gpu:
      item.historyMaximum = 100
      item.values = historyCurve(base: 13, amplitude: 7, phase: 1.1)
    case .memory:
      item.historyMaximum = 100
      item.values = historyCurve(base: 58, amplitude: 4, phase: 0.7, ripple: 0.08)
    case .disks:
      item.historyMaximum = 100
      item.values = historyCurve(base: 62, amplitude: 1.6, phase: 0.2, ripple: 0.05)
    case .network:
      item.historyMaximum = nil
      item.values = historyCurve(
        base: 2_400, amplitude: 1_500, phase: 0.3, ripple: 0.25, spikes: [9: 7_000, 26: 4_500])
      item.secondValues = historyCurve(
        base: 620, amplitude: 260, phase: 1.4, ripple: 0.2, spikes: [17: 1_200])
    case .sensors:
      item.isTemperatureSensor = true
      item.sensorKind = .temperature
      item.historyMaximum = 100
      item.values = historyCurve(base: 52, amplitude: 5, phase: 0.9, ripple: 0.1)
    case .battery:
      item.historyMaximum = 100
      item.values = historyCurve(base: 22, amplitude: 4, phase: 0.5, ripple: 0.08)
    case .clock:
      item.clockDial = ClockDialReading(hour: 12, minute: 41)
    case .weather, .overview:
      break
    }
    if module == .weather {
      item.symbol = "sun.max"
    }
    return item
  }
  return [
    readout(.cpu, label: "CPU", value: "23%", progress: 23),
    readout(.memory, label: "MEM", value: "58%", progress: 58),
    readout(.gpu, label: "GPU", value: "12%", progress: 12),
    readout(.disks, label: "SSD", value: "62%", progress: 62),
    readout(.network, label: "NET", value: "↑ 512 B/s", secondary: "↓ 2.0 KB/s"),
    readout(.sensors, label: "CPU", value: "52°", progress: 52),
    readout(.battery, label: "BAT", value: "18%", progress: 18, powerLowFace: true),
    readout(.clock, label: "FRI", value: "12:41"),
    readout(.weather, label: "Sunny", value: "18°C"),
  ]
}

/// The five-readout variant: CPU, Memory, GPU, Disks and Network.
@MainActor func rotateFiveReadouts() -> [MenuBarReadout] {
  Array(rotateReadouts().prefix(5))
}

/// Mixed bands for the slot: CPU mid-high, Sensors high and Power mid on battery.
@MainActor func rotateBands() -> [Module: RotateBand] {
  [.cpu: .midHigh, .sensors: .high, .battery: .midHigh]
}

/// A slot with live-style input, advanced by whole dwells. `cuts` is the number of
/// completed rotation cuts (0 shows the first available/elevated readout).
@MainActor func slotView(
  appearance: NSAppearance.Name, cuts: Int = 0, readouts: [MenuBarReadout]? = nil,
  bands: [Module: RotateBand] = [:], animatesCuts: Bool = false
) -> RotateSlotView {
  let view = RotateSlotView()
  view.animatesCuts = animatesCuts
  view.appearance = NSAppearance(named: appearance)
  view.readouts = readouts ?? rotateReadouts()
  view.bands = bands
  view.tick(now: 0, clockOnly: false)
  if cuts > 0 {
    for cut in 1...cuts {
      view.tick(now: Double(cut) * RotateAdvancer.dwell, clockOnly: false)
      view.interruptCut()
    }
  }
  view.frame = .init(x: 0, y: 0, width: view.preferredWidth, height: 24)
  return view
}
