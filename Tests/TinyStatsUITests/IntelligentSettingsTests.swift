import AppKit
import Testing

@testable import TinyStats
@testable import TinyStatsCore

@MainActor private func intelligentDescendants(_ root: NSView) -> [NSView] {
  var result = root.subviews
  for child in root.subviews { result.append(contentsOf: intelligentDescendants(child)) }
  return result
}

@MainActor private func intelligentLayoutControl(_ root: NSView) throws -> NSSegmentedControl {
  try #require(
    intelligentDescendants(root).compactMap { $0 as? NSSegmentedControl }.first {
      $0.accessibilityLabel() == "Menu bar layout"
    })
}

@Test @MainActor func intelligentSettingsHideStyleControlsAndKeepNonStyleChoices() throws {
  _ = NSApplication.shared
  var settings = Settings()
  settings.layout = .rotate
  settings.readouts = [.cpu, .memory, .sensors, .battery, .clock]
  settings.styles = [
    "cpu": .cores, "memory": .historyValue, "sensors": .historyValue, "battery": .battery,
    "clock": .text,
  ]
  settings.appearances = [
    "cpu": .init(size: .large, color: .automatic),
    "memory": .init(size: .compact, color: .automatic),
    "clock": .init(size: .large, color: .automatic),
  ]
  settings.batteryMenu.format = .time
  settings.clockMenu.custom = true
  let original = settings
  let controller = PreferencesController(
    settings: settings, interfaces: [], snapshot: Snapshot(), history: [],
    initialPage: .menuBar)
  defer { controller.close() }
  let root = try #require(controller.window?.contentView)
  root.layoutSubtreeIfNeeded()
  let views = intelligentDescendants(root)
  let layout = try intelligentLayoutControl(root)
  #expect(layout.selectedSegment == 2)
  #expect((0..<3).map { layout.toolTip(forSegment: $0) } == ["Separate", "One", "Intelligent"])
  let preview = try #require(views.compactMap { $0 as? MenuBarPreviewView }.first)
  #expect(preview.renderers.first is RotateSlotView)
  // Static explanation is visible; everything style/font-specific is hidden.
  let note = try #require(
    views.compactMap { $0 as? NSTextField }.first {
      $0.stringValue.contains("Intelligent chooses the best display")
    })
  #expect(!note.isHiddenOrHasHiddenAncestor)
  let disclosure = try #require(
    views.compactMap { $0 as? NSButton }.first {
      $0.accessibilityLabel() == "Customize menu bar styles"
    })
  #expect(disclosure.isHiddenOrHasHiddenAncestor)
  #expect(
    views.compactMap { $0 as? MenuBarStylePicker }.allSatisfy { $0.isHiddenOrHasHiddenAncestor })
  let sizePopups = views.compactMap { $0 as? NSPopUpButton }.filter {
    ($0.accessibilityLabel() ?? "").hasSuffix("menu bar font size")
  }
  #expect(!sizePopups.isEmpty && sizePopups.allSatisfy { $0.isHiddenOrHasHiddenAncestor })
  for title in ["Battery formats…", "Clock formats…"] {
    let button = try #require(views.compactMap { $0 as? NSButton }.first { $0.title == title })
    #expect(button.isHiddenOrHasHiddenAncestor, "\(title)")
  }
  // Membership/order, weight, sensor choice and power visibility remain available.
  let customization = try #require(views.compactMap { $0 as? MenuBarCustomization }.first)
  #expect(!customization.isHiddenOrHasHiddenAncestor)
  let weight = try #require(
    views.compactMap { $0 as? NSSegmentedControl }.first {
      $0.accessibilityLabel() == "Menu bar weight"
    })
  #expect(!weight.isHiddenOrHasHiddenAncestor)
  let sensor = try #require(
    views.compactMap { $0 as? NSPopUpButton }.first {
      $0.accessibilityLabel() == "Menu bar sensor"
    })
  #expect(!sensor.isHiddenOrHasHiddenAncestor)
  let power = try #require(controller.powerVisibility)
  #expect(!power.isHiddenOrHasHiddenAncestor)
  // When Settings opens already in Intelligent, the Sensors tool header stays inline.
  let sensorHeader = try #require(sensor.superview as? MenuBarStyleHeader)
  #expect(sensorHeader.bounds.height <= 38.5, "opened header height \(sensorHeader.bounds.height)")
  #expect(sensorHeader.bounds.contains(sensor.frame))
  // Standard live preview still carries the saved styles for when they are restored.
  #expect(preview.renderers.flatMap(\.readouts).map(\.style).contains(.cores))

  // Leaving Intelligent restores the style editor and every saved choice untouched.
  var saved: Settings?
  controller.onChange = { saved = $0 }
  layout.selectedSegment = 0
  #expect(NSApp.sendAction(try #require(layout.action), to: layout.target, from: layout))
  let changed = try #require(saved)
  #expect(changed.layout == .separate)
  #expect(changed.styles == original.styles)
  #expect(changed.appearances == original.appearances)
  #expect(changed.batteryMenu == original.batteryMenu)
  #expect(changed.clockMenu == original.clockMenu)
  root.layoutSubtreeIfNeeded()
  #expect(note.isHiddenOrHasHiddenAncestor)
  #expect(!disclosure.isHiddenOrHasHiddenAncestor)
  let cpuPicker = try #require(
    views.compactMap { $0 as? MenuBarStylePicker }.first { $0.module == .cpu })
  #expect(!cpuPicker.isHiddenOrHasHiddenAncestor)
  #expect(cpuPicker.selectedStyle == .cores)
  controller.selectStyleModule(.battery)
  root.layoutSubtreeIfNeeded()
  let batteryFormats = try #require(
    views.compactMap { $0 as? NSButton }.first { $0.title == "Battery formats…" })
  #expect(!batteryFormats.isHiddenOrHasHiddenAncestor)
  #expect(!power.isHiddenOrHasHiddenAncestor)
  #expect(sizePopups.allSatisfy { !$0.isHidden })

  // Returning to Intelligent hides them again without rewriting preferences.
  layout.selectedSegment = 2
  #expect(NSApp.sendAction(try #require(layout.action), to: layout.target, from: layout))
  root.layoutSubtreeIfNeeded()
  #expect(try #require(saved).layout == .rotate)
  #expect(try #require(saved).styles == original.styles)
  #expect(try #require(saved).appearances == original.appearances)
  #expect(note.isHiddenOrHasHiddenAncestor == false)
  #expect(disclosure.isHiddenOrHasHiddenAncestor)
  #expect(
    views.compactMap { $0 as? MenuBarStylePicker }.allSatisfy { $0.isHiddenOrHasHiddenAncestor })
}

