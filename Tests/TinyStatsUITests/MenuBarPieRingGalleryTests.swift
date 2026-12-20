import AppKit
import Testing

@testable import TinyStats
@testable import TinyStatsCore

/// Explicit opt-in PR evidence for the restored pie and ring gauges. Uses the production
/// renderer and local fixtures only; it never asks for screen access or touches the real
/// menu bar.
@MainActor private final class PieRingGallery: NSView {
  override var isFlipped: Bool { true }
  func label(
    _ text: String, x: CGFloat, y: CGFloat, width: CGFloat, color: NSColor, size: CGFloat = 11,
    medium: Bool = false
  ) {
    let field = NSTextField(labelWithString: text)
    field.font = .systemFont(ofSize: size, weight: medium ? .medium : .regular)
    field.textColor = color
    field.lineBreakMode = .byTruncatingTail
    field.frame = .init(x: x, y: y, width: width, height: 18)
    addSubview(field)
  }
  func strip(x: CGFloat, y: CGFloat, width: CGFloat, height: CGFloat, dark: Bool) {
    let view = NSView(frame: .init(x: x, y: y, width: width, height: height))
    view.wantsLayer = true
    view.layer?.backgroundColor =
      (dark ? NSColor(calibratedWhite: 0.16, alpha: 1) : NSColor(calibratedWhite: 0.97, alpha: 1))
      .cgColor
    view.layer?.cornerRadius = 4
    addSubview(view)
  }
  override func draw(_ dirtyRect: NSRect) {
    NSColor(calibratedWhite: 0.9, alpha: 1).setFill()
    NSRect(x: 0, y: 0, width: bounds.width / 2, height: bounds.height).fill()
    NSColor(calibratedWhite: 0.1, alpha: 1).setFill()
    NSRect(x: bounds.width / 2, y: 0, width: bounds.width / 2, height: bounds.height).fill()
  }
}

@MainActor private func galleryPNG(_ view: NSView) throws -> Data {
  let rep = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
  view.cacheDisplay(in: view.bounds, to: rep)
  return try #require(rep.representation(using: .png, properties: [:]))
}

