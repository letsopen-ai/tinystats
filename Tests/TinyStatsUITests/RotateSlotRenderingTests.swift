import AppKit
import Testing
import TinyStatsCore

@testable import TinyStats

/// Deterministic fixtures for the Rotate slot; nothing here touches the real menu bar.
@MainActor private func rotateReadouts() -> [MenuBarReadout] {
  func readout(
    _ module: Module, label: String, value: String, secondary: String? = nil,
    progress: Double? = nil, charging: Bool = false
  ) -> MenuBarReadout {
    var item = MenuBarReadout(label: label, value: value, secondary: secondary, style: .stacked)
    item.module = module
    item.progress = progress
    item.charging = charging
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
    readout(.battery, label: "BAT", value: "18%", progress: 18),
    readout(.clock, label: "FRI", value: "12:41"),
    readout(.weather, label: "OUT", value: "18°"),
  ]
}

/// Mixed bands for the slot: CPU mid-high, Sensors high and Power mid on battery.
private func rotateBands() -> [Module: RotateBand] {
  [.cpu: .midHigh, .sensors: .high, .battery: .midHigh]
}

@MainActor private func render(_ view: NSView, name: String) throws -> NSBitmapImageRep {
  _ = NSApplication.shared
  let rep = try #require(
    NSBitmapImageRep(
      bitmapDataPlanes: nil,
      pixelsWide: Int(ceil(view.bounds.width * 2)), pixelsHigh: Int(ceil(view.bounds.height * 2)),
      bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
      colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
  rep.size = view.bounds.size
  view.effectiveAppearance.performAsCurrentDrawingAppearance {
    view.cacheDisplay(in: view.bounds, to: rep)
  }
  if let path = ProcessInfo.processInfo.environment["TINYSTATS_ROTATE_SNAPSHOT_DIR"] {
    let directory = URL(fileURLWithPath: path, isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    try #require(rep.representation(using: .png, properties: [:]))
      .write(to: directory.appendingPathComponent(name + ".png"))
  }
  return rep
}

/// A slot with live-style input, advanced by whole dwells. `cuts` is the number of
/// completed rotation cuts (0 shows the first readout, 2 the third, 8 the last).
@MainActor private func slotView(appearance: NSAppearance.Name, cuts: Int = 0) -> RotateSlotView {
  let view = RotateSlotView()
  view.appearance = NSAppearance(named: appearance)
  view.readouts = rotateReadouts()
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

/// Renders the Rotate slot offscreen for the required states: GPU on screen with nine
/// readouts and mixed bands, the first readout, the last readout, in light and dark
/// appearance at 2× backing scale. PNGs are written when
/// `TINYSTATS_ROTATE_SNAPSHOT_DIR` is set; otherwise the bitmap is only asserted.
@Test @MainActor func rotateSlotRendersMixedBandsPositionsAndAppearances() throws {
  struct Case {
    let name: String
    let appearance: NSAppearance.Name
    let cuts: Int
  }
  let cases = [
    Case(name: "rotate-gpu-9-mixed-light", appearance: .aqua, cuts: 2),
    Case(name: "rotate-gpu-9-mixed-dark", appearance: .darkAqua, cuts: 2),
    Case(name: "rotate-first-light", appearance: .aqua, cuts: 0),
    Case(name: "rotate-first-dark", appearance: .darkAqua, cuts: 0),
    Case(name: "rotate-last-light", appearance: .aqua, cuts: 8),
    Case(name: "rotate-last-dark", appearance: .darkAqua, cuts: 8),
  ]
  for testCase in cases {
    let view = slotView(appearance: testCase.appearance, cuts: testCase.cuts)
    #expect(view.bounds.width > 15)
    let rep = try render(view, name: testCase.name)
    #expect(rep.pixelsWide == Int(view.bounds.width) * 2)
    #expect(rep.pixelsHigh == 48)
  }
}

@Test @MainActor func rotateSlotKeepsOneFixedWidthAcrossTheWholeCycle() throws {
  let view = slotView(appearance: .aqua)
  let width = view.preferredWidth
  for cut in 1...10 {
    view.tick(now: Double(cut) * RotateAdvancer.dwell, clockOnly: false)
    view.interruptCut()
    #expect(view.preferredWidth == width)
  }
  // The wrap returns to the first readout without changing the width either.
  view.tick(now: 9 * RotateAdvancer.dwell, clockOnly: false)
  view.interruptCut()
  #expect(view.preferredWidth == width)
}

@Test @MainActor func rotateSlotSpeaksPositionAndEveryElevatedReadout() throws {
  let attention =
    "Attention: Sensors thermal state Critical, 52 degrees; CPU utilization elevated, 23 percent; Power battery low, 18 percent."
  #expect(
    slotView(appearance: .aqua, cuts: 2).spokenSummary() == "GPU 12 percent, 3 of 9. \(attention)")
  // The first readout has an empty top row and the same attention list.
  #expect(slotView(appearance: .aqua).spokenSummary() == "CPU 23 percent, 1 of 9. \(attention)")
  // The wrap returns to the first readout.
  #expect(
    slotView(appearance: .aqua, cuts: 9).spokenSummary() == "CPU 23 percent, 1 of 9. \(attention)")
  // Unavailable readouts are skipped and get no position.
  var missing = rotateReadouts()
  missing[1].value = "—"
  let view = RotateSlotView()
  view.appearance = NSAppearance(named: .aqua)
  view.readouts = missing
  view.bands = rotateBands()
  view.tick(now: 0, clockOnly: false)
  view.frame = .init(x: 0, y: 0, width: view.preferredWidth, height: 24)
  #expect(view.spokenSummary() == "CPU 23 percent, 1 of 8. \(attention)")
}

@Test @MainActor func rotateSlotClicksOpenTheOverviewFromEverywhere() throws {
  let view = slotView(appearance: .aqua)
  #expect(view.segments.count == 1)
  #expect(view.segments.first?.module == .overview)
  for x in [CGFloat(0), 3, view.bounds.width - 1] {
    #expect(view.module(at: x) == .overview)
  }
}

@Test @MainActor func rotateControllerRoutesItsSingleItemToTheOverview() throws {
  _ = NSApplication.shared
  let renderer = MenuBarReadoutView()
  renderer.readouts = [Module.cpu, .memory].map {
    MenuBarStyleExample.readout(module: $0, style: .stacked, settings: Settings())
  }
  let button = NSButton(frame: .init(x: 0, y: 0, width: renderer.preferredWidth, height: 24))
  renderer.frame = button.bounds
  button.addSubview(renderer)
  let rotating = StatusItemController(
    targets: [.init(module: .cpu, button: button, readout: renderer)], rotating: true)
  #expect(rotating.isCombined && rotating.isRotating)
  // Keyboard/VoiceOver activation and every click open the overall summary.
  #expect(rotating.targets.map(\.module) == [.overview])
  let combined = StatusItemController(
    targets: [.init(module: .cpu, button: button, readout: renderer)], combined: true)
  #expect(!combined.isRotating)
  #expect(combined.targets.map(\.module) == [.cpu])
}

@Test @MainActor func rotateSlotCutsAreBoundedCoverLayersThatInterruptToTheEndState() throws {
  let view = slotView(appearance: .aqua)
  view.tick(now: RotateAdvancer.dwell, clockOnly: false)
  // The cut plays on a cover layer; the resting drawing beneath stays hidden.
  #expect(view.subviews.contains { $0 is RotateCutFrameView })
  view.interruptCut()
  #expect(!view.subviews.contains { $0 is RotateCutFrameView })
  #expect(view.spokenSummary().hasPrefix("Memory 58 percent, 2 of 9"))
  _ = try render(view, name: "rotate-after-cut")
  // Opening the dropdown mid-cut jumps to the end state.
  view.tick(now: 2 * RotateAdvancer.dwell, clockOnly: false)
  view.popoverOpen = true
  #expect(!view.subviews.contains { $0 is RotateCutFrameView })
  // Frozen while open: further ticks do not advance the rotation.
  for _ in 0..<5 {
    view.tick(now: 40 * RotateAdvancer.dwell, clockOnly: false)
  }
  #expect(view.spokenSummary().hasPrefix("GPU 12 percent, 3 of 9"))
  // Clock-only deliveries refresh text without advancing.
  let frozen = view.spokenSummary()
  view.tick(now: 80 * RotateAdvancer.dwell, clockOnly: true)
  #expect(view.spokenSummary() == frozen)
}

/// Immediate-mode glyph sheet proving every face of the round-6c family draws ink.
@MainActor private final class RotateGlyphGallery: NSView {
  override func draw(_ dirtyRect: NSRect) {
    let faces: [RotateGlyphs.Glyph] = [
      .cpu, .gpu, .mem, .ssd, .net, .temp, .bat75, .bat25, .time, .wx,
    ]
    var x: CGFloat = 0
    for face in faces {
      RotateGlyphs.draw(face, center: .init(x: x + 8, y: 12), size: 13, color: .black)
      x += 16
    }
  }
}

@Test @MainActor func rotateGlyphFamilyDrawsEveryFace() throws {
  for appearance in [NSAppearance.Name.aqua, .darkAqua] {
    let gallery = RotateGlyphGallery(
      frame: .init(x: 0, y: 0, width: 160, height: 24))
    gallery.appearance = NSAppearance(named: appearance)
    let rep = try render(gallery, name: "rotate-glyphs-\(appearance.rawValue.lowercased())")
    #expect(rep.pixelsWide == 320 && rep.pixelsHigh == 48)
  }
}
