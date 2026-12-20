import AppKit
import Testing

@testable import TinyStats
@testable import TinyStatsCore

@MainActor private func fixture(_ style: MenuBarStyle) -> MenuBarReadout {
  .init(
    label: style == .battery ? "BAT" : "CPU", value: "52%", secondary: nil,
    style: style, charging: style == .battery, progress: 52,
    values: [0, 20, 35, nil, 75, 55, 52], cores: [5, 15, 35, 70, 55, 92, 22, 52])
}

@MainActor private func bitmap(_ view: NSView) throws -> NSBitmapImageRep {
  _ = NSApplication.shared
  let rep = try #require(
    NSBitmapImageRep(
      bitmapDataPlanes: nil,
      pixelsWide: Int(ceil(view.bounds.width * 2)), pixelsHigh: Int(ceil(view.bounds.height * 2)),
      bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
      colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
  rep.size = view.bounds.size
  view.cacheDisplay(in: view.bounds, to: rep)
  return rep
}

@MainActor private func png(_ view: NSView) throws -> Data {
  try #require(try bitmap(view).representation(using: .png, properties: [:]))
}

@Test @MainActor func menuRenderingHandlesStylesSizesAppearancesAndMissingData() throws {
  for appearance in [NSAppearance.Name.aqua, .darkAqua] {
    for size in MenuBarSize.allCases {
      for style in MenuBarStyle.allCases {
        let view = MenuBarReadoutView()
        var reading = fixture(style)
        reading.appearance.size = size
        view.appearance = NSAppearance(named: appearance)
        view.readouts = [reading]
        for height in [22.0, 24, 37] {
          view.frame = .init(x: 0, y: 0, width: view.preferredWidth, height: height)
          #expect(view.preferredWidth.isFinite && view.preferredWidth > 12)
          let populated = try png(view)
          #expect(!populated.isEmpty)
          if [.pie, .ring, .battery, .batteryPlain, .cores, .historyValue].contains(style) {
            var missing = reading
            missing.value = "—"
            missing.progress = nil
            missing.values = [nil, nil]
            missing.cores = []
            missing.charging = false
            view.readouts = [missing]
            let unavailable = try png(view)
            #expect(unavailable != populated)
            missing.progress = 0
            missing.values = [0, 0]
            missing.cores = [0, 0]
            view.readouts = [missing]
            let idle = try png(view)
            #expect(idle != unavailable)
            #expect(idle != populated)
            view.readouts = [reading]
          }
        }
      }
    }
  }
}

@Test @MainActor func menuNetworkWidthAndCombinedLayoutRetainFullValues() throws {
  let view = MenuBarReadoutView()
  var network = MenuBarReadout(
    label: "NET", value: "↑ 3.1 MB/s", secondary: "↓ 93 KB/s", style: .stacked)
  network.isNetwork = true
  view.readouts = [network]
  let compactWidth = view.preferredWidth
  network.value = "↑ 999 GB/s"
  network.secondary = "↓ 999 GB/s"
  view.readouts = [network]
  #expect(view.preferredWidth == compactWidth)
  view.readouts = [fixture(.cores), network, fixture(.value)]
  let combined = view.preferredWidth
  view.paused = true
  #expect(view.preferredWidth == combined + 12)
  view.frame = .init(x: 0, y: 0, width: view.preferredWidth, height: 24)
  #expect(!(try png(view)).isEmpty)
}

@Test(arguments: MenuBarWeight.allCases) @MainActor
func networkRatesKeepStatusWidthAcrossDigitsUnitsAndMissingSamples(weight: MenuBarWeight) throws {
  for style in [MenuBarStyle.stacked, .historyValue, .text, .value] {
    for size in MenuBarSize.allCases {
      var settings = Settings()
      settings.menuBarWeight = weight
      settings.styles["network"] = style
      settings.appearances["network"] = .init(size: size, color: .automatic)
      let view = MenuBarReadoutView()
      view.weight = settings.menuBarWeight
      var widths: [CGFloat] = []
      for rate: Double? in [
        nil, -1, .nan, .infinity, 0, 9, 999, 999.9, 1_000, 9_999, 999_999, 1e9, 1e12,
        .greatestFiniteMagnitude,
      ] {
        var snapshot = Snapshot()
        snapshot.upload = rate
        snapshot.download = rate.map { $0 * 2 }
        let item = MenuBarReadout.make(
          module: .network, snapshot: snapshot, settings: settings, history: [])
        if rate == nil || rate.map({ !$0.isFinite || $0 < 0 }) == true {
          #expect(item.value == "↑ —" && item.secondary == "↓ —")
        }
        view.readouts = [fixture(.cores), item, fixture(.value)]
        widths.append(view.preferredWidth)
      }
      #expect(Set(widths).count == 1)
      view.frame = .init(x: 0, y: 0, width: view.preferredWidth, height: 24)
      #expect(!(try png(view)).isEmpty)
    }
  }
}

@MainActor private final class Gallery: NSView {
  override func draw(_ rect: NSRect) {
    NSColor(calibratedWhite: 0.94, alpha: 1).setFill()
    NSRect(x: 0, y: 0, width: 380, height: bounds.height).fill()
    NSColor(calibratedWhite: 0.1, alpha: 1).setFill()
    NSRect(x: 380, y: 0, width: 380, height: bounds.height).fill()
    for column in 0..<2 {
      let color: NSColor = column == 0 ? .black : .white
      for (index, style) in MenuBarStyle.allCases.enumerated() {
        (style.title as NSString).draw(
          at: .init(x: column * 380 + 20, y: Int(bounds.height) - 112 - index * 46),
          withAttributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: color])
      }
    }
  }
}