@Test @MainActor func intelligentSettingsPreviewUsesProductionFacesAndLiveBands() throws {
  _ = NSApplication.shared
  var settings = Settings()
  settings.layout = .rotate
  settings.readouts = [.cpu, .memory]
  var snapshot = Snapshot()
  snapshot.cpu = CPUReading(usage: 20, cores: [20], load: [])
  snapshot.memory = MemoryReading(
    total: 100, active: 20, inactive: 0, wired: 0, compressed: 0, free: 80, speculative: 0,
    purgeable: 0, swapUsed: 0, swapTotal: 0, pressure: 1)
  let controller = PreferencesController(
    settings: settings, interfaces: [], snapshot: snapshot, history: [],
    initialPage: .menuBar)
  defer { controller.close() }
  controller.window?.orderFront(nil)
  let root = try #require(controller.window?.contentView)
  let preview = try #require(
    intelligentDescendants(root).compactMap { $0 as? MenuBarPreviewView }.first)
  let renderer = try #require(preview.renderers.first as? RotateSlotView)
  #expect(renderer.readouts.map(\.module) == [.cpu, .memory])
  controller.updateMenuBarContext(
    appearance: NSAppearance(named: .darkAqua), order: [], height: 24, paused: false)
  controller.update(snapshot, history: [])
  #expect(renderer.bands[.cpu] == RotateBand.none)
  // Sustained high CPU arms the live preview band after the same 10 s hysteresis.
  snapshot.uptime = 10
  snapshot.cpu = CPUReading(usage: 95, cores: [95], load: [])
  controller.update(snapshot, history: [])
  #expect(renderer.bands[.cpu] == RotateBand.none)
  snapshot.uptime = 20
  controller.update(snapshot, history: [])
  #expect(renderer.bands[.cpu] == RotateBand.high)
  #expect(renderer.effectiveAppearance.name == .darkAqua)
  // The renderer is the real production slot and draws ink in both appearances.
  let bitmap = try #require(
    NSBitmapImageRep(
      bitmapDataPlanes: nil, pixelsWide: Int(ceil(renderer.bounds.width * 2)),
      pixelsHigh: 48, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
      colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
  bitmap.size = renderer.bounds.size
  renderer.effectiveAppearance.performAsCurrentDrawingAppearance {
    renderer.cacheDisplay(in: renderer.bounds, to: bitmap)
  }
  var ink = 0
  for y in 0..<bitmap.pixelsHigh {
    for x in 0..<bitmap.pixelsWide where (bitmap.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.03 {
      ink += 1
    }
  }
  #expect(ink > 30)
}
