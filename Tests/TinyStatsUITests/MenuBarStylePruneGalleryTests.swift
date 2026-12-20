import AppKit
import Testing

@testable import TinyStats
@testable import TinyStatsCore

/// Explicit opt-in PR evidence. Uses the production renderer and local fixtures only; it
/// never asks for screen access or touches the real menu bar.
@MainActor private final class StylePruneGallery: NSView {
  override var isFlipped: Bool { true }
  func drawLabel(_ text: String, in rect: NSRect, color: NSColor, size: CGFloat = 11) {
    (text as NSString).draw(
      in: rect,
      withAttributes: [
        .font: NSFont.systemFont(ofSize: size), .foregroundColor: color,
      ])
  }
  func addLabel(
    _ text: String, x: CGFloat, y: CGFloat, width: CGFloat, color: NSColor, size: CGFloat = 11,
    medium: Bool = false
  ) {
    let label = NSTextField(labelWithString: text)
    label.font = .systemFont(ofSize: size, weight: medium ? .medium : .regular)
    label.textColor = color
    label.frame = .init(x: x, y: y, width: width, height: 18)
    addSubview(label)
  }
  func addRowBackground(x: CGFloat, y: CGFloat, dark: Bool) {
    let strip = NSView(frame: .init(x: x, y: y, width: 436, height: 28))
    strip.wantsLayer = true
    strip.layer?.backgroundColor =
      (dark ? NSColor(calibratedWhite: 0.2, alpha: 1) : NSColor(calibratedWhite: 0.98, alpha: 1))
      .cgColor
    strip.layer?.cornerRadius = 4
    addSubview(strip)
  }
  override func draw(_ dirtyRect: NSRect) {
    NSColor(calibratedWhite: 0.92, alpha: 1).setFill()
    NSRect(x: 0, y: 0, width: bounds.width / 2, height: bounds.height).fill()
    NSColor(calibratedWhite: 0.12, alpha: 1).setFill()
    NSRect(x: bounds.width / 2, y: 0, width: bounds.width / 2, height: bounds.height).fill()
    for (column, title) in ["Light menu bar", "Dark menu bar"].enumerated() {
      let x = CGFloat(column) * bounds.width / 2
      drawLabel(
        title, in: .init(x: x + 18, y: 14, width: 300, height: 20),
        color: column == 0 ? .black : .white, size: 13)
    }
  }
}

@MainActor private func galleryPNG(_ view: NSView) throws -> Data {
  let rep = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
  view.cacheDisplay(in: view.bounds, to: rep)
  return try #require(rep.representation(using: .png, properties: [:]))
}

@Test @MainActor func menuBarStylePruneGallery() throws {
  guard let folderPath = ProcessInfo.processInfo.environment["TINYSTATS_STYLE_PRUNE_GALLERY"] else {
    return
  }
  _ = NSApplication.shared
  let folder = URL(fileURLWithPath: folderPath, isDirectory: true)
  try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

  // (a) Power style grid: the percentage battery tile is the default selection.
  var settings = Settings()
  settings.theme = .light
  let picker = MenuBarStylePicker(module: .battery, settings: settings, tileHeight: 40)
  picker.frame = .init(x: 0, y: 0, width: 360, height: 48)
  picker.layoutSubtreeIfNeeded()
  #expect(picker.selectedStyle == .battery)
  let gridCanvas = NSView(frame: .init(x: 0, y: 0, width: 360, height: 56))
  gridCanvas.wantsLayer = true
  gridCanvas.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
  picker.frame.origin = .init(x: 0, y: 8)
  gridCanvas.addSubview(picker)
  try galleryPNG(gridCanvas).write(to: folder.appendingPathComponent("power-style-grid.png"))

  // (b) Surviving styles per module, light and dark, with real production rendering.
  let rows: [(String, [MenuBarStyle])] = [
    ("CPU · percentage", [.text, .stacked, .historyValue, .cores, .pie, .ring]),
    ("Power · battery", [.battery, .batteryPlain, .text, .stacked, .historyValue, .pie, .ring]),
    ("Network", [.text, .stacked, .historyValue]),
  ]
  let rowHeight: CGFloat = 34
  let top: CGFloat = 44
  let height = top + rows.reduce(CGFloat.zero) { $0 + 24 + CGFloat($1.1.count) * rowHeight } + 10
  let canvas = StylePruneGallery(frame: .init(x: 0, y: 0, width: 920, height: height))
  let modules: [String: Module] = [
    "CPU · percentage": .cpu, "Power · battery": .battery, "Network": .network,
  ]
  for column in 0..<2 {
    let appearance = NSAppearance(named: column == 0 ? .aqua : .darkAqua)
    let originX = CGFloat(column) * 460
    var y = top
    for (title, styles) in rows {
      let ink: NSColor = column == 0 ? .black : .white
      canvas.addLabel(
        title, x: originX + 18, y: y, width: 300, color: ink, size: 12, medium: true)
      y += 24
      for style in styles {
        canvas.addRowBackground(x: originX + 12, y: y + 2, dark: column == 1)
        canvas.addLabel(style.title, x: originX + 22, y: y + 9, width: 190, color: ink)
        let module = modules[title] ?? .cpu
        let readout = MenuBarStyleExample.readout(
          module: module, style: style, settings: settings, batteryState: .draining)
        let renderer = MenuBarReadoutView(
          frame: .init(x: originX + 220, y: y + 4, width: 220, height: 24))
        renderer.appearance = appearance
        renderer.readouts = [readout]
        renderer.frame.size.width = min(220, renderer.preferredWidth)
        canvas.addSubview(renderer)
        y += rowHeight
      }
    }
  }
  try galleryPNG(canvas).write(to: folder.appendingPathComponent("menu-bar-styles-light-dark.png"))

  // (c) The Battery formats window: no percentage caption switch remains.
  var editorSettings = Settings()
  editorSettings.readouts = [.battery]
  editorSettings.theme = .light
  var snapshot = Snapshot()
  snapshot.batteries = [
    .init(
      name: "Example", percent: 72, charging: false, externalPower: false,
      minutesRemaining: 195, cycles: nil, health: nil, watts: -8.4, fullyCharged: nil)
  ]
  let editor = BatteryMenuController(settings: editorSettings, snapshot: snapshot, history: [])
  defer { editor.close() }
  editor.window?.setContentSize(.init(width: 660, height: 900))
  editor.updateMenuBarContext(appearance: NSAppearance(named: .aqua), height: 24, paused: false)
  editor.showWindow(nil)
  let root = try #require(editor.window?.contentView)
  root.layoutSubtreeIfNeeded()
  editor.window?.displayIfNeeded()
  #expect(
    !descendantViews(root).compactMap { $0 as? SystemSettingSwitch }.contains {
      $0.title.contains("percentage")
    })
  try galleryPNG(root).write(to: folder.appendingPathComponent("battery-formats-window.png"))
}

@MainActor private func descendantViews(_ view: NSView) -> [NSView] {
  view.subviews.flatMap { [$0] + descendantViews($0) }
}