/// Explicit opt-in artifact: uses the production renderer with deterministic, local fixtures.
@Test @MainActor func menuStyleGallery() throws {
  guard let path = ProcessInfo.processInfo.environment["TINYSTATS_RENDER_GALLERY"] else { return }
  let gallery = Gallery(frame: .init(x: 0, y: 0, width: 760, height: 730))
  for column in 0..<2 {
    let appearance = NSAppearance(named: column == 0 ? .aqua : .darkAqua)
    var reference: [MenuBarReadout] = [
      .init(label: "CPU", value: "52°", secondary: nil, style: .stacked),
      .init(label: "NET", value: "↑ 3.1 MB/s", secondary: "↓ 93 KB/s", style: .stacked),
      .init(label: "SSD", value: "73%", secondary: nil, style: .stacked),
      .init(label: "CPU", value: "18%", secondary: nil, style: .stacked),
      .init(label: "MEM", value: "47%", secondary: nil, style: .stacked),
    ]
    for index in reference.indices { reference[index].appearance.size = .standard }
    let top = MenuBarReadoutView(frame: .init(x: column * 380 + 14, y: 680, width: 352, height: 24))
    top.appearance = appearance
    top.readouts = reference
    gallery.addSubview(top)
    for (index, style) in MenuBarStyle.allCases.enumerated() {
      let row = MenuBarReadoutView(
        frame: .init(x: column * 380 + 184, y: 614 - index * 46, width: 182, height: 24))
      row.appearance = appearance
      var reading = fixture(style)
      reading.appearance.color = index.isMultiple(of: 2) ? .automatic : .blue
      row.readouts = [reading]
      gallery.addSubview(row)
    }
  }
  try png(gallery).write(to: URL(fileURLWithPath: path))
}

@Test @MainActor func chargingIndicatorRemainsDistinctOnAFullAutomaticBattery() throws {
  let view = MenuBarReadoutView(frame: .init(x: 0, y: 0, width: 55, height: 24))
  for appearance in [NSAppearance.Name.aqua, .darkAqua] {
    view.appearance = NSAppearance(named: appearance)
    var reading = fixture(.battery)
    reading.progress = 100
    reading.charging = false
    view.readouts = [reading]
    let charged = try png(view)
    reading.charging = true
    view.readouts = [reading]
    #expect(try png(view) != charged)
  }
}

