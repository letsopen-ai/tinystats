import AppKit
import Testing

@testable import TinyStats
@testable import TinyStatsCore

/// Deterministic fixtures for the Rotate slot; nothing here touches the real menu bar.
@MainActor private func rotateReadouts() -> [MenuBarReadout] {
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

@Test @MainActor func rotateSlotWidthStaysFixedWhenValuesChange() throws {
  let view = slotView(appearance: .aqua)
  let width = view.preferredWidth
  #expect(width >= CGFloat(RotateSlotMetrics.leadingColumn) + RotateSlotView.minimumTextColumn)
  // Percent readouts moving from one to three digits, a shorter clock, a longer weather
  // reading and a different network rate never move the item.
  for (module, value) in [
    (Module.cpu, "9%"), (.cpu, "100%"), (.memory, "7%"), (.memory, "100%"), (.gpu, "100%"),
    (.disks, "100%"), (.battery, "100%"), (.sensors, "100°"), (.weather, "-12°"),
    (.clock, "9:05"),
  ] {
    var readouts = view.readouts
    let index = try #require(readouts.firstIndex { $0.module == module })
    readouts[index].value = value
    view.readouts = readouts
    #expect(view.preferredWidth == width, "\(module) \(value)")
  }
  var readouts = view.readouts
  let network = try #require(readouts.firstIndex { $0.module == .network })
  readouts[network].value = "↑ 999 MB/s"
  readouts[network].secondary = "↓ 1.0 KB/s"
  view.readouts = readouts
  #expect(view.preferredWidth == width)
}

@Test @MainActor func rotateSlotSizesItsTextColumnFromTemplatesNotCurrentValues() throws {
  // A single short readout still reserves the design's 50 pt column and its "100%" template.
  let view = RotateSlotView()
  view.readouts = [rotateReadouts()[0]]
  let leading = CGFloat(RotateSlotMetrics.leadingColumn)
  let trailing = CGFloat(RotateSlotMetrics.trailingPadding)
  #expect(
    view.preferredWidth >= leading + RotateSlotView.minimumTextColumn + trailing)
  let before = view.preferredWidth
  var wide = view.readouts
  wide[0].value = "100%"
  view.readouts = wide
  #expect(view.preferredWidth == before)
}

@Test @MainActor func rotateSlotSpeaksElevatedThermalStateWithoutNamingFair() throws {
  var readouts = rotateReadouts()
  readouts.removeAll { $0.module == .battery }
  let view = RotateSlotView()
  view.readouts = readouts
  view.bands = [.sensors: .midHigh]
  view.tick(now: 0, clockOnly: false)
  let summary = view.spokenSummary()
  #expect(summary.contains("Sensors thermal state elevated"))
  #expect(!summary.contains("Fair"))
}

// MARK: - Regression: review round 1

/// Counts pixels with any ink in a rendered bitmap.
private func inkPixels(_ rep: NSBitmapImageRep) -> Int {
  var count = 0
  for y in 0..<rep.pixelsHigh {
    for x in 0..<rep.pixelsWide where (rep.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.01 {
      count += 1
    }
  }
  return count
}

private func cgImage(_ value: Any?) -> CGImage? {
  guard let object = value as AnyObject?, CFGetTypeID(object) == CGImage.typeID else {
    return nil
  }
  return unsafeDowncast(object, to: CGImage.self)
}

private func inkPixels(_ image: CGImage) -> Int {
  let width = image.width
  let height = image.height
  var pixels = [UInt8](repeating: 0, count: width * height * 4)
  let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
    guard
      let context = CGContext(
        data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
        bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { return false }
    context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
    return true
  }
  guard drawn else { return 0 }
  return stride(from: 3, to: pixels.count, by: 4).filter { pixels[$0] > 2 }.count
}

@Test @MainActor func rotateCutShowsItsEndStateAndNeverEndsOnABlankFrame() throws {
  let view = slotView(appearance: .aqua)
  view.tick(now: RotateAdvancer.dwell, clockOnly: false)
  let cover = try #require(view.cutCover)
  let layer = try #require(cover.layer)
  let animation = try #require(
    layer.animation(forKey: RotateCutFrameView.animationKey) as? CAKeyframeAnimation)
  let values = try #require(animation.values)
  let keyTimes = try #require(animation.keyTimes)
  // A discrete keyframe animation takes one more key time than values, so the final
  // end-state frame has its own slice of the cut.
  #expect(keyTimes.count == values.count + 1)
  #expect(keyTimes.first?.doubleValue == 0 && keyTimes.last?.doubleValue == 1)
  #expect(zip(keyTimes, keyTimes.dropFirst()).allSatisfy { $0.doubleValue < $1.doubleValue })
  // The layer's own contents are the last frame, so the cover still shows the end state
  // once the animation is removed, and that frame has ink.
  let end = try #require(cgImage(layer.contents))
  #expect(inkPixels(end) > 0)
  let lastFrame = try #require(cgImage(values.last))
  #expect(end.width == lastFrame.width && end.height == lastFrame.height)
  #expect(inkPixels(end) == inkPixels(lastFrame))
  // Finishing the animation hands over to the resting drawing, which has ink as well.
  cover.animationDidStop(animation, finished: true)
  #expect(!view.isCutting && view.cutCover == nil)
  #expect(!view.subviews.contains { $0 is RotateCutFrameView })
  #expect(inkPixels(try render(view, name: "rotate-after-cut-finished")) > 0)
}

