import AppKit

@testable import TinyStats
@testable import TinyStatsCore

/// Deterministic fixtures for the Rotate slot; nothing here touches the real menu bar.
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
    readout(.weather, label: "OUT", value: "18°"),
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
/// completed rotation cuts (0 shows the first readout, 2 the third, 8 the last).
@MainActor func slotView(
  appearance: NSAppearance.Name, cuts: Int = 0, readouts: [MenuBarReadout]? = nil
) -> RotateSlotView {
  let view = RotateSlotView()
  view.appearance = NSAppearance(named: appearance)
  view.readouts = readouts ?? rotateReadouts()
  view.bands = rotateBands()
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