@Test @MainActor func perCoreRenderingUsesOnlyVerifiedTopology() throws {
  let view = MenuBarReadoutView()
  var reading = MenuBarReadout(
    label: "CPU", value: "30%", secondary: nil, style: .cores,
    cores: [10, 20, 30, 40], coreKinds: [.efficiency, .efficiency, .performance, .performance])
  view.appearance = NSAppearance(named: .aqua)
  view.readouts = [reading]
  view.frame = .init(x: 0, y: 0, width: view.preferredWidth, height: 24)
  let classified = try png(view)
  reading.coreKinds = []
  view.readouts = [reading]
  #expect(try png(view) != classified)
  reading.appearance.color = .green
  view.readouts = [reading]
  let green = try png(view)
  reading.coreKinds = Array(repeating: .unknown, count: reading.cores.count)
  view.readouts = [reading]
  #expect(try png(view) == green)
  reading.coreKinds = [.efficiency]
  view.readouts = [reading]
  #expect(try png(view) == green)
  reading.coreKinds = [.efficiency, .efficiency, .performance, .performance]
  view.readouts = [reading]
  #expect(try png(view) != green)
}

@Test @MainActor func monochromeCoreBarsRetainKindOpacityAndBoundaryGaps() throws {
  for name in [NSAppearance.Name.aqua, .darkAqua] {
    let view = MenuBarReadoutView()
    view.appearance = NSAppearance(named: name)
    var reading = MenuBarReadout(
      label: "CPU", value: "100%", secondary: nil, style: .cores,
      cores: Array(repeating: 100, count: 8),
      coreKinds: Array(repeating: .efficiency, count: 4)
        + Array(repeating: .performance, count: 4))
    view.readouts = [reading]
    #expect(view.preferredWidth == 26)  // 24pt bars + 2pt group gap; compact has no side padding.
    view.frame = .init(x: 0, y: 0, width: view.preferredWidth, height: 24)
    let image = try bitmap(view)
    func pixel(_ x: CGFloat) throws -> NSColor {
      try #require(image.colorAt(x: Int(x * 2), y: image.pixelsHigh / 2)?.usingColorSpace(.sRGB))
    }
    // Equal loads retain a visible intensity cue even without a group boundary.
    let efficiency = try pixel(1)
    let performance = try pixel(15)
    #expect(efficiency.alphaComponent > 0.45 && efficiency.alphaComponent < 0.7)
    #expect(performance.alphaComponent > 0.95)
    for color in [efficiency, performance] {
      let channels = [color.redComponent, color.greenComponent, color.blueComponent]
      #expect(channels.max()! - channels.min()! < 0.02)
    }
    // Ordinary gaps are 1pt; the E/P boundary is 3pt (2pt extra).
    #expect(try pixel(2).alphaComponent == 0)
    for x: CGFloat in [11, 12, 13] { #expect(try pixel(x).alphaComponent == 0) }
    #expect(try pixel(14).alphaComponent > 0.95)

    reading.coreKinds = Array(repeating: .performance, count: 8)
    view.readouts = [reading]
    #expect(view.preferredWidth == 24)
    #expect(try bitmap(view).colorAt(x: 2, y: 24)?.alphaComponent == 1)
    reading.coreKinds = Array(repeating: .efficiency, count: 8)
    view.readouts = [reading]
    #expect(try bitmap(view).colorAt(x: 2, y: 24)?.alphaComponent ?? 1 < 0.7)

    // Ignore mismatched topology; never invent E/P grouping from a partial list.
    reading.coreKinds = [.efficiency]
    view.readouts = [reading]
    #expect(view.preferredWidth == 24)
    reading.cores = Array(repeating: 100, count: 33)
    reading.coreKinds = Array(repeating: .efficiency, count: 32) + [.performance]
    view.readouts = [reading]
    #expect(view.preferredWidth == 96)  // The 33rd core cannot add a hidden group gap.
    reading.coreKinds[31] = .performance
    view.readouts = [reading]
    #expect(view.preferredWidth == 98)
  }
}

@Test @MainActor func pieAndRingGaugesRenderProportionalPercentageAtAFixedWidth() throws {
  func gauge(_ style: MenuBarStyle, progress: Double?) -> MenuBarReadout {
    .init(
      label: style == .ring ? "MEM" : "SSD",
      value: progress.map { String(format: "%.0f%%", $0) } ?? "—",
      secondary: nil, style: style, progress: progress)
  }
  func alpha(_ image: NSBitmapImageRep, x: CGFloat, y: CGFloat) throws -> CGFloat {
    let color = try #require(
      image.colorAt(x: Int(x), y: Int(y))?.usingColorSpace(.deviceRGB))
    return color.alphaComponent
  }
  // The dash glyph is smaller than the gauge, so inspect a small box around the middle.
  func peakAlpha(_ image: NSBitmapImageRep) throws -> CGFloat {
    var peak: CGFloat = 0
    for y in 16...32 {
      for x in 10...28 {
        peak = max(peak, try alpha(image, x: CGFloat(x), y: CGFloat(y)))
      }
    }
    return peak
  }
  // Opaque wedge/arc ink plus the dimmed 20% track, never a fabricated level.
  func solidPixels(_ image: NSBitmapImageRep) throws -> Int {
    var count = 0
    for y in 0..<image.pixelsHigh {
      for x in 0..<image.pixelsWide where try alpha(image, x: CGFloat(x), y: CGFloat(y)) > 0.6 {
        count += 1
      }
    }
    return count
  }
  let view = MenuBarReadoutView()
  view.appearance = NSAppearance(named: .aqua)
  // One 16 pt gauge column at every size, appearance, reading and missing state.
  for style in [MenuBarStyle.pie, .ring] {
    for size in MenuBarSize.allCases {
      for appearance in [NSAppearance.Name.aqua, .darkAqua] {
        view.appearance = NSAppearance(named: appearance)
        var widths: [CGFloat] = []
        for progress: Double? in [nil, 0, 1, 25, 50, 100] {
          var reading = gauge(style, progress: progress)
          reading.appearance.size = size
          view.readouts = [reading]
          widths.append(view.preferredWidth)
        }
        #expect(Set(widths) == [19])
      }
    }
  }
  view.appearance = NSAppearance(named: .aqua)
  view.readouts = [gauge(.pie, progress: 50)]
  view.frame = .init(x: 0, y: 0, width: 19, height: 24)
  let centre = (x: 19.0, y: 24.0)  // The 2x bitmap's middle pixel of the 19×24 item.
  let right = (x: 32.0, y: 24.0)
  let left = (x: 6.0, y: 24.0)

  // Pie: the wedge starts at the centre, so the right half of a 50% reading is filled.
  let pieHalf = try bitmap(view)
  #expect(try alpha(pieHalf, x: centre.x, y: centre.y) > 0.8)
  #expect(try alpha(pieHalf, x: right.x, y: right.y) > 0.8)
  #expect(try alpha(pieHalf, x: left.x, y: left.y) < 0.3)
  view.readouts = [gauge(.pie, progress: 0)]
  let pieEmpty = try bitmap(view)
  let pieEmptyPNG = try png(view)
  #expect(try alpha(pieEmpty, x: centre.x, y: centre.y) < 0.3)
  #expect(try alpha(pieEmpty, x: centre.x, y: centre.y) > 0.1)
  view.readouts = [gauge(.pie, progress: 100)]
  let pieFullPNG = try png(view)

  // Ring: a stroked arc on a track, so the middle of a full ring stays hollow.
  view.readouts = [gauge(.ring, progress: 100)]
  let ringFull = try bitmap(view)
  let ringFullPNG = try png(view)
  #expect(try alpha(ringFull, x: centre.x, y: centre.y) < 0.05)
  #expect(try alpha(ringFull, x: right.x, y: right.y) > 0.8)
  view.readouts = [gauge(.ring, progress: 0)]
  let ringEmpty = try bitmap(view)
  let ringEmptyPNG = try png(view)
  #expect(try alpha(ringEmpty, x: right.x, y: right.y) > 0.1)
  #expect(try alpha(ringEmpty, x: right.x, y: right.y) < 0.3)
  #expect(try alpha(ringEmpty, x: centre.x, y: centre.y) < 0.05)
  view.readouts = [gauge(.pie, progress: 50)]
  #expect(try solidPixels(bitmap(view)) > 0)

  // Filled ink grows with the percentage and stays proportional for both gauges.
  for style in [MenuBarStyle.pie, .ring] {
    var counts: [Int] = []
    for progress in [0.0, 25, 50, 100] {
      view.readouts = [gauge(style, progress: progress)]
      counts.append(try solidPixels(bitmap(view)))
    }
    #expect(counts[0] == 0)
    #expect(counts[1] > 0 && counts[1] < counts[2] && counts[2] < counts[3])
    #expect(Double(counts[1]) / Double(counts[3]) > 0.15)
    #expect(Double(counts[1]) / Double(counts[3]) < 0.4)
    #expect(Double(counts[2]) / Double(counts[3]) > 0.35)
    #expect(Double(counts[2]) / Double(counts[3]) < 0.65)
    // A missing reading prints the shared dash over the empty track, never a fabricated level.
    view.readouts = [gauge(style, progress: nil)]
    let missing = try bitmap(view)
    #expect(try peakAlpha(missing) > 0.4)
    let missingPNG = try png(view)
    view.readouts = [gauge(style, progress: 0)]
    #expect(try peakAlpha(bitmap(view)) < 0.3)
    let empty = style == .pie ? pieEmptyPNG : ringEmptyPNG
    #expect(missingPNG != empty)
  }
  // The two gauges stay visually distinct: a filled wedge never looks like a hollow ring.
  #expect(pieFullPNG != ringFullPNG)

  // A restored gauge keeps its fixed 19 pt column beside the existing styles, so the shared
  // One/Separate item bounds and click segments never move between readings.
  let text = MenuBarReadout(label: "MEM", value: "61%", secondary: nil, style: .stacked)
  view.readouts = [text]
  let textWidth = view.preferredWidth
  view.readouts = [text, gauge(.pie, progress: 61), gauge(.ring, progress: 61)]
  #expect(view.preferredWidth == textWidth + 2 * 19 + 2)
  #expect(view.segments.map(\.frame.minX) == [0, textWidth + 1, textWidth + 21])
  view.frame = .init(x: 0, y: 0, width: view.preferredWidth, height: 24)
  #expect(!(try png(view)).isEmpty)
  view.readouts = [text, gauge(.pie, progress: nil), gauge(.ring, progress: nil)]
  #expect(view.preferredWidth == textWidth + 2 * 19 + 2)
}