@Test @MainActor func menuBarPieRingGallery() throws {
  guard let folderPath = ProcessInfo.processInfo.environment["TINYSTATS_PIE_RING_GALLERY"] else {
    return
  }
  _ = NSApplication.shared
  let folder = URL(fileURLWithPath: folderPath, isDirectory: true)
  try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
  var examples = Settings()
  examples.styles[Module.disks.rawValue] = .stacked

  // (a) Menu bar readouts: Disk and Memory pie and ring, beside the text style they replace,
  // at native height in light and dark bars, including the unavailable state.
  let rows: [(String, Module, MenuBarStyle, Double?)] = [
    ("Disk (SSD) · Label + value (reference)", .disks, .stacked, 64),
    ("Disk (SSD) · Pie gauge", .disks, .pie, 64),
    ("Disk (SSD) · Ring gauge", .disks, .ring, 64),
    ("Memory · Label + value (reference)", .memory, .stacked, 68),
    ("Memory · Pie gauge", .memory, .pie, 68),
    ("Memory · Ring gauge", .memory, .ring, 68),
    ("Disk (SSD) · Pie gauge, 0%", .disks, .pie, 0),
    ("Disk (SSD) · Ring gauge, 100%", .disks, .ring, 100),
    ("Memory · Pie gauge, unavailable", .memory, .pie, nil),
    ("Memory · Ring gauge, unavailable", .memory, .ring, nil),
  ]
  let rowHeight: CGFloat = 34
  let top: CGFloat = 46
  let height = top + CGFloat(rows.count) * rowHeight + 20
  let canvas = PieRingGallery(frame: .init(x: 0, y: 0, width: 920, height: height))
  for column in 0..<2 {
    let appearance = NSAppearance(named: column == 0 ? .aqua : .darkAqua)
    let originX = CGFloat(column) * 460
    let ink: NSColor = column == 0 ? .black : .white
    canvas.label(
      column == 0 ? "Light menu bar" : "Dark menu bar", x: originX + 18, y: 16, width: 300,
      color: ink, size: 13, medium: true)
    var y = top
    for (title, module, style, progress) in rows {
      canvas.strip(x: originX + 12, y: y + 2, width: 436, height: 28, dark: column == 1)
      canvas.label(title, x: originX + 22, y: y + 9, width: 200, color: ink)
      var readout = MenuBarStyleExample.readout(module: module, style: style, settings: examples)
      if let progress {
        readout.progress = progress
        readout.value = String(format: "%.0f%%", progress)
      } else {
        readout.progress = nil
        readout.value = "—"
      }
      let renderer = MenuBarReadoutView(
        frame: .init(x: originX + 250, y: y + 4, width: 190, height: 22))
      renderer.appearance = appearance
      renderer.readouts = [readout]
      renderer.frame.size.width = min(190, renderer.preferredWidth)
      canvas.addSubview(renderer)
      y += rowHeight
    }
  }
  try galleryPNG(canvas).write(to: folder.appendingPathComponent("pie-ring-menu-bar.png"))

  // (b) A combined item: the gauges sit beside an existing style and the item bounds stay fixed.
  let combined = PieRingGallery(frame: .init(x: 0, y: 0, width: 640, height: 148))
  let combinedRows: [(String, [(Module, MenuBarStyle)])] = [
    ("SSD text · MEM pie · SSD ring", [(.disks, .stacked), (.memory, .pie), (.disks, .ring)]),
    ("MEM text · SSD ring · MEM pie", [(.memory, .stacked), (.disks, .ring), (.memory, .pie)]),
  ]
  for column in 0..<2 {
    let appearance = NSAppearance(named: column == 0 ? .aqua : .darkAqua)
    let ink: NSColor = column == 0 ? .black : .white
    let originX = CGFloat(column) * 320
    combined.label(
      column == 0 ? "Light · One layout" : "Dark · One layout", x: originX + 16, y: 8,
      width: 280, color: ink, size: 12, medium: true)
    var y: CGFloat = 30
    for (title, modules) in combinedRows {
      combined.strip(x: originX + 8, y: y, width: 300, height: 28, dark: column == 1)
      let readouts = modules.map { module, style in
        MenuBarStyleExample.readout(module: module, style: style, settings: examples)
      }
      let renderer = MenuBarReadoutView(
        frame: .init(x: originX + 12, y: y + 3, width: 292, height: 22))
      renderer.appearance = appearance
      renderer.readouts = readouts
      renderer.frame.size.width = min(292, renderer.preferredWidth)
      combined.addSubview(renderer)
      combined.label(
        title, x: originX + 12, y: y + 30, width: 296, color: ink, size: 10)
      y += 62
    }
  }
  try galleryPNG(combined).write(to: folder.appendingPathComponent("pie-ring-combined.png"))

  // (c) Style pickers with the restored tiles, selected on pie and ring.
  let pickerCanvas = PieRingGallery(frame: .init(x: 0, y: 0, width: 800, height: 340))
  for column in 0..<2 {
    let appearance = NSAppearance(named: column == 0 ? .aqua : .darkAqua)
    let ink: NSColor = column == 0 ? .black : .white
    let originX = CGFloat(column) * 400
    pickerCanvas.label(
      column == 0 ? "Light menu bar · picture styles" : "Dark menu bar · picture styles",
      x: originX + 16, y: 12, width: 360, color: ink, size: 12, medium: true)
    var y: CGFloat = 38
    for (module, title, selected) in [
      (Module.disks, "Disks (SSD)", MenuBarStyle.pie),
      (.memory, "Memory", .ring),
      (.battery, "Power", .pie),
    ] {
      pickerCanvas.label(
        title, x: originX + 16, y: y, width: 360, color: ink, size: 11, medium: true)
      y += 20
      var pickerSettings = Settings()
      pickerSettings.styles[module.rawValue] = selected
      let picker = MenuBarStylePicker(
        module: module, settings: pickerSettings, tileHeight: 36)
      picker.appearance = appearance
      picker.frame = .init(x: originX + 16, y: y, width: 360, height: 44)
      picker.layoutSubtreeIfNeeded()
      picker.selectItem(withTitle: selected.title)
      picker.frame.size.height =
        (picker.tiles.map(\.frame.maxY).max() ?? 44) + 4
      pickerCanvas.addSubview(picker)
      y += picker.frame.height + 14
    }
  }
  try galleryPNG(pickerCanvas).write(
    to: folder.appendingPathComponent("pie-ring-style-pickers.png"))
}