@Test @MainActor func rotateCutIsReleasedWhenTheItemLeavesItsWindow() throws {
  let view = slotView(appearance: .aqua)
  view.tick(now: RotateAdvancer.dwell, clockOnly: false)
  let cover = try #require(view.cutCover)
  #expect(cover.layer?.animation(forKey: RotateCutFrameView.animationKey) != nil)
  view.viewWillMove(toWindow: nil)
  #expect(!view.isCutting)
  #expect(cover.layer?.animation(forKey: RotateCutFrameView.animationKey) == nil)
  #expect(cover.layer?.contents == nil)
  #expect(cover.superview == nil)
}

@Test @MainActor func rotateSlotReservesRoomForTheWidestWeatherLabelsAndFahrenheit() throws {
  let view = slotView(appearance: .aqua)
  let width = view.preferredWidth
  for (label, value) in [
    ("Thunderstorms", "104°F"), ("Partly cloudy", "-12°F"), ("Set location", "100°F"),
  ] {
    var readouts = view.readouts
    let index = try #require(readouts.firstIndex { $0.module == .weather })
    readouts[index].label = label
    readouts[index].value = value
    view.readouts = readouts
    #expect(view.preferredWidth == width, "\(label) \(value)")
  }
  // Every label the real readout can produce fits the reserved column.
  var settings = Settings()
  settings.weather.enabled = true
  settings.weather.source = .manual
  let now = Date()
  let symbols: [String?] = [
    "clearsky_day", "clearsky_night", "fair_day", "fair_night", "partlycloudy_day",
    "partlycloudy_night", "cloudy", "fog", "heavyrainandthunder", "sleet", "heavysnow",
    "lightrain", "somethingnew", nil,
  ]
  for symbol in symbols {
    var snapshot = Snapshot()
    snapshot.timestamp = now
    snapshot.uptime = 100
    snapshot.weather.settings = settings.weather
    snapshot.weather.receivedAt = 100
    snapshot.weather.forecast = WeatherForecast(
      generatedAt: now,
      points: [WeatherPoint(date: now.addingTimeInterval(-60), celsius: 1, symbol: symbol)])
    let label = MenuBarReadout.make(
      module: .weather, snapshot: snapshot, settings: settings, history: []
    ).label
    #expect(
      RotateSlotView.weatherLabelTemplates.contains(label), "\(symbol ?? "nil"): \(label)")
  }
}

@Test @MainActor func rotatePowerLowFaceSurvivesAFailedReadWhileTheBandIsElevated() throws {
  let view = RotateSlotView()
  var readouts = rotateReadouts()
  let index = try #require(readouts.firstIndex { $0.module == .battery })
  readouts[index].powerLowFace = false
  view.readouts = readouts
  view.bands = [.battery: .none]
  #expect(!view.powerLowFace(for: .battery))
  // A failed battery read keeps the band raised: the low face stays with it.
  view.bands = [.battery: .midHigh]
  #expect(view.powerLowFace(for: .battery))
  view.bands = [.battery: .high]
  #expect(view.powerLowFace(for: .battery))
  // Other modules never take the Power face.
  view.bands = [.cpu: .high]
  #expect(!view.powerLowFace(for: .battery) && !view.powerLowFace(for: .cpu))
}

@Test @MainActor func rotateAppDelegatePushesPopoverOpenAndCloseToTheSlot() throws {
  _ = NSApplication.shared
  let screen = try #require(NSScreen.main).frame
  let window = NSWindow(
    contentRect: .init(x: screen.minX + 100, y: screen.maxY - 110, width: 300, height: 60),
    styleMask: [.titled], backing: .buffered, defer: false)
  window.isReleasedWhenClosed = false
  window.orderFrontRegardless()
  let slot = slotView(appearance: .aqua)
  let button = NSButton(frame: .init(x: 20, y: 20, width: slot.preferredWidth, height: 24))
  slot.frame = button.bounds
  button.addSubview(slot)
  window.contentView?.addSubview(button)
  let items = StatusItemController(
    targets: [.init(module: .overview, button: button, readout: slot)], rotating: true)
  let app = AppDelegate(
    statusItems: items, popoverInteraction: PopoverInteraction(),
    clickTrace: MenuBarClickTrace(environment: [:]))
  defer {
    app.popoverInteraction.stop()
    app.popover?.close()
    window.close()
  }
  #expect(!slot.popoverOpen)
  app.activateStatusButton(button, event: nil)
  let popover = try #require(app.popover)
  #expect(popover.isShown && slot.popoverOpen)
  popover.close()
  #expect(!popover.isShown && !slot.popoverOpen)
}