@Test @MainActor func batteryIconDoesNotConfuseAHeldACBatteryWithAbsentReadings() throws {
  for presets in [false, true] {
    var settings = Settings()
    settings.styles["battery"] = .battery
    settings.batteryMenu.format = .time
    settings.batteryMenu.customizeStates = presets
    settings.batteryMenu.externalPower = .init(format: .time, style: .battery)
    var snapshot = Snapshot()
    snapshot.batteries = [
      .init(
        name: "Held charge", percent: 80, charging: false, externalPower: true,
        minutesRemaining: nil, cycles: nil, health: nil, watts: 0, fullyCharged: false)
    ]
    let present = MenuBarReadout.make(
      module: .battery, snapshot: snapshot, settings: settings, history: [])
    snapshot.batteries = []
    let absent = MenuBarReadout.make(
      module: .battery, snapshot: snapshot, settings: settings, history: [])
    #expect(present.value == "AC" && absent.value == "AC")
    #expect(present.progress == 80 && absent.progress == nil)
    #expect(!present.batteryAbsent && absent.batteryAbsent)
    let view = MenuBarReadoutView()
    view.appearance = NSAppearance(named: .aqua)
    view.readouts = [present]
    view.frame = .init(x: 0, y: 0, width: view.preferredWidth, height: 24)
    let batteryImage = try png(view)
    view.readouts = [absent]
    #expect(try png(view) != batteryImage)
  }
}

@Test @MainActor func batteryIconCaptionPrintsInsideTheIconAtFixedWidth() throws {
  var settings = Settings()
  settings.styles["battery"] = .battery
  var snapshot = Snapshot()
  snapshot.batteries = [
    .init(
      name: "Fixture", percent: 72, charging: false, externalPower: false,
      minutesRemaining: 195, cycles: nil, health: nil, watts: -8.4, fullyCharged: nil)
  ]
  let readout = MenuBarReadout.make(
    module: .battery, snapshot: snapshot, settings: settings, history: [])
  #expect(readout.batteryIconCaption == "72")
  let view = MenuBarReadoutView()
  view.appearance = NSAppearance(named: .aqua)
  view.readouts = [readout]
  // Printing inside the icon keeps the exact plain-icon widths, with or without the badge.
  #expect(view.preferredWidth == 27)
  view.frame = .init(x: 0, y: 0, width: view.preferredWidth, height: 24)
  let captioned = try bitmap(view)
  var plain = readout
  plain.style = .batteryPlain
  view.readouts = [plain]
  #expect(view.preferredWidth == 27 && plain.batteryIconCaption == nil)
  let uncaptioned = try bitmap(view)
  // Caption and watermark change the body's interior.
  #expect(
    try #require(captioned.representation(using: .png, properties: [:]))
      != #require(uncaptioned.representation(using: .png, properties: [:])))
  // Inner body band, 2x pixels: x 3..22pt, rows 9..24pt cover y-up or y-down rasters alike.
  func pixels(inside rep: NSBitmapImageRep, where pass: (NSColor) throws -> Bool) throws -> Int {
    var count = 0
    for y in (2 * 9)..<(2 * 24) {
      for x in (2 * 3)..<(2 * 22) {
        if try pass(#require(rep.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB))) { count += 1 }
      }
    }
    return count
  }
  // The level fill dims to a watermark: mid-alpha interior pixels appear only when captioned.
  func watermarkPixels(_ rep: NSBitmapImageRep) throws -> Int {
    try pixels(inside: rep) { $0.alphaComponent > 0.12 && $0.alphaComponent < 0.45 }
  }
  #expect(try watermarkPixels(captioned) > 120)
  #expect(try watermarkPixels(uncaptioned) < 20)
  // A full level still prints three digits and the plain style still prints none.
  snapshot.batteries[0].percent = 100
  let full = MenuBarReadout.make(
    module: .battery, snapshot: snapshot, settings: settings, history: [])
  #expect(full.batteryIconCaption == "100")
  var fullPlain = full
  fullPlain.style = .batteryPlain
  #expect(fullPlain.batteryIconCaption == nil)
  // Digits print inside the frame: at a 5% sliver the fill leaves the centre nearly empty,
  // so near-black high-alpha ink there is the printed digit. Aqua-bar text is achromatic.
  func digitInk(_ rep: NSBitmapImageRep) throws -> Int {
    try pixels(inside: rep) { color in
      let channels = [color.redComponent, color.greenComponent, color.blueComponent]
      return color.alphaComponent > 0.8 && channels.max()! - channels.min()! < 0.02
        && channels.max()! < 0.5
    }
  }
  snapshot.batteries = [
    .init(
      name: "Fixture", percent: 5, charging: false, externalPower: false,
      minutesRemaining: 195, cycles: nil, health: nil, watts: -8.4, fullyCharged: nil)
  ]
  let sliver = MenuBarReadout.make(
    module: .battery, snapshot: snapshot, settings: settings, history: [])
  #expect(sliver.batteryIconCaption == "5")
  view.readouts = [sliver]
  let sliverCaptioned = try bitmap(view)
  var sliverPlain = sliver
  sliverPlain.style = .batteryPlain
  view.readouts = [sliverPlain]
  #expect(try digitInk(sliverCaptioned) - digitInk(bitmap(view)) > 10)
  // The charging badge widens by the same 12pt with the caption on.
  var charging = readout
  charging.charging = true
  view.readouts = [charging]
  #expect(view.preferredWidth == 39)
  snapshot.batteries = []
  let absent = MenuBarReadout.make(
    module: .battery, snapshot: snapshot, settings: settings, history: [])
  view.readouts = [absent]
  #expect(view.preferredWidth == 27 && absent.batteryIconCaption == nil)
}

@Test @MainActor func menuBarTextContrastsWithHostAppearance() throws {
  for name in [NSAppearance.Name.aqua, .darkAqua] {
    for style in [MenuBarStyle.text, .value, .label, .stacked] {
      let view = MenuBarReadoutView()
      view.appearance = NSAppearance(named: name)
      view.readouts = [Module.cpu, .gpu, .memory, .network, .weather].map { module in
        var reading = MenuBarReadout.make(
          module: module, snapshot: Snapshot(), settings: Settings(), history: [])
        reading.style = style
        return reading
      }
      view.frame = .init(x: 0, y: 0, width: view.preferredWidth, height: 24)
      let rep = try bitmap(view)
      var visible = 0
      var foreground = 0
      for y in 0..<rep.pixelsHigh {
        for x in 0..<rep.pixelsWide {
          let color = try #require(rep.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB))
          if color.alphaComponent > 0.2 {
            visible += 1
            let minimum = min(color.redComponent, color.greenComponent, color.blueComponent)
            let maximum = max(color.redComponent, color.greenComponent, color.blueComponent)
            #expect(maximum - minimum < 0.02)
            if name == .darkAqua ? minimum > 0.97 : maximum < 0.5 { foreground += 1 }
          }
        }
      }
      #expect(visible > 30 && foreground > 30)
    }
  }
}

@Test @MainActor func compactMenuBarPaddingPreservesGraphAndCombinedBounds() throws {
  let view = MenuBarReadoutView()
  view.appearance = NSAppearance(named: .darkAqua)
  var cpu = fixture(.historyValue)
  cpu.module = .cpu
  view.readouts = [cpu]
  #expect(view.preferredWidth == 78)
  let single = view.preferredWidth
  view.readouts = [cpu, cpu, cpu]
  #expect(view.preferredWidth == 3 * single + 2)
  view.frame = .init(x: 0, y: 0, width: view.preferredWidth, height: 24)
  let rep = try bitmap(view)
  var white = 0
  for y in 0..<rep.pixelsHigh {
    for x in 0..<rep.pixelsWide {
      let color = try #require(rep.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB))
      if color.alphaComponent > 0.9 {
        let channels = [color.redComponent, color.greenComponent, color.blueComponent]
        #expect(channels.max()! - channels.min()! < 0.02)
        if min(color.redComponent, color.greenComponent, color.blueComponent) > 0.97 { white += 1 }
      }
    }
  }
  #expect(white > 40)
}

@Test @MainActor func networkDirectionMarkersStayAtLeadingEdgeForShortAndLongRates() throws {
  for style in [MenuBarStyle.stacked, .value, .text, .historyValue] {
    for size in MenuBarSize.allCases {
      var item = MenuBarReadout(
        label: "NET", value: "↑ —", secondary: "↓ —", style: style)
      item.appearance.size = size
      item.isNetwork = true
      let view = MenuBarReadoutView()
      view.appearance = NSAppearance(named: .darkAqua)
      var expectedWidth: CGFloat?
      for rates in [("↑ —", "↓ —"), ("↑ 1 B/s", "↓ 9 KB/s"), ("↑ >999 EB/s", "↓ 999 MB/s")] {
        item.value = rates.0
        item.secondary = rates.1
        view.readouts = [item]
        let width = view.preferredWidth
        #expect(expectedWidth == nil || expectedWidth == width)
        expectedWidth = width
        view.frame = .init(x: 0, y: 0, width: width, height: 24)
        let rep = try bitmap(view)
        let font = NSFont.monospacedDigitSystemFont(
          ofSize: size == .compact ? 10 : size == .standard ? 10.5 : 11, weight: .regular)
        let prefix =
          style == .text
          ? ceil(
            ("NET " as NSString).size(withAttributes: [
              .font: NSFont.monospacedDigitSystemFont(ofSize: size.pointSize, weight: .regular)
            ]).width) : 0
        let start = Int((1 + prefix + (style == .historyValue ? 49 : 0)) * 2)
        var visible = 0
        for y in 0..<rep.pixelsHigh {
          for x
            in start..<min(
              start + Int(ceil(("↑" as NSString).size(withAttributes: [.font: font]).width * 2)),
              rep.pixelsWide)
          {
            let pixel = try #require(rep.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB))
            if pixel.alphaComponent > 0.8 && pixel.redComponent > 0.9 { visible += 1 }
          }
        }
        #expect(visible > 4)
      }
    }
  }
}

@MainActor private final class MenuBarLegibilityGallery: NSView {
  override var isFlipped: Bool { true }
  override func draw(_ rect: NSRect) {
    let backgrounds = [
      NSColor(calibratedRed: 0.35, green: 0.45, blue: 0.58, alpha: 1),
      NSColor(calibratedWhite: 0.13, alpha: 1),
      NSColor(calibratedRed: 0.49, green: 0.42, blue: 0.24, alpha: 1),
      NSColor(calibratedWhite: 0.94, alpha: 1),
    ]
    for (i, color) in backgrounds.enumerated() {
      color.setFill()
      NSRect(x: CGFloat(i) * 340, y: 0, width: 340, height: bounds.height).fill()
    }
  }
}

/// Synthetic production-renderer sample, not a native status-bar screenshot.
@Test @MainActor func menuBarLegibilityGallery() throws {
  guard let path = ProcessInfo.processInfo.environment["TINYSTATS_LEGIBILITY_GALLERY"] else {
    return
  }
  let gallery = MenuBarLegibilityGallery(frame: .init(x: 0, y: 0, width: 1360, height: 160))
  for column in 0..<4 {
    func readout(_ module: Module, _ label: String, _ value: String, _ style: MenuBarStyle)
      -> MenuBarReadout
    {
      var result = fixture(style)
      result.module = module
      result.label = label
      result.value = value
      if value.hasSuffix("%"), let progress = Double(value.dropLast()) {
        result.progress = progress
        result.values = [0, 20, 35, nil, 75, 55, progress]
      }
      result.coreKinds = [
        .efficiency, .efficiency, .performance, .performance, .performance, .performance,
        .performance, .performance,
      ]
      return result
    }
    var net = readout(.network, "NET", "↑ 1.3 MB/s", .stacked)
    net.secondary = "↓ 114 KB/s"
    net.isNetwork = true
    var clock = readout(.clock, "MON", "11:42", .stacked)
    clock.secondary = "11:42"
    clock.clock = .init(
      first: .init([.calendar(26), .text(" MON")]),
      second: .init([.dial(try #require(ClockDialReading(hour: 11, minute: 42))), .text(" 11:42")]))
    let rows: [[MenuBarReadout]] = [
      [
        readout(.cpu, "CPU", "17%", .stacked), readout(.memory, "MEM", "74%", .stacked), net,
        readout(.weather, "Set location", "—", .stacked),
      ],
      [
        readout(.cpu, "CPU", "17%", .cores), readout(.memory, "MEM", "74%", .historyValue),
        readout(.disks, "SSD", "91%", .text), net,
      ],
      [
        readout(.cpu, "CPU", "17%", .historyValue), readout(.gpu, "GPU", "47%", .stacked),
        readout(.memory, "MEM", "74%", .text), net,
      ],
      [
        readout(.cpu, "CPU", "17%", .cores), readout(.battery, "BAT", "52%", .battery),
        clock, readout(.weather, "Cloudy", "24°", .stacked),
      ],
    ]
    for (index, row) in rows.enumerated() {
      let view = MenuBarReadoutView()
      view.appearance = NSAppearance(named: column == 3 ? .aqua : .darkAqua)
      view.readouts = row
      view.frame = .init(
        x: CGFloat(column) * 340 + 12, y: CGFloat(8 + index * 38), width: ceil(view.preferredWidth),
        height: 24)
      gallery.addSubview(view)
    }
  }
  let output = URL(fileURLWithPath: path)
  try png(gallery).write(to: output)
  // A full-size column prevents image viewers from downscaling the tiny clock/label graphics.
  gallery.setFrameSize(.init(width: 340, height: 160))
  try png(gallery).write(to: output.deletingPathExtension().appendingPathExtension("detail.png"))
}

@Test @MainActor func calendarAndDialFollowHostAccentWithLabelColoredText() throws {
  let dial = try #require(ClockDialReading(hour: 11, minute: 42))
  for name in [NSAppearance.Name.aqua, .darkAqua] {
    for part: ClockMenuLine.Part in [.calendar(26), .dial(dial)] {
      var reading = MenuBarReadout(label: "Time", value: "", secondary: nil, style: .value)
      reading.module = .clock
      reading.clock = .init(first: .init([part]), second: nil)
      let view = MenuBarReadoutView()
      view.appearance = NSAppearance(named: name)
      view.readouts = [reading]
      view.frame = .init(x: 0, y: 0, width: view.preferredWidth, height: 24)
      let rep = try bitmap(view)
      let expected = try #require(
        MenuBarPalette.resolve(view.effectiveAppearance).graphic(.clock).usingColorSpace(.deviceRGB)
      )
      var accentPixels = 0
      for y in 0..<rep.pixelsHigh {
        for x in 0..<rep.pixelsWide {
          let color = try #require(rep.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB))
          if color.alphaComponent > 0.9,
            abs(color.redComponent - expected.redComponent) < 0.05,
            abs(color.greenComponent - expected.greenComponent) < 0.05,
            abs(color.blueComponent - expected.blueComponent) < 0.05
          {
            accentPixels += 1
          }
        }
      }
      #expect(accentPixels > 15)
    }
  }
}