@Test @MainActor func rotateControllerPushesTheDropdownToTheSlotAtOnce() throws {
  _ = NSApplication.shared
  let slot = slotView(appearance: .aqua)
  let button = NSButton(frame: .init(x: 0, y: 0, width: slot.preferredWidth, height: 24))
  slot.frame = button.bounds
  button.addSubview(slot)
  let controller = StatusItemController(
    targets: [.init(module: .overview, button: button, readout: slot)], rotating: true)
  // A cut is running when the dropdown opens: it jumps to its end state immediately, with
  // no sampler tick in between, and the rotation freezes.
  slot.tick(now: RotateAdvancer.dwell, clockOnly: false)
  #expect(slot.isCutting)
  controller.setPopoverOpen(true)
  #expect(!slot.isCutting && slot.popoverOpen)
  slot.tick(now: 50 * RotateAdvancer.dwell, clockOnly: false)
  #expect(slot.spokenSummary().hasPrefix("Memory 58 percent, 2 of 9"))
  // Closing releases the freeze at once: the next eligible tick advances again.
  controller.setPopoverOpen(false)
  #expect(!slot.popoverOpen)
  slot.tick(now: 51 * RotateAdvancer.dwell, clockOnly: false)
  #expect(slot.spokenSummary().hasPrefix("GPU 12 percent, 3 of 9"))
  slot.interruptCut()
  // Other layouts have no slot to push to.
  let plain = MenuBarReadoutView()
  let other = StatusItemController(
    targets: [.init(module: .cpu, button: button, readout: plain)], combined: true)
  other.setPopoverOpen(true)
}

@Test @MainActor func rotateControllerResetsItsBandsWhenTheLayoutChanges() throws {
  _ = NSApplication.shared
  let slot = slotView(appearance: .aqua)
  let button = NSButton(frame: .init(x: 0, y: 0, width: slot.preferredWidth, height: 24))
  slot.frame = button.bounds
  button.addSubview(slot)
  let controller = StatusItemController(
    targets: [.init(module: .overview, button: button, readout: slot)], rotating: true)
  var settings = Settings()
  settings.readouts = [.cpu, .memory]
  func hot(at uptime: Double) -> Snapshot {
    var snapshot = Snapshot()
    snapshot.cpu = CPUReading(usage: 95, cores: [], load: [])
    snapshot.uptime = uptime
    return snapshot
  }
  func tick(_ uptime: Double) {
    controller.update(
      snapshot: hot(at: uptime), history: [], settings: settings, clockDate: Date(),
      paused: false)
  }
  tick(0)
  #expect(controller.rotateBands[.cpu] == RotateBand.none)
  tick(10)
  #expect(controller.rotateBands[.cpu] == .high)
  // Hours in another layout, then back: the old band must not show, and the old onset must
  // not skip the sustained wait.
  controller.applyLayout(.separate)
  #expect(controller.rotateBands.isEmpty && !controller.isRotating)
  controller.applyLayout(.rotate)
  #expect(controller.isRotating && controller.rotateBands.isEmpty)
  tick(10_000)
  #expect(controller.rotateBands[.cpu] == RotateBand.none)
  tick(10_009)
  #expect(controller.rotateBands[.cpu] == RotateBand.none)
  tick(10_010)
  #expect(controller.rotateBands[.cpu] == .high)
  // Re-applying the same layout (a readout edit) keeps the running band state.
  controller.applyLayout(.rotate)
  #expect(controller.rotateBands[.cpu] == .high)
}

@Test @MainActor func rotatePowerLowFaceFollowsTheBatteryPowerSourceNotTheChargingState() throws {
  func powerReadout(percent: Double, externalPower: Bool, charging: Bool) -> MenuBarReadout {
    var snapshot = Snapshot()
    snapshot.batteries = [
      BatteryReading(
        name: "InternalBattery-0", percent: percent, charging: charging,
        externalPower: externalPower, minutesRemaining: nil, cycles: nil, health: nil,
        watts: nil)
    ]
    return MenuBarReadout.make(
      module: .battery, snapshot: snapshot, settings: Settings(), history: [])
  }
  // On battery at or below 20%: low face.
  #expect(powerReadout(percent: 18, externalPower: false, charging: false).powerLowFace)
  // On AC and not charging (or full) at a low level: the normal face.
  #expect(!powerReadout(percent: 8, externalPower: true, charging: false).powerLowFace)
  #expect(!powerReadout(percent: 8, externalPower: true, charging: true).powerLowFace)
  // On battery above 20%: the normal face.
  #expect(!powerReadout(percent: 60, externalPower: false, charging: false).powerLowFace)

  // The view takes the face from the readout; only an elevated Power band (which needs an
  // on-battery reading) keeps the low face when the readout no longer carries it.
  let view = RotateSlotView()
  var readouts = rotateReadouts()
  let index = try #require(readouts.firstIndex { $0.module == .battery })
  view.readouts = readouts
  view.bands = [.battery: .midHigh]
  #expect(view.powerLowFace(for: .battery))
  readouts[index].powerLowFace = false
  view.readouts = readouts
  #expect(view.powerLowFace(for: .battery))
  view.bands = [:]
  #expect(!view.powerLowFace(for: .battery))
  #expect(!view.powerLowFace(for: .cpu))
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
