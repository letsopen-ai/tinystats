import AppKit
import Testing

@testable import TinyStats
@testable import TinyStatsCore

@MainActor private final class TextInkFixtureView: NSView {
  let text: String
  let font: NSFont
  let origin: NSPoint
  init(frame: NSRect, text: String, font: NSFont, origin: NSPoint) {
    self.text = text
    self.font = font
    self.origin = origin
    super.init(frame: frame)
  }
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
  override func draw(_ dirtyRect: NSRect) {
    (text as NSString).draw(
      at: origin, withAttributes: [.font: font, .foregroundColor: NSColor.black])
  }
}

@MainActor private func render(
  _ view: NSView, name: String, scale: CGFloat = 2, snapshot: Bool = true
) throws -> NSBitmapImageRep {
  _ = NSApplication.shared
  let rep = try #require(
    NSBitmapImageRep(
      bitmapDataPlanes: nil,
      pixelsWide: Int(ceil(view.bounds.width * scale)),
      pixelsHigh: Int(ceil(view.bounds.height * scale)),
      bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
      colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
  rep.size = view.bounds.size
  view.effectiveAppearance.performAsCurrentDrawingAppearance {
    view.cacheDisplay(in: view.bounds, to: rep)
  }
  if snapshot, let path = ProcessInfo.processInfo.environment["TINYSTATS_ROTATE_SNAPSHOT_DIR"] {
    let directory = URL(fileURLWithPath: path, isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    try #require(rep.representation(using: .png, properties: [:]))
      .write(to: directory.appendingPathComponent(name + ".png"))
  }
  return rep
}

private func png(_ rep: NSBitmapImageRep) throws -> Data {
  try #require(rep.representation(using: .png, properties: [:]))
}

private func saveSnapshot(_ image: CGImage, name: String) throws {
  guard let path = ProcessInfo.processInfo.environment["TINYSTATS_ROTATE_SNAPSHOT_DIR"] else {
    return
  }
  let directory = URL(fileURLWithPath: path, isDirectory: true)
  try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
  let rep = NSBitmapImageRep(cgImage: image)
  try #require(rep.representation(using: .png, properties: [:]))
    .write(to: directory.appendingPathComponent(name + ".png"))
}

private func inkPixels(_ rep: NSBitmapImageRep) -> Int {
  var count = 0
  for y in 0..<rep.pixelsHigh {
    for x in 0..<rep.pixelsWide where (rep.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.01 {
      count += 1
    }
  }
  return count
}

private func inkCount(
  _ rep: NSBitmapImageRep, in rect: NSRect, alphaThreshold: CGFloat = 0.02
) -> Int {
  guard rep.pixelsWide > 0, rep.pixelsHigh > 0, rep.size.width > 0, rep.size.height > 0 else {
    return 0
  }
  let sx = CGFloat(rep.pixelsWide) / rep.size.width
  let sy = CGFloat(rep.pixelsHigh) / rep.size.height
  let x0 = max(0, Int(floor(rect.minX * sx)))
  let x1 = min(rep.pixelsWide - 1, Int(ceil(rect.maxX * sx)) - 1)
  guard x0 <= x1 else { return 0 }
  var count = 0
  for row in 0..<rep.pixelsHigh {
    let y = (CGFloat(rep.pixelsHigh - 1 - row) + 0.5) / sy
    guard y >= rect.minY && y <= rect.maxY else { continue }
    for x in x0...x1 where (rep.colorAt(x: x, y: row)?.alphaComponent ?? 0) > alphaThreshold {
      count += 1
    }
  }
  return count
}

private func maxAlpha(_ rep: NSBitmapImageRep, in rect: NSRect) -> CGFloat {
  guard rep.pixelsWide > 0, rep.pixelsHigh > 0, rep.size.width > 0, rep.size.height > 0 else {
    return 0
  }
  let sx = CGFloat(rep.pixelsWide) / rep.size.width
  let sy = CGFloat(rep.pixelsHigh) / rep.size.height
  let x0 = max(0, Int(floor(rect.minX * sx)))
  let x1 = min(rep.pixelsWide - 1, Int(ceil(rect.maxX * sx)) - 1)
  guard x0 <= x1 else { return 0 }
  var alpha: CGFloat = 0
  for row in 0..<rep.pixelsHigh {
    let y = (CGFloat(rep.pixelsHigh - 1 - row) + 0.5) / sy
    guard y >= rect.minY && y <= rect.maxY else { continue }
    for x in x0...x1 {
      alpha = max(alpha, rep.colorAt(x: x, y: row)?.alphaComponent ?? 0)
    }
  }
  return alpha
}

private func inkBounds(
  _ rep: NSBitmapImageRep, in rect: NSRect, alphaThreshold: CGFloat = 0.02
) -> NSRect? {
  guard rep.pixelsWide > 0, rep.pixelsHigh > 0, rep.size.width > 0, rep.size.height > 0 else {
    return nil
  }
  let sx = CGFloat(rep.pixelsWide) / rep.size.width
  let sy = CGFloat(rep.pixelsHigh) / rep.size.height
  var minX = CGFloat.infinity
  var maxX = -CGFloat.infinity
  var minY = CGFloat.infinity
  var maxY = -CGFloat.infinity
  for row in 0..<rep.pixelsHigh {
    let y = (CGFloat(rep.pixelsHigh - 1 - row) + 0.5) / sy
    guard y >= rect.minY && y <= rect.maxY else { continue }
    for x in 0..<rep.pixelsWide {
      let pointX = (CGFloat(x) + 0.5) / sx
      guard pointX >= rect.minX && pointX <= rect.maxX else { continue }
      guard (rep.colorAt(x: x, y: row)?.alphaComponent ?? 0) > alphaThreshold else { continue }
      minX = min(minX, pointX)
      maxX = max(maxX, pointX)
      minY = min(minY, y)
      maxY = max(maxY, y)
    }
  }
  guard maxX >= minX, maxY >= minY else { return nil }
  return NSRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
}

@MainActor private func textInkBounds(
  _ text: String, font: NSFont, origin: NSPoint, canvas: NSRect, scale: CGFloat = 4
) throws -> NSRect {
  let fixture = TextInkFixtureView(frame: canvas, text: text, font: font, origin: origin)
  fixture.appearance = NSAppearance(named: .aqua)
  let rep = try render(fixture, name: "text-ink-fixture", scale: scale, snapshot: false)
  return try #require(inkBounds(rep, in: canvas))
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

@MainActor private func faceView(
  _ module: Module, appearance: NSAppearance.Name = .aqua,
  mutate: (inout MenuBarReadout) -> Void = { _ in }
) -> RotateSlotView {
  var item = rotateReadouts().first { $0.module == module }!
  mutate(&item)
  let view = RotateSlotView()
  view.appearance = NSAppearance(named: appearance)
  view.readouts = [item]
  view.bands = [:]
  view.tick(now: 0, clockOnly: false)
  view.frame = .init(x: 0, y: 0, width: view.preferredWidth, height: 24)
  return view
}

// MARK: - Face coverage

@Test @MainActor func intelligentSlotRendersEveryFaceInLightAndDarkAt1x2x3x() throws {
  let readouts = rotateReadouts()
  for (index, module) in readouts.compactMap(\.module).enumerated() {
    for appearance in [NSAppearance.Name.aqua, .darkAqua] {
      let view = slotView(appearance: appearance, cuts: index)
      #expect(view.bounds.width > 40)
      let label = appearance == .aqua ? "light" : "dark"
      let rep = try render(view, name: "intelligent-\(module.rawValue)-\(label)-2x")
      #expect(rep.pixelsWide == Int(ceil(view.bounds.width * 2)))
      #expect(rep.pixelsHigh == 48)
      #expect(inkPixels(rep) > 30, "\(module.title) \(label)")
    }
  }
  // 1× and 3× pixel sizes and ink for every face in both appearances.
  for module in rotateReadouts().compactMap(\.module) {
    for appearance in [NSAppearance.Name.aqua, .darkAqua] {
      let view = faceView(module, appearance: appearance)
      let label = appearance == .aqua ? "light" : "dark"
      for scale in [1, 3] as [CGFloat] {
        let scaled = try render(
          view, name: "intelligent-\(module.rawValue)-\(label)-\(Int(scale))x", scale: scale)
        #expect(scaled.pixelsWide == Int(ceil(view.bounds.width * scale)))
        #expect(scaled.pixelsHigh == Int(24 * scale))
        #expect(inkPixels(scaled) > 10)
      }
    }
  }
}

@Test @MainActor func intelligentSlotRendersEveryFaceWithMissingData() throws {
  for module in rotateReadouts().compactMap(\.module) {
    let view = faceView(module) { item in
      item.value = module == .network ? "↑ —" : "—"
      item.secondary = module == .network ? "↓ —" : nil
      item.progress = nil
      item.values = []
      item.secondValues = []
      item.isTemperatureSensor = module == .sensors ? true : item.isTemperatureSensor
      if module == .clock { item.clockDial = nil }
    }
    // Unavailable current module is still drawn with a dash while skipped by rotation.
    view.frame = .init(x: 0, y: 0, width: view.preferredWidth, height: 24)
    let rep = try render(view, name: "intelligent-missing-\(module.rawValue)")
    #expect(inkPixels(rep) > 10, "\(module.title) missing")
    #expect(view.spokenSummary().contains("—") || module == .clock)
  }
}

@Test @MainActor func intelligentComputeFacesRenderProgressHistoryGapsAndZeros() throws {
  for module in [Module.cpu, .gpu] {
    let view = faceView(module) { item in
      item.value = "0%"
      item.progress = 0
      item.values = [nil, 0, 25, nil, 0]
    }
    let zero = try render(view, name: "intelligent-\(module.rawValue)-zero")
    #expect(inkPixels(zero) > 20)
    let full = faceView(module) { item in
      item.value = "100%"
      item.progress = 100
      item.values = [10, 40, 80, 100]
    }
    let fullRep = try render(full, name: "intelligent-\(module.rawValue)-full")
    #expect(inkPixels(fullRep) > 20)
    #expect(try png(fullRep) != png(zero))
  }
}

@Test @MainActor func intelligentBatteryFaceCoversChargingLowAbsentAndUnavailable() throws {
  let plain = faceView(.battery)
  let plainRep = try render(plain, name: "intelligent-battery-18")
  #expect(inkPixels(plainRep) > 20)
  let charging = faceView(.battery) { item in
    item.charging = true
    item.value = "48%"
    item.progress = 48
  }
  let chargingRep = try render(charging, name: "intelligent-battery-charging")
  #expect(try png(chargingRep) != png(plainRep))
  let low = faceView(.battery) { item in
    item.value = "8%"
    item.progress = 8
  }
  let lowRep = try render(low, name: "intelligent-battery-low")
  #expect(try png(lowRep) != png(plainRep))
  let absent = faceView(.battery) { item in
    item.batteryAbsent = true
    item.value = "AC"
    item.progress = nil
  }
  let absentRep = try render(absent, name: "intelligent-battery-absent")
  #expect(inkPixels(absentRep) > 10)
  #expect(absent.spokenSummary().contains("AC"))
  #expect(!absent.spokenSummary().contains("percent"))
  let unavailable = faceView(.battery) { item in
    item.value = "—"
    item.progress = nil
  }
  let unavailableRep = try render(unavailable, name: "intelligent-battery-unavailable")
  #expect(inkPixels(unavailableRep) > 10)
  #expect(unavailable.spokenSummary().contains("—"))
  // Intelligent ignores the saved battery time/status format when drawing the face.
  let timeFormat = faceView(.battery) { item in
    item.style = .text
    item.value = "1:45"
    item.secondary = "down"
    item.progress = 72
  }
  #expect(timeFormat.spokenSummary().contains("72 percent"))
  _ = try render(timeFormat, name: "intelligent-battery-ignores-format")
}

@Test @MainActor func intelligentNetworkFaceHandlesZerosMissingAndPairedSparkline() throws {
  let view = faceView(.network) { item in
    item.value = "↑ 0 B/s"
    item.secondary = "↓ 0 B/s"
    item.values = [0, 0, nil, 0]
    item.secondValues = [nil, 0, 0, 0]
  }
  let zeros = try render(view, name: "intelligent-network-zeros")
  #expect(inkPixels(zeros) > 20)
  let missing = faceView(.network) { item in
    item.value = "↑ —"
    item.secondary = "↓ —"
    item.values = [nil, nil]
    item.secondValues = []
  }
  let missingRep = try render(missing, name: "intelligent-network-missing")
  #expect(inkPixels(missingRep) > 10)
  #expect(missing.spokenSummary().contains("—"))
  let oneWay = faceView(.network) { item in
    item.value = "↑ 1.0 KB/s"
    item.secondary = "↓ —"
  }
  #expect(inkPixels(try render(oneWay, name: "intelligent-network-one-way")) > 10)
}

@Test @MainActor func intelligentNetworkRatePartsAndFixedColumnsPreserveEveryFormattedRate()
  throws
{
  var rates = ["B/s", "KB/s", "MB/s", "GB/s", "TB/s", "PB/s", "EB/s"].flatMap {
    ["↑ 999 \($0)", "↓ 10.0 \($0)"]
  }
  rates += ["↑ >999 EB/s", "↓ >999 EB/s", "↑ 512 B/s", "↓ 2.0 KB/s", "↑ 0 B/s", "↓ —"]
  for raw in rates {
    let parts = RotateSlotView.splitNetworkRate(raw)
    let rebuilt = [parts.arrow, parts.number, parts.unit].compactMap { $0 }
    #expect(rebuilt.joined(separator: " ") == raw, "\(raw) -> \(parts)")
    #expect(parts.arrow == "↑" || parts.arrow == "↓")
  }
  let missing = RotateSlotView.splitNetworkRate("↑ —")
  #expect(missing.arrow == "↑" && missing.number == "—" && missing.unit == nil)
  #expect(RotateSlotView.splitNetworkRate("↑ >999 EB/s").number == ">999")
  #expect(RotateSlotView.splitNetworkRate("↓ 2.0 KB/s").unit == "KB/s")

  let view = faceView(.network) { item in
    item.value = "↑ >999 EB/s"
    item.secondary = "↓ 10.0 MB/s"
    item.values = [0, 40, 80]
    item.secondValues = [0, 20]
  }
  let geometry = try #require(view.currentFaceGeometry)
  let columns = view.networkColumns(in: geometry)
  let numberStart =
    columns.arrowX + view.typography.rotateNetworkArrowWidth + RotateSlotView.networkArrowGap
  let topNumberRegion = NSRect(
    x: numberStart, y: 12, width: columns.numberRightEdge - numberStart, height: 12)
  let bottomNumberRegion = NSRect(
    x: numberStart, y: 0, width: columns.numberRightEdge - numberStart, height: 12)
  let topUnitRegion = NSRect(
    x: columns.unitStartX, y: 12, width: geometry.contentMaxX - columns.unitStartX, height: 12)
  let bottomUnitRegion = NSRect(
    x: columns.unitStartX, y: 0, width: geometry.contentMaxX - columns.unitStartX, height: 12)
  let rep = try render(view, name: "intelligent-network-columns", scale: 4)
  let topNumber = try #require(inkBounds(rep, in: topNumberRegion))
  let bottomNumber = try #require(inkBounds(rep, in: bottomNumberRegion))
  // Both rows right-align their numbers on the same fixed edge even though `>999` and
  // `10.0` have different widths.
  #expect(abs(topNumber.maxX - columns.numberRightEdge) <= 1.5)
  #expect(abs(bottomNumber.maxX - columns.numberRightEdge) <= 1.5)
  #expect(abs(topNumber.maxX - bottomNumber.maxX) <= 0.75)
  let topUnit = try #require(inkBounds(rep, in: topUnitRegion))
  let bottomUnit = try #require(inkBounds(rep, in: bottomUnitRegion))
  #expect(abs(topUnit.minX - columns.unitStartX) <= 1.5)
  #expect(abs(bottomUnit.minX - columns.unitStartX) <= 1.5)
  #expect(abs(topUnit.minX - bottomUnit.minX) <= 0.75)
  // Arrows share the content origin on both rows.
  for row in [
    NSRect(x: columns.arrowX, y: 12, width: numberStart - columns.arrowX, height: 12),
    NSRect(x: columns.arrowX, y: 0, width: numberStart - columns.arrowX, height: 12),
  ] {
    let arrow = try #require(inkBounds(rep, in: row))
    #expect(arrow.minX >= columns.arrowX - 0.5)
    #expect(arrow.minX <= columns.arrowX + 1.5)
  }

  // Missing rates keep the dash in the fixed number field and hide the unit column.
  let missingView = faceView(.network) { item in
    item.value = "↑ —"
    item.secondary = "↓ —"
    item.values = []
    item.secondValues = []
  }
  let missingGeometry = try #require(missingView.currentFaceGeometry)
  let missingColumns = missingView.networkColumns(in: missingGeometry)
  let missingRep = try render(missingView, name: "intelligent-network-missing-columns", scale: 4)
  let missingUnitRegion = NSRect(
    x: missingColumns.unitStartX, y: 0,
    width: missingGeometry.contentMaxX - missingColumns.unitStartX, height: 24)
  #expect(inkCount(missingRep, in: missingUnitRegion) == 0, "missing units must stay hidden")
  let missingNumberRegion = NSRect(
    x: missingColumns.arrowX + missingView.typography.rotateNetworkArrowWidth
      + RotateSlotView.networkArrowGap,
    y: 0,
    width: missingColumns.numberRightEdge - missingColumns.arrowX
      - missingView.typography.rotateNetworkArrowWidth - RotateSlotView.networkArrowGap,
    height: 24)
  #expect(inkCount(missingRep, in: missingNumberRegion) > 0, "missing dashes stay in number field")
}

@Test @MainActor func intelligentSensorReservationsFollowSelectedKindAndStayFixed() throws {
  let valueFont = MenuBarTypography.forWeight(.regular).fonts[.standard]!
  let unitFont = MenuBarTypography.forWeight(.regular).rotateValueUnitFont
  func compactWidth(_ value: String) -> CGFloat {
    let parts = RotateSlotView.displayParts(value)
    var width = (parts.main as NSString).size(withAttributes: [.font: valueFont]).width
    if let unit = parts.unit, !unit.isEmpty {
      width +=
        RotateSlotView.valueUnitGap
        + (unit as NSString).size(withAttributes: [.font: unitFont]).width
    }
    return ceil(width)
  }
  let cases: [(SensorReading.Kind, String, [String], String)] = [
    (.temperature, "CPU", ["52°", "126°", "-12°", "257°", "—"], "257°"),
    (.fan, "FAN", ["1200 rpm", "9999 RPM", "19999 rpm", "—"], "19999 rpm"),
    (.power, "PWR", ["6.8W", "1000 W", "1499.9W", "—"], "1499.9 W"),
    (.voltage, "VOLT", ["1.2V", "59.9V", "100.0V", "—"], "100.0 V"),
    (.current, "AMP", ["2.4A", "100.0A", "-300.0A", "300.0A", "—"], "-300.0 A"),
  ]
  var reserves: [SensorReading.Kind: CGFloat] = [:]
  var widths: [SensorReading.Kind: CGFloat] = [:]
  for (kind, label, values, template) in cases {
    var expectedReserve: CGFloat?
    var expectedWidth: CGFloat?
    for value in values {
      var item = rotateReadouts().first { $0.module == .sensors }!
      item.label = label
      item.value = value
      item.sensorKind = kind
      item.isTemperatureSensor = kind == .temperature
      item.historyMaximum = kind == .temperature ? 100 : nil
      item.progress = kind == .temperature ? 52 : nil
      let view = RotateSlotView()
      view.appearance = NSAppearance(named: .aqua)
      view.readouts = [item]
      view.tick(now: 0, clockOnly: false)
      view.frame = .init(x: 0, y: 0, width: view.preferredWidth, height: 24)
      let reserve = view.contentReserveWidth(for: item)
      if let expectedReserve {
        #expect(reserve == expectedReserve, "\(kind) reserve changed for \(value)")
      } else {
        expectedReserve = reserve
        reserves[kind] = reserve
        #expect(reserve >= compactWidth(template), "\(kind) template \(template)")
      }
      let width = view.preferredWidth
      if let expectedWidth {
        #expect(width == expectedWidth, "\(kind) slot width changed for \(value)")
      } else {
        expectedWidth = width
        widths[kind] = width
      }
      let slug =
        value == "—"
        ? "missing"
        : value.replacingOccurrences(of: " ", with: "-")
          .replacingOccurrences(of: "°", with: "deg").lowercased()
      let rep = try render(view, name: "intelligent-sensor-kind-\(kind.rawValue)-\(slug)")
      let geometry = try #require(view.currentFaceGeometry)
      let box = try #require(geometry.trailingBox)
      #expect(inkCount(rep, in: box) > 0, "\(kind) \(value) chart")
      // The value/dash never spills past the reserved text block into the chart.
      let valueRect = NSRect(
        x: geometry.contentOriginX, y: 0,
        width: geometry.contentMaxX - geometry.contentOriginX, height: 24)
      let ink = try #require(inkBounds(rep, in: valueRect), "\(kind) \(value) value ink")
      #expect(ink.maxX <= geometry.contentMaxX + 0.5, "\(kind) \(value) overflow")
      if kind == .temperature, value != "—" {
        let bottom = NSRect(
          x: geometry.contentOriginX, y: 0,
          width: geometry.contentMaxX - geometry.contentOriginX, height: 12)
        let valueInk = try #require(inkBounds(rep, in: bottom), "\(value) compact ink")
        let gap = box.minX - valueInk.maxX
        #expect(gap >= 2 && gap <= 12, "temperature gap between value and chart: \(gap)")
      }
    }
  }
  let temperature = try #require(reserves[.temperature])
  let fan = try #require(reserves[.fan])
  #expect(temperature < fan, "temperature must not reserve the fan template")
  #expect(compactWidth("9999 RPM") > temperature)
  // Changing the selected kind may change a standalone Sensor slot; within one selection
  // it stays fixed across values (asserted above).
  #expect(widths[.temperature]! < widths[.fan]!)
  #expect(Set(widths.values).count > 1)
}

@Test @MainActor func intelligentSensorReadoutKeepsTheSelectedKindWhenReadingsAreMissing() throws {
  var snapshot = Snapshot()
  var settings = Settings()
  for (key, expectedKind, expectedLabel) in [
    ("cpu", SensorReading.Kind.temperature, "TEMP"), ("TC0P", .temperature, "TEMP"),
    ("F0Ac", .fan, "FAN"), ("PSTR", .power, "PWR"), ("VC0C", .voltage, "VOLT"),
    ("IC0C", .current, "AMP"),
  ] {
    settings.sensorKey = key
    let missing = MenuBarReadout.make(
      module: .sensors, snapshot: snapshot, settings: settings, history: [])
    #expect(missing.value == "—", "\(key) missing")
    #expect(missing.sensorKind == expectedKind, "\(key) kind")
    #expect(missing.label == expectedLabel, "\(key) short kind label")
    #expect(missing.label != "SENSOR")
    let view = RotateSlotView()
    view.appearance = NSAppearance(named: .aqua)
    view.readouts = [missing]
    view.tick(now: 0, clockOnly: false)
    view.frame = .init(x: 0, y: 0, width: view.preferredWidth, height: 24)
    let geometry = try #require(view.currentFaceGeometry)
    let labelWidth = ceil(view.size(expectedLabel, font: view.typography.small).width)
    #expect(view.contentReserveWidth(for: missing) >= labelWidth, "\(key) label reserve")
    let rep = try render(view, name: "intelligent-sensor-missing-\(key)")
    let labelRect = NSRect(
      x: geometry.contentOriginX, y: 12,
      width: geometry.contentMaxX - geometry.contentOriginX, height: 12)
    let labelInk = try #require(inkBounds(rep, in: labelRect), "\(key) label ink")
    #expect(labelInk.maxX <= geometry.contentMaxX + 0.5, "\(key) label overflow")
    #expect(inkCount(rep, in: try #require(geometry.trailingBox)) > 0, "\(key) missing chart")
  }
  snapshot.sensors = [
    SensorReading(key: "F0Ac", name: "Fan 1", kind: .fan, value: 1200)
  ]
  settings.sensorKey = "F0Ac"
  let present = MenuBarReadout.make(
    module: .sensors, snapshot: snapshot, settings: settings, history: [])
  #expect(present.sensorKind == .fan)
  #expect(present.label == "FAN")
  #expect(present.value == "1200 rpm")
}

@Test @MainActor func intelligentSensorMissingAndReturnNeverResizesTheSlot() throws {
  func snapshot(sensorPresent: Bool) -> Snapshot {
    var snapshot = Snapshot()
    snapshot.cpu = CPUReading(usage: 23, cores: [], load: [])
    if sensorPresent {
      snapshot.sensors = [
        SensorReading(key: "TC0P", name: "CPU proximity", kind: .temperature, value: 52)
      ]
    }
    return snapshot
  }
  let settings = Settings()
  #expect(settings.sensorKey == "cpu")
  for weight in MenuBarWeight.allCases {
    for includeCPU in [false, true] {
      var widths: [CGFloat] = []
      for present in [true, false, true] {
        let snap = snapshot(sensorPresent: present)
        let sensor = MenuBarReadout.make(
          module: .sensors, snapshot: snap, settings: settings, history: [])
        #expect(sensor.label != "SENSOR", "missing sensor uses a short kind label")
        if present {
          #expect(sensor.label == "CPU")
          #expect(sensor.value == "52°")
        } else {
          #expect(sensor.label == "TEMP")
          #expect(sensor.value == "—")
        }
        var readouts = [sensor]
        if includeCPU {
          readouts.insert(
            MenuBarReadout.make(module: .cpu, snapshot: snap, settings: settings, history: []),
            at: 0)
        }
        let view = RotateSlotView()
        view.weight = weight
        view.appearance = NSAppearance(named: .aqua)
        view.readouts = readouts
        view.tick(now: 0, clockOnly: false)
        view.frame = .init(x: 0, y: 0, width: view.preferredWidth, height: 24)
        let sensorLabel = ceil(view.size("SENSOR", font: view.typography.small).width)
        #expect(
          view.contentReserveWidth(for: sensor) < sensorLabel,
          "temperature reserve must not include generic SENSOR width")
        widths.append(view.preferredWidth)
      }
      #expect(widths.count == 3)
      #expect(
        Set(widths).count == 1,
        "weight \(weight) includeCPU \(includeCPU) width jumped: \(widths)")
    }
  }
  // Fan/power/voltage/current present → missing → present also keep one real width.
  let otherCases: [(String, SensorReading, String)] = [
    ("F0Ac", SensorReading(key: "F0Ac", name: "Fan 1", kind: .fan, value: 1200), "FAN"),
    (
      "PSTR",
      SensorReading(key: "PSTR", name: "System total power", kind: .power, value: 12.5),
      "PWR"
    ),
    ("VC0C", SensorReading(key: "VC0C", name: "CPU core", kind: .voltage, value: 1.2), "VOLT"),
    ("IC0C", SensorReading(key: "IC0C", name: "CPU current", kind: .current, value: 2.4), "AMP"),
  ]
  for (key, sensorReading, label) in otherCases {
    var caseSettings = Settings()
    caseSettings.sensorKey = key
    var widths: [CGFloat] = []
    for present in [true, false, true] {
      var snap = Snapshot()
      if present { snap.sensors = [sensorReading] }
      let item = MenuBarReadout.make(
        module: .sensors, snapshot: snap, settings: caseSettings, history: [])
      #expect(item.label == label, "\(key) label")
      let view = RotateSlotView()
      view.appearance = NSAppearance(named: .aqua)
      view.readouts = [item]
      view.tick(now: 0, clockOnly: false)
      view.frame = .init(x: 0, y: 0, width: view.preferredWidth, height: 24)
      widths.append(view.preferredWidth)
    }
    #expect(Set(widths).count == 1, "\(key) width jumped on missing/return: \(widths)")
  }
}

@Test @MainActor func intelligentSensorExtremesFitKindReservesWithoutCollision() throws {
  let valueFont = MenuBarTypography.forWeight(.regular).fonts[.standard]!
  let unitFont = MenuBarTypography.forWeight(.regular).rotateValueUnitFont
  func compactWidth(_ value: String) -> CGFloat {
    let parts = RotateSlotView.displayParts(value)
    var width = (parts.main as NSString).size(withAttributes: [.font: valueFont]).width
    if let unit = parts.unit, !unit.isEmpty {
      width +=
        RotateSlotView.valueUnitGap
        + (unit as NSString).size(withAttributes: [.font: unitFont]).width
    }
    return ceil(width)
  }
  let cases: [(SensorReading.Kind, String, String)] = [
    (.temperature, "CPU", "257°"), (.temperature, "CPU", "-12°"),
    (.fan, "FAN", "19999 rpm"), (.power, "PWR", "1499.9W"), (.voltage, "VOLT", "59.9V"),
    (.current, "AMP", "-300.0A"), (.current, "AMP", "300.0A"),
  ]
  for weight in MenuBarWeight.allCases {
    for height in [22.0, 24.0, 37.0] {
      let barHeight = CGFloat(height)
      for (kind, label, value) in cases {
        let view = faceView(.sensors) { item in
          item.label = label
          item.value = value
          item.sensorKind = kind
          item.isTemperatureSensor = kind == .temperature
          item.progress = kind == .temperature ? 52 : nil
          item.historyMaximum = kind == .temperature ? 100 : nil
          item.values = []
        }
        view.weight = weight
        view.frame = .init(x: 0, y: 0, width: view.preferredWidth, height: barHeight)
        let geometry = try #require(view.currentFaceGeometry)
        let box = try #require(geometry.trailingBox)
        #expect(
          geometry.contentWidth >= compactWidth(value) - 0.001,
          "\(kind) \(value) reserve too small at \(weight) h\(height)")
        let rep = try render(
          view,
          name:
            "intelligent-sensor-extreme-\(kind.rawValue)-\(value.replacingOccurrences(of: " ", with: "-").replacingOccurrences(of: "°", with: "deg").replacingOccurrences(of: "-", with: "minus"))-\(weight)-\(Int(height))",
          snapshot: weight == .regular && height == 24)
        let valueRect = NSRect(
          x: geometry.contentOriginX, y: 0, width: box.minX - geometry.contentOriginX - 0.5,
          height: barHeight / 2)
        let ink = try #require(inkBounds(rep, in: valueRect), "\(kind) \(value) ink")
        #expect(ink.maxX <= geometry.contentMaxX + 0.5, "\(kind) \(value) collides chart")
        let chart = try #require(inkBounds(rep, in: box), "\(kind) \(value) chart ink")
        #expect(chart.minX >= geometry.contentMaxX + RotateSlotView.trailingGap - 1.5)
      }
    }
  }
}

@Test @MainActor func intelligentDegreeValuesStayAttachedAndReserved() throws {
  let cases: [(Module, String, String)] = [
    (.sensors, "CPU", "52°"), (.sensors, "CPU", "126°"), (.sensors, "CPU", "-12°"),
    (.weather, "Sunny", "18°C"), (.weather, "Sunny", "18°F"),
  ]
  for appearance in [NSAppearance.Name.aqua, .darkAqua] {
    let appearanceName = appearance == .aqua ? "light" : "dark"
    for (module, label, value) in cases {
      let view = faceView(module, appearance: appearance) { item in
        item.label = label
        item.value = value
        if module == .sensors {
          item.sensorKind = .temperature
          item.isTemperatureSensor = true
          item.progress = 52
          item.historyMaximum = 100
        } else {
          item.symbol = "sun.max"
        }
      }
      view.frame = .init(x: 0, y: 0, width: view.preferredWidth, height: 24)
      let geometry = try #require(view.currentFaceGeometry)
      let slug = value.replacingOccurrences(of: "°", with: "deg").replacingOccurrences(
        of: "-", with: "minus")
      let rep = try render(
        view, name: "intelligent-degree-\(module.rawValue)-\(slug)-\(appearanceName)-8x",
        scale: 8)
      let valueRect = NSRect(
        x: geometry.contentOriginX, y: 0,
        width: geometry.contentMaxX - geometry.contentOriginX, height: 11)
      let valueInk = try #require(inkBounds(rep, in: valueRect), "\(value) ink")
      #expect(valueInk.maxX <= geometry.contentMaxX + 0.5, "\(value) overflows reserve")
      let display = RotateSlotView.displayParts(value)
      #expect(display.main.hasSuffix("°"))
      let valueFont = view.typography.fonts[.standard]!
      let number = String(display.main.dropLast())
      let numberWidth = view.size(number, font: valueFont).width
      let mainWidth = view.size(display.main, font: valueFont).width
      let digitRect = NSRect(
        x: geometry.contentOriginX, y: 0, width: numberWidth - 0.5, height: 11)
      let degreeRect = NSRect(
        x: geometry.contentOriginX + numberWidth, y: 0,
        width: max(1, mainWidth - numberWidth), height: 11)
      let digitInk = try #require(inkBounds(rep, in: digitRect), "\(value) digit ink")
      let degreeInk = try #require(inkBounds(rep, in: degreeRect), "\(value) degree ink")
      // The degree is drawn with the main value font at cap height, not dropped to an
      // 8 pt unit baseline below the digit tops.
      #expect(
        degreeInk.maxY >= digitInk.maxY - 1.5,
        "\(value) degree too low: \(degreeInk.maxY) vs digit \(digitInk.maxY)")
      if let unitText = display.unit {
        let unitX = geometry.contentOriginX + mainWidth + RotateSlotView.valueUnitGap
        let unitRect = NSRect(
          x: unitX - 0.5, y: 0, width: geometry.contentMaxX - unitX + 0.5, height: 11)
        let unitInk = try #require(inkBounds(rep, in: unitRect), "\(value) unit ink")
        #expect(
          unitInk.height < digitInk.height - 1.0,
          "\(value) trailing \(unitText) is not smaller than the digits")
      }
    }
  }
}

@Test @MainActor func intelligentSparklineDrawsChartContextGapsZerosAndContrast() throws {
  let curve: [Double?] = (0..<40).map { index in
    let wave = sin(Double(index) / 5) * 12
    return max(0, 23 + wave + sin(Double(index) * 1.9) * 2)
  }
  var gap = curve
  gap[18] = nil
  gap[19] = nil
  let smooth = faceView(.cpu) { item in item.values = curve }
  let gapped = faceView(.cpu) { item in item.values = gap }
  let zero = faceView(.cpu) { item in item.values = Array(repeating: 0, count: 40) }
  let empty = faceView(.cpu) { item in item.values = [] }
  let contrast = faceView(.cpu) { item in item.values = curve }
  contrast.increaseContrastOverride = true
  let geometry = try #require(smooth.currentFaceGeometry)
  let box = try #require(geometry.trailingBox)
  let sparkHeight = min(RotateSlotView.historyChartHeight, max(8, box.height - 8))
  let spark = NSRect(
    x: box.minX, y: floor(box.midY - sparkHeight / 2), width: box.width, height: sparkHeight)
  let topStrip = NSRect(x: spark.minX + 2, y: spark.maxY - 4, width: spark.width - 4, height: 2)
  let center = NSRect(x: box.minX + 2, y: box.midY - 4, width: box.width - 4, height: 8)
  let smoothRep = try render(smooth, name: "intelligent-sparkline-curve", scale: 4)
  let gappedRep = try render(gapped, name: "intelligent-sparkline-gap", scale: 4)
  let zeroRep = try render(zero, name: "intelligent-sparkline-zero", scale: 4)
  let emptyRep = try render(empty, name: "intelligent-sparkline-empty", scale: 4)
  let contrastRep = try render(contrast, name: "intelligent-sparkline-contrast", scale: 4)
  #expect(try png(smoothRep) != png(gappedRep))
  #expect(try png(smoothRep) != png(zeroRep))
  #expect(try png(smoothRep) != png(emptyRep))
  #expect(try png(smoothRep) != png(contrastRep))
  // The low-alpha rounded chart well is present even with no samples, and is not data.
  #expect(inkCount(emptyRep, in: topStrip, alphaThreshold: 0.03) > 0)
  #expect(inkCount(emptyRep, in: topStrip, alphaThreshold: 0.35) == 0)
  // Valid zeros keep a data line at the baseline; unavailable history shows only the
  // centered missing dash, never a fabricated zero trace.
  #expect(inkCount(zeroRep, in: center, alphaThreshold: 0.35) == 0)
  #expect(inkCount(emptyRep, in: center, alphaThreshold: 0.35) > 0)
  // The curve's high-contrast stroke spans more than a flat line, so it reads as a trend.
  let line = try #require(inkBounds(smoothRep, in: spark, alphaThreshold: 0.5))
  #expect(line.height > 1.5, "sparkline trend ink height \(line.height)")
  #expect(line.minX >= box.minX && line.maxX <= box.maxX + 0.5)
  // History-style horizontal chart aspect and an edge-to-edge trend across the track.
  #expect(spark.width >= 20 && spark.width <= 24, "chart width \(spark.width)")
  #expect(spark.height >= 12 && spark.height <= 14, "chart height \(spark.height)")
  #expect(spark.width / spark.height >= 1.5, "chart aspect \(spark.width / spark.height)")
  #expect(line.minX <= spark.minX + 2 && line.maxX >= spark.maxX - 2)
  // Increase Contrast keeps the chart monochrome but strengthens its tinted track/ink.
  let normalTrack = maxAlpha(smoothRep, in: topStrip)
  let contrastTrack = maxAlpha(contrastRep, in: topStrip)
  #expect(normalTrack > 0.08 && normalTrack < 0.18, "History-style track alpha \(normalTrack)")
  #expect(contrastTrack > normalTrack + 0.02)
}

@Test @MainActor func intelligentSensorFaceSeparatesTemperatureAndOtherUnits() throws {
  let temperature = faceView(.sensors)
  let temperatureRep = try render(temperature, name: "intelligent-sensor-temperature")
  #expect(inkPixels(temperatureRep) > 20)
  let fahrenheit = faceView(.sensors) { item in
    item.value = "126°"
  }
  #expect(try png(render(fahrenheit, name: "intelligent-sensor-fahrenheit")) != png(temperatureRep))
  for (label, value) in [
    ("FAN", "1200 rpm"), ("FAN", "9999 RPM"), ("PWR", "6.8W"), ("VOLT", "1.2V"),
    ("AMP", "2.4A"),
  ] {
    let view = faceView(.sensors) { item in
      item.label = label
      item.value = value
      item.progress = nil
      item.isTemperatureSensor = false
      item.sensorKind =
        switch label {
        case "FAN": .fan
        case "PWR": .power
        case "VOLT": .voltage
        case "AMP": .current
        default: nil
        }
      item.historyMaximum = nil
      item.values = [0, 200, 400, 600]
    }
    let rep = try render(
      view,
      name:
        "intelligent-sensor-\(label.lowercased())-\(value.replacingOccurrences(of: " ", with: "-").lowercased())"
    )
    #expect(inkPixels(rep) > 10, "\(label) \(value)")
    let missing = faceView(.sensors) { item in
      item.label = label
      item.value = "—"
      item.progress = nil
      item.isTemperatureSensor = false
      item.historyMaximum = nil
      item.values = []
    }
    #expect(
      inkPixels(try render(missing, name: "intelligent-sensor-\(label.lowercased())-missing")) > 10)
  }
}

@Test @MainActor func intelligentSensorSparklinePreservesHistoryAndUnavailableState() throws {
  let warm = faceView(.sensors) { item in
    item.values = [nil, 30, 45, 52]
    item.historyMaximum = 100
  }
  let flat = faceView(.sensors) { item in
    item.values = [0, 0, 0, 0]
    item.historyMaximum = 100
  }
  let unavailable = faceView(.sensors) { item in
    item.value = "—"
    item.progress = nil
    item.values = []
    item.historyMaximum = 100
  }
  let geometry = try #require(warm.currentFaceGeometry)
  let box = try #require(geometry.trailingBox)
  let warmRep = try render(warm, name: "intelligent-sensor-sparkline-warm")
  let flatRep = try render(flat, name: "intelligent-sensor-sparkline-zero")
  let unavailableRep = try render(unavailable, name: "intelligent-sensor-sparkline-unavailable")
  #expect(try png(warmRep) != png(flatRep))
  #expect(try png(warmRep) != png(unavailableRep))
  // Valid zeros remain data (no fake unavailable dash); an empty history stays honest.
  #expect(inkCount(warmRep, in: box) > 0)
  #expect(inkCount(flatRep, in: box) > 0)
  #expect(inkCount(unavailableRep, in: box) > 0)
  // The subtle chart well is present in every state; only the unavailable state puts a
  // high-contrast missing dash in the middle of it (valid zeros stay a data line).
  let center = NSRect(
    x: box.minX + 2, y: box.midY - 4, width: max(0, box.width - 4), height: 8)
  #expect(inkCount(flatRep, in: center, alphaThreshold: 0.02) > 0)
  #expect(inkCount(flatRep, in: center, alphaThreshold: 0.35) == 0)
  #expect(inkCount(unavailableRep, in: center, alphaThreshold: 0.35) > 0)
}

@Test @MainActor func intelligentDefaultClockReadoutCarriesATrailingDialReading() throws {
  var settings = Settings()
  var snapshot = Snapshot()
  let date = Date(timeIntervalSince1970: 1_700_000_000)
  snapshot.timestamp = date
  let item = MenuBarReadout.make(
    module: .clock, snapshot: snapshot, settings: settings, history: [])
  let dial = try #require(item.clockDial)
  let components = Calendar.current.dateComponents([.hour, .minute], from: date)
  #expect(dial.hour == components.hour && dial.minute == components.minute)
  #expect(String(format: "%02d:%02d", dial.hour, dial.minute) == item.value)
  settings.clockMenu.custom = true
  settings.clockMenu.entries = [
    ClockMenuEntry(name: "Local", zone: "UTC", firstLine: "{analog}", secondLine: "")
  ]
  let custom = MenuBarReadout.make(
    module: .clock, snapshot: snapshot, settings: settings, history: [])
  #expect(custom.clock != nil)
  #expect(custom.clockDial == nil)
}

@Test @MainActor func intelligentClockFacePreservesCustomDialAndCalendarContent() throws {
  let defaultView = faceView(.clock)
  let defaultRep = try render(defaultView, name: "intelligent-clock-default")
  #expect(inkPixels(defaultRep) > 20)
  let reading = try #require(ClockDialReading(hour: 10, minute: 8, second: 31))
  let content = ClockMenuContent(
    first: ClockMenuLine([.text("FRI "), .dial(reading)]),
    second: ClockMenuLine([.calendar(8), .text(" 10:08")]))
  let custom = faceView(.clock) { item in
    item.label = "Local"
    item.value = content.first.text
    item.secondary = content.second?.text
    item.clock = content
  }
  let customRep = try render(custom, name: "intelligent-clock-custom")
  #expect(inkPixels(customRep) > 20)
  #expect(try png(customRep) != png(defaultRep))
  // Default Time reserves its trailing dial; custom clocks draw no trailing visual and
  // therefore reserve no trailing gap or column.
  #expect(try #require(defaultView.currentFaceGeometry).trailingBox != nil)
  #expect(try #require(custom.currentFaceGeometry).trailingBox == nil)
  let singleLine = faceView(.clock) { item in
    item.clock = ClockMenuContent(first: ClockMenuLine([.text("12:41")]), second: nil)
  }
  #expect(inkPixels(try render(singleLine, name: "intelligent-clock-single-line")) > 10)
  #expect(try #require(singleLine.currentFaceGeometry).trailingBox == nil)
}

@Test @MainActor func intelligentCustomClockDescendersFitAtEveryHeight() throws {
  let singleLine = ClockMenuContent(
    first: ClockMenuLine([.text("Friday 10:08")]), second: nil)
  let twoLine = ClockMenuContent(
    first: ClockMenuLine([.text("Tokyo, (gypsy)")]),
    second: ClockMenuLine([.text("(gym) Friday")]))
  for height in [22.0, 24.0, 37.0] {
    let barHeight = CGFloat(height)
    // Single-line content is vertically centred in the bar at the shared content origin.
    let single = faceView(.clock) { item in
      item.clock = singleLine
      item.clockDial = nil
    }
    single.frame = .init(x: 0, y: 0, width: single.preferredWidth, height: barHeight)
    let singleGeometry = try #require(single.currentFaceGeometry)
    let singleContentMaxX = singleGeometry.contentMaxX
    let singleRect = NSRect(
      x: singleGeometry.contentOriginX, y: 0,
      width: singleContentMaxX - singleGeometry.contentOriginX, height: barHeight)
    let singleRep = try render(
      single, name: "intelligent-clock-descender-single-\(Int(height))", scale: 4)
    let singleInk = try #require(inkBounds(singleRep, in: singleRect))
    #expect(singleInk.minY >= 1, "single-line bottom margin at \(height): \(singleInk)")
    #expect(singleInk.maxY <= barHeight - 1, "single-line top margin at \(height): \(singleInk)")
    #expect(singleInk.maxX <= singleContentMaxX + 0.5)
    let clockFont = single.typography.fonts[.standard]!
    let textSize = single.size("Friday 10:08", font: clockFont)
    let centeredOriginY = floor(barHeight / 2 - textSize.height / 2)
    let reference = try textInkBounds(
      "Friday 10:08", font: clockFont, origin: .init(x: 4, y: centeredOriginY),
      canvas: .init(x: 0, y: 0, width: 120, height: barHeight))
    #expect(abs(singleInk.height - reference.height) <= 0.5, "single-line clipped at \(height)")
    #expect(abs(singleInk.midY - reference.midY) <= 0.5, "single-line not centred at \(height)")
    #expect(abs(singleInk.midY - barHeight / 2) <= 2, "single-line vertical centre at \(height)")

    // Two-line content uses the 10.5 pt stacked font and keeps both descender rows inside.
    let two = faceView(.clock) { item in
      item.clock = twoLine
      item.clockDial = nil
    }
    two.frame = .init(x: 0, y: 0, width: two.preferredWidth, height: barHeight)
    let twoGeometry = try #require(two.currentFaceGeometry)
    let twoContentMaxX = twoGeometry.contentMaxX
    let contentWidth = twoContentMaxX - twoGeometry.contentOriginX
    let topRect = NSRect(
      x: twoGeometry.contentOriginX, y: barHeight / 2, width: contentWidth,
      height: barHeight / 2)
    let bottomRect = NSRect(
      x: twoGeometry.contentOriginX, y: 0, width: contentWidth, height: barHeight / 2)
    let twoRep = try render(
      two, name: "intelligent-clock-descender-two-line-\(Int(height))", scale: 4)
    let topInk = try #require(inkBounds(twoRep, in: topRect))
    let bottomInk = try #require(inkBounds(twoRep, in: bottomRect))
    #expect(topInk.minY >= 0.5 && topInk.maxY <= barHeight - 0.5, "top row at \(height): \(topInk)")
    #expect(
      bottomInk.minY >= 0.5 && bottomInk.maxY <= barHeight - 0.5,
      "bottom row at \(height): \(bottomInk)")
    #expect(topInk.minY > bottomInk.maxY, "rows overlap at \(height)")
    #expect(topInk.maxX <= twoContentMaxX + 0.5 && bottomInk.maxX <= twoContentMaxX + 0.5)
    let stackedFont = two.typography.networkFonts[.standard]!
    let topReference = try textInkBounds(
      "Tokyo, (gypsy)", font: stackedFont, origin: .init(x: 4, y: 10),
      canvas: .init(x: 0, y: 0, width: 160, height: 40))
    let bottomReference = try textInkBounds(
      "(gym) Friday", font: stackedFont, origin: .init(x: 4, y: 10),
      canvas: .init(x: 0, y: 0, width: 160, height: 40))
    #expect(abs(topInk.height - topReference.height) <= 0.5, "top clipped at \(height)")
    #expect(abs(bottomInk.height - bottomReference.height) <= 0.5, "bottom clipped at \(height)")
  }
}

@Test @MainActor func intelligentCustomClockCentersItsCurrentContentWithoutResizingForValues()
  throws
{
  let singleLine = ClockMenuContent(
    first: ClockMenuLine([.text("Friday 10:08")]), second: nil)
  let twoLine = ClockMenuContent(
    first: ClockMenuLine([.text("Tokyo, (gypsy)")]),
    second: ClockMenuLine([.text("(gym) Friday")]))
  for (name, content) in [("single", singleLine), ("two-line", twoLine)] {
    let view = faceView(.clock) { item in
      item.clock = content
      item.clockDial = nil
    }
    view.frame = .init(x: 0, y: 0, width: view.preferredWidth, height: 24)
    let width = view.preferredWidth
    let faceX = CGFloat(RotateSlotMetrics.railReserve)
    let faceWidth = width - faceX - CGFloat(RotateSlotMetrics.trailingPadding)
    let geometry = try #require(view.currentFaceGeometry)
    #expect(geometry.trailingBox == nil)
    #expect(
      abs(geometry.contentWidth - view.layoutContentWidth(for: view.readouts[0])) < 0.001)
    let rep = try render(view, name: "intelligent-custom-clock-centered-\(name)")
    let ink = try #require(
      inkBounds(rep, in: .init(x: faceX, y: 0, width: faceWidth, height: 24)),
      "\(name) custom clock ink")
    let left = ink.minX - faceX
    let right = faceX + faceWidth - ink.maxX
    #expect(
      abs(left - right) <= 1.5,
      "\(name) custom clock not centered: left \(left), right \(right)")
    // Same content renders at the same fixed slot width.
    view.readouts = view.readouts
    #expect(view.preferredWidth == width)
  }
}

@Test @MainActor func classicSymbolsKeepIndependentSizingAndTheChargingBoltDimensions() throws {
  func boltRect(barHeight: CGFloat) -> NSRect {
    let rect = NSRect(x: 0, y: floor((barHeight - 16) / 2), width: 39, height: 16)
    let body = NSRect(x: rect.minX, y: rect.minY + 2, width: 23, height: 12)
    return NSRect(x: body.maxX + 5, y: rect.minY + 1, width: 10, height: 14)
  }
  for height in [22.0, 24.0, 33.0] {
    let source = boltRect(barHeight: height)
    let target = MenuBarReadoutView.classicSymbolTargetRect(in: source)
    #expect(target == source, "classic charging bolt target at \(height): \(target)")
    #expect(target.width == 10 && target.height == 14)
    var item = MenuBarReadout(
      label: "BAT", value: "48%", secondary: nil, style: .battery)
    item.module = .battery
    item.charging = true
    item.progress = 48
    item.batteryShowsValue = false
    let view = MenuBarReadoutView()
    view.appearance = NSAppearance(named: .aqua)
    view.readouts = [item]
    view.frame = .init(x: 0, y: 0, width: 39, height: height)
    let rep = try render(
      view, name: "classic-battery-charging-bolt-\(Int(height))", scale: 4)
    let boltInk = try #require(
      inkBounds(rep, in: .init(x: source.minX - 0.5, y: 0, width: 11, height: height)),
      "classic bolt ink at \(height)")
    #expect(boltInk.height >= 11.5, "classic bolt height at \(height): \(boltInk)")
    #expect(boltInk.width >= 6.5, "classic bolt width at \(height): \(boltInk)")
  }
}

@Test @MainActor func intelligentModuleIconsAspectFitInsideTheIconColumn() throws {
  let view = slotView(appearance: .aqua)
  view.frame = .init(x: 0, y: 0, width: view.preferredWidth, height: 24)
  let geometry = try #require(view.currentFaceGeometry)
  let typography = MenuBarTypography.forWeight(.regular)
  let names = Set(Module.allCases.map(\.symbol) + ["powerplug", "bolt.fill"])
  for name in names {
    let image = try #require(typography.symbols[name])
    let target = MenuBarReadoutView.aspectFitSymbolTargetRect(
      naturalSize: image.size, in: geometry.iconBox, maxSide: 17)
    #expect(target.width > 0 && target.height > 0, "\(name)")
    #expect(target.width <= 17.001 && target.height <= 17.001, "\(name) exceeds box")
    #expect(
      abs(target.width / target.height - image.size.width / image.size.height) < 0.01,
      "\(name) stretched: \(target) natural \(image.size)")
    #expect(abs(target.midX - geometry.iconBox.midX) <= 0.5, "\(name) x centre")
    #expect(abs(target.midY - geometry.iconBox.midY) <= 0.5, "\(name) y centre")
  }
  // Non-square module icons keep their tall/wide orientation rather than becoming square.
  let thermometer = try #require(typography.symbols[Module.sensors.symbol])
  let thermometerTarget = MenuBarReadoutView.aspectFitSymbolTargetRect(
    naturalSize: thermometer.size, in: geometry.iconBox, maxSide: 17)
  #expect(thermometer.size.height > thermometer.size.width)
  #expect(thermometerTarget.height > thermometerTarget.width)
  let memory = try #require(typography.symbols[Module.memory.symbol])
  let memoryTarget = MenuBarReadoutView.aspectFitSymbolTargetRect(
    naturalSize: memory.size, in: geometry.iconBox, maxSide: 17)
  #expect(memory.size.width > memory.size.height)
  #expect(memoryTarget.width > memoryTarget.height)
  let powerplug = try #require(typography.symbols["powerplug"])
  let powerplugTarget = MenuBarReadoutView.aspectFitSymbolTargetRect(
    naturalSize: powerplug.size, in: .init(x: 0, y: 0, width: 17, height: 24), maxSide: 17)
  #expect(powerplug.size.width > powerplug.size.height)
  #expect(powerplugTarget.width > powerplugTarget.height)
  // Classic callers keep independent width/height caps (10×14), while Intelligent's
  // bolt target preserves natural aspect inside its 10×14 slot.
  let bolt = try #require(typography.symbols["bolt.fill"])
  let boltRect = NSRect(x: 0, y: 0, width: 10, height: 14)
  let classicBolt = MenuBarReadoutView.classicSymbolTargetRect(in: boltRect)
  #expect(classicBolt.width == 10 && classicBolt.height == 14)
  let aspectBolt = MenuBarReadoutView.aspectFitSymbolTargetRect(
    naturalSize: bolt.size, in: boltRect, maxSide: 14)
  #expect(aspectBolt.height > aspectBolt.width)
  #expect(abs(aspectBolt.width / aspectBolt.height - bolt.size.width / bolt.size.height) < 0.01)
}

@Test @MainActor func intelligentWeatherFacesCenterActualContentInsideTheFixedSlot() throws {
  let labels = [
    "Off", "Set location", "Updating", "Unavailable", "Unknown", "Sunny", "Clear",
    "Mostly clear", "Partly cloudy", "Cloudy", "Foggy", "Thunderstorms", "Sleet", "Snowy",
    "Rainy",
  ]
  let values = [
    ("Sunny", "18°C"), ("Partly cloudy", "-12°F"), ("Thunderstorms", "104°F"),
    ("Updating", "—"), ("Off", "—"),
  ]
  let view = slotView(appearance: .aqua, cuts: 8)
  view.frame = .init(x: 0, y: 0, width: view.preferredWidth, height: 24)
  let width = view.preferredWidth
  #expect(width <= 110, "all-nine slot width \(width)")
  let faceX = CGFloat(RotateSlotMetrics.railReserve)
  let faceWidth = width - faceX - CGFloat(RotateSlotMetrics.trailingPadding)
  let faceRect = NSRect(x: faceX, y: 0, width: faceWidth, height: 24)
  var cases = values.map { (label: $0.0, value: $0.1) }
  cases += labels.map { ($0, "—") }
  for (label, value) in cases {
    var readouts = view.readouts
    let weather = try #require(readouts.firstIndex { $0.module == .weather })
    readouts[weather].label = label
    readouts[weather].value = value
    view.readouts = readouts
    #expect(view.spokenSummary().hasPrefix("Weather"), "\(label) not showing")
    #expect(view.preferredWidth == width, "\(label) changed slot width")
    let geometry = try #require(view.currentFaceGeometry)
    #expect(geometry.trailingBox == nil)
    #expect(
      abs(geometry.contentWidth - view.layoutContentWidth(for: readouts[weather])) < 0.001,
      "\(label) layout width")
    let rep = try render(
      view,
      name:
        "intelligent-weather-centered-\(label.replacingOccurrences(of: " ", with: "-").lowercased())-value"
    )
    let ink = try #require(inkBounds(rep, in: faceRect), "\(label) weather ink")
    let left = ink.minX - faceRect.minX
    let right = faceRect.maxX - ink.maxX
    #expect(left >= 0 && right >= 0, "\(label) outside face")
    #expect(
      abs(left - right) <= 1.5,
      "\(label) weather not centered: left \(left), right \(right)")
  }
}

@Test @MainActor func intelligentWeatherFacePreservesEveryStatusLabelWithoutFakeData() throws {
  let labels = [
    "Off", "Set location", "Updating", "Unavailable", "Unknown", "Sunny", "Clear",
    "Mostly clear", "Partly cloudy", "Cloudy", "Foggy", "Thunderstorms", "Sleet", "Snowy",
    "Rainy",
  ]
  #expect(Set(labels).isSubset(of: Set(RotateSlotView.weatherLabelTemplates)))
  let symbols = [
    "Sunny": "sun.max", "Clear": "moon.stars", "Mostly clear": "cloud.sun",
    "Partly cloudy": "cloud.sun", "Cloudy": "cloud", "Foggy": "cloud.fog",
    "Thunderstorms": "cloud.bolt.rain", "Sleet": "cloud.sleet", "Snowy": "cloud.snow",
    "Rainy": "cloud.rain",
  ]
  for label in labels {
    let view = faceView(.weather) { item in
      item.label = label
      item.value = "—"
      item.symbol = symbols[label] ?? "questionmark.circle"
    }
    let rep = try render(
      view,
      name: "intelligent-weather-\(label.replacingOccurrences(of: " ", with: "-").lowercased())")
    #expect(inkPixels(rep) > 10, "\(label)")
  }
  for (label, value, symbol) in [
    ("Sunny", "104°F", "sun.max"), ("Partly cloudy", "-12°F", "cloud.sun"),
    ("Thunderstorms", "18°C", "cloud.bolt.rain"),
  ] {
    let view = faceView(.weather) { item in
      item.label = label
      item.value = value
      item.symbol = symbol
    }
    let rep = try render(
      view,
      name:
        "intelligent-weather-\(label.replacingOccurrences(of: " ", with: "-").lowercased())-value")
    #expect(inkPixels(rep) > 10, "\(label) \(value)")
  }
}

// MARK: - Fixed width and rotation

@Test @MainActor func intelligentSlotKeepsOneFixedWidthAcrossTheWholeCycle() throws {
  let view = slotView(appearance: .aqua)
  let width = view.preferredWidth
  // The horizontal History-style chart grows the all-nine slot only within the <=110 pt
  // target while keeping the slot fixed.
  #expect(width <= 110, "all-nine slot width \(width)")
  for cut in 1...10 {
    view.tick(now: Double(cut) * RotateAdvancer.dwell, clockOnly: false)
    view.interruptCut()
    #expect(view.preferredWidth == width)
  }
  let attention = slotView(appearance: .aqua, bands: rotateBands())
  let attentionWidth = attention.preferredWidth
  for cut in 1...6 {
    attention.tick(now: Double(cut) * RotateAdvancer.dwell, clockOnly: false)
    attention.interruptCut()
    #expect(attention.preferredWidth == attentionWidth)
  }
}

@Test @MainActor func intelligentSlotWidthStaysFixedWhenValuesChange() throws {
  let view = slotView(appearance: .aqua)
  let width = view.preferredWidth
  #expect(width >= CGFloat(RotateSlotMetrics.railReserve) + RotateSlotView.minimumFaceWidth)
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
  for (value, secondary) in [
    ("↑ >999 EB/s", "↓ >999 EB/s"), ("↑ 10.0 MB/s", "↓ 1.0 KB/s"),
    ("↑ 512 B/s", "↓ 2.0 KB/s"), ("↑ 0 B/s", "↓ 0 B/s"), ("↑ —", "↓ 1.0 KB/s"),
    ("↑ 999 MB/s", "↓ —"),
  ] {
    readouts[network].value = value
    readouts[network].secondary = secondary
    view.readouts = readouts
    #expect(view.preferredWidth == width, "\(value) \(secondary)")
  }
}

@Test @MainActor func intelligentSlotReservesTemplatesNotCurrentValuesAndCustomClockMayWiden()
  throws
{
  let view = RotateSlotView()
  view.readouts = [rotateReadouts()[0]]
  let width = view.preferredWidth
  let rail = CGFloat(RotateSlotMetrics.railReserve)
  let trailing = CGFloat(RotateSlotMetrics.trailingPadding)
  #expect(width >= rail + RotateSlotView.minimumFaceWidth + trailing)
  var wide = view.readouts
  wide[0].value = "100%"
  view.readouts = wide
  #expect(view.preferredWidth == width)
  // A custom clock longer than its template can still widen the slot, as before.
  let long = ClockMenuContent(
    first: ClockMenuLine([.text("Wednesday 2026-12-16 12:41:59 PM")]), second: nil)
  var clock = MenuBarReadout(
    label: "Local", value: long.first.text, secondary: nil, style: .stacked)
  clock.module = .clock
  clock.clock = long
  view.readouts = [clock]
  #expect(view.preferredWidth > width)
}

@Test @MainActor func intelligentSlotReservesRoomForWidestWeatherLabelsAndFahrenheit() throws {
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

// MARK: - Anomalies, rail, manual switching and accessibility

@Test @MainActor func intelligentSlotEntersAttentionModeAndRotatesAnomaliesHighestFirst() throws {
  let view = slotView(appearance: .aqua, bands: rotateBands())
  // Sensors is the high anomaly; CPU and Power are mid-high in menu-bar order.
  #expect(view.spokenSummary().hasPrefix("Sensors 52 degrees, 6 of 9"))
  #expect(
    view.spokenSummary().contains(
      "Attention: Sensors thermal state Critical, 52 degrees; CPU utilization elevated, 23 percent; Power battery low, 18 percent."
    ))
  _ = try render(view, name: "intelligent-attention-sensors")
  view.tick(now: 4, clockOnly: false)
  view.interruptCut()
  #expect(view.spokenSummary().hasPrefix("CPU 23 percent, 1 of 9"))
  _ = try render(view, name: "intelligent-attention-cpu")
  view.tick(now: 8, clockOnly: false)
  view.interruptCut()
  #expect(view.spokenSummary().hasPrefix("Power 18 percent, 7 of 9"))
  _ = try render(view, name: "intelligent-attention-power")
}

@Test @MainActor func intelligentSlotPreemptsANormalReadoutOnTheNextTickAndRecovers() throws {
  let view = slotView(appearance: .aqua)
  #expect(view.spokenSummary().hasPrefix("CPU 23 percent, 1 of 9"))
  // Anomaly appears at tick 1 while CPU is showing: preempts immediately.
  view.bands = [.sensors: .high]
  view.tick(now: 1, clockOnly: false)
  view.interruptCut()
  #expect(view.spokenSummary().hasPrefix("Sensors 52 degrees, 6 of 9"))
  // Recovery to no bands resumes normal rotation from the readout on screen: before the
  // dwell it stays on Sensors, then advances in menu-bar order to Power.
  view.bands = [:]
  view.tick(now: 2, clockOnly: false)
  #expect(view.spokenSummary().hasPrefix("Sensors 52 degrees, 6 of 9"))
  view.tick(now: 5, clockOnly: false)
  view.interruptCut()
  #expect(view.spokenSummary().hasPrefix("Power 18 percent, 7 of 9"))
}

@Test @MainActor func intelligentSlotScrollBrowsesAllReadoutsAndHoldsWhileHovered() throws {
  let view = slotView(
    appearance: .aqua, bands: [.sensors: .high, .battery: .midHigh])
  // Attention starts on Sensors (highest anomaly), but manual browsing covers CPU too.
  view.hovered = true
  let start = view.spokenSummary()
  #expect(start.hasPrefix("Sensors 52 degrees, 6 of 9"))
  // Scroll down (negative delta) = next available: Power, Clock, Weather, CPU wrap.
  #expect(
    view.handleScroll(
      deltaY: -1, precise: false, phase: .none, momentum: false, timestamp: 1, now: 1))
  view.interruptCut()
  #expect(view.spokenSummary().hasPrefix("Power 18 percent, 7 of 9"))
  // Scroll up = previous.
  #expect(
    view.handleScroll(
      deltaY: 1, precise: false, phase: .none, momentum: false, timestamp: 2, now: 2))
  view.interruptCut()
  #expect(view.spokenSummary().hasPrefix("Sensors 52 degrees, 6 of 9"))
  // Step to CPU (normal readout) through the cycle: prev from Sensors = Network, Disks, GPU,
  // Memory, CPU.
  for step in 3...7 {
    #expect(
      view.handleScroll(
        deltaY: 1, precise: false, phase: .none, momentum: false, timestamp: Double(step),
        now: Double(step)))
    view.interruptCut()
  }
  #expect(view.spokenSummary().hasPrefix("CPU 23 percent, 1 of 9"))
  // While hovered, anomaly preemption cannot yank the manual selection away.
  view.tick(now: 100, clockOnly: false)
  #expect(view.spokenSummary().hasPrefix("CPU 23 percent, 1 of 9"))
  // Hover exit resumes anomaly priority on the next tick.
  view.hovered = false
  view.tick(now: 101, clockOnly: false)
  view.interruptCut()
  #expect(view.spokenSummary().hasPrefix("Sensors 52 degrees, 6 of 9"))
}

@Test @MainActor func intelligentSlotScrollResetsTheDwellTimer() throws {
  let view = slotView(appearance: .aqua)
  #expect(view.spokenSummary().hasPrefix("CPU 23 percent, 1 of 9"))
  view.hovered = true
  #expect(
    view.handleScroll(
      deltaY: -1, precise: false, phase: .none, momentum: false, timestamp: 1.5, now: 1.5))
  view.interruptCut()
  #expect(view.spokenSummary().hasPrefix("Memory 58 percent, 2 of 9"))
  view.hovered = false
  // Less than a dwell after the manual switch: no automatic cut yet.
  view.tick(now: 4.0, clockOnly: false)
  #expect(view.spokenSummary().hasPrefix("Memory 58 percent, 2 of 9"))
  view.tick(now: 5.5, clockOnly: false)
  view.interruptCut()
  #expect(view.spokenSummary().hasPrefix("GPU 12 percent, 3 of 9"))
}

@Test @MainActor func intelligentSlotSpokenSummaryListsElevatedBandWordsHighFirst() throws {
  var readouts = rotateReadouts()
  readouts.removeAll { $0.module == .battery }
  let view = RotateSlotView()
  view.readouts = readouts
  view.bands = [.sensors: .midHigh]
  view.tick(now: 0, clockOnly: false)
  let summary = view.spokenSummary()
  #expect(summary.hasPrefix("Sensors 52 degrees, 6 of 8"))
  #expect(summary.contains("Sensors thermal state elevated"))
  #expect(!summary.contains("Fair"))
  // Multiple elevated readouts list high severity before mid-high, in menu-bar order.
  let mixed = RotateSlotView()
  mixed.readouts = rotateReadouts()
  mixed.bands = [.cpu: .midHigh, .disks: .high, .sensors: .midHigh]
  mixed.tick(now: 0, clockOnly: false)
  let text = mixed.spokenSummary()
  #expect(text.hasPrefix("Disks 62 percent, 4 of 9"))
  let attention = try #require(text.range(of: "Attention: "))
  let ordered = String(text[attention.upperBound...])
  let disks = try #require(ordered.range(of: "Disks almost out of space"))
  let cpu = try #require(ordered.range(of: "CPU utilization elevated"))
  let sensors = try #require(ordered.range(of: "Sensors thermal state elevated"))
  #expect(disks.lowerBound < cpu.lowerBound && cpu.lowerBound < sensors.lowerBound)
}

@Test @MainActor func intelligentPowerLowFaceAndBatterySourceDecisionsSurvive() throws {
  let view = RotateSlotView()
  var readouts = rotateReadouts()
  let index = try #require(readouts.firstIndex { $0.module == .battery })
  readouts[index].powerLowFace = false
  view.readouts = readouts
  view.bands = [.battery: .none]
  #expect(!view.powerLowFace(for: .battery))
  view.bands = [.battery: .midHigh]
  #expect(view.powerLowFace(for: .battery))
  view.bands = [.battery: .high]
  #expect(view.powerLowFace(for: .battery))
  view.bands = [.cpu: .high]
  #expect(!view.powerLowFace(for: .battery) && !view.powerLowFace(for: .cpu))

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
  #expect(powerReadout(percent: 18, externalPower: false, charging: false).powerLowFace)
  #expect(!powerReadout(percent: 8, externalPower: true, charging: false).powerLowFace)
  #expect(!powerReadout(percent: 8, externalPower: true, charging: true).powerLowFace)
  #expect(!powerReadout(percent: 60, externalPower: false, charging: false).powerLowFace)
}

// MARK: - Click routing, popover and cut lifecycle

@Test @MainActor func intelligentSlotClicksOpenTheCurrentlyDisplayedModule() throws {
  let view = slotView(appearance: .aqua)
  #expect(view.segments.count == 1)
  #expect(view.segments.first?.module == .cpu)
  #expect(view.routedModule == .cpu)
  for x in [CGFloat(0), 3, view.bounds.width - 1] {
    #expect(view.module(at: x) == .cpu)
  }
  // Rotation updates the click target with the readout on screen.
  view.tick(now: RotateAdvancer.dwell, clockOnly: false)
  view.interruptCut()
  #expect(view.module(at: 4) == .memory)
  #expect(view.segments.first?.module == .memory)
  // Unavailable current module routes to the first available safe fallback.
  view.readouts = rotateReadouts().map { item in
    var value = item
    if item.module == .memory || item.module == .cpu { value.value = "—" }
    return value
  }
  #expect(view.routedModule == .gpu)
  #expect(view.module(at: 4) == .gpu)
}

@Test @MainActor func intelligentControllerRoutesItsSingleItemToTheCurrentReadout() throws {
  _ = NSApplication.shared
  let slot = slotView(appearance: .aqua)
  let button = NSButton(frame: .init(x: 0, y: 0, width: slot.preferredWidth, height: 24))
  slot.frame = button.bounds
  button.addSubview(slot)
  let rotating = StatusItemController(
    targets: [.init(module: .overview, button: button, readout: slot)], rotating: true)
  #expect(rotating.isCombined && rotating.isRotating)
  #expect(rotating.targets.map(\.module) == [.cpu])
  slot.tick(now: RotateAdvancer.dwell, clockOnly: false)
  slot.interruptCut()
  #expect(rotating.targets.map(\.module) == [.memory])
  let combined = StatusItemController(
    targets: [.init(module: .cpu, button: button, readout: slot)], combined: true)
  #expect(!combined.isRotating)
  #expect(combined.targets.map(\.module) == [.cpu])
}

@Test @MainActor func intelligentSlotCutsNeverEndBlankAndInterruptToEndState() throws {
  let view = slotView(appearance: .aqua, animatesCuts: true)
  view.tick(now: RotateAdvancer.dwell, clockOnly: false)
  let cover = try #require(view.cutCover)
  let layer = try #require(cover.layer)
  let animation = try #require(
    layer.animation(forKey: RotateCutFrameView.animationKey) as? CAKeyframeAnimation)
  let values = try #require(animation.values)
  let keyTimes = try #require(animation.keyTimes)
  #expect(keyTimes.count == values.count + 1)
  #expect(keyTimes.first?.doubleValue == 0 && keyTimes.last?.doubleValue == 1)
  #expect(zip(keyTimes, keyTimes.dropFirst()).allSatisfy { $0.doubleValue < $1.doubleValue })
  let end = try #require(cgImage(layer.contents))
  let lastFrame = try #require(cgImage(values.last))
  for (index, value) in values.enumerated() {
    let frame = try #require(cgImage(value))
    #expect(inkPixels(frame) > 30, "frame \(index)")
    #expect(frame.width == end.width && frame.height == end.height)
    #expect(frame.width == Int(ceil(view.bounds.width * (CGFloat(end.width) / view.bounds.width))))
  }
  #expect(end.width == lastFrame.width && end.height == lastFrame.height)
  #expect(inkPixels(end) == inkPixels(lastFrame))
  cover.animationDidStop(animation, finished: true)
  #expect(!view.isCutting && view.cutCover == nil)
  #expect(!view.subviews.contains { $0 is RotateCutFrameView })
  #expect(inkPixels(try render(view, name: "intelligent-after-cut-finished")) > 20)
}

@Test @MainActor func intelligentPausedAndCutFramesSnapshotStates() throws {
  for appearance in [NSAppearance.Name.aqua, .darkAqua] {
    let label = appearance == .aqua ? "light" : "dark"
    let paused = slotView(appearance: appearance)
    paused.paused = true
    paused.frame = .init(x: 0, y: 0, width: paused.preferredWidth, height: 24)
    let pausedRep = try render(paused, name: "intelligent-paused-\(label)")
    #expect(inkPixels(pausedRep) > 30)
    let slot = slotView(appearance: appearance)
    slot.frame = .init(x: 0, y: 0, width: slot.preferredWidth, height: 24)
    let cut = RotateCut(from: .cpu, to: .memory, wraps: false)
    let frames = try #require(slot.renderCutFrames(cut, scale: 2))
    #expect(frames.count == RotateSlotView.advanceFrames + 1)
    let middle = try #require(frames.dropFirst(frames.count / 2).first)
    try saveSnapshot(middle, name: "intelligent-cut-mid-\(label)")
    #expect(inkPixels(middle) > 30)
    let wrap = RotateCut(from: .weather, to: .cpu, wraps: true)
    let wrapFrames = try #require(slot.renderCutFrames(wrap, scale: 2))
    #expect(wrapFrames.count == RotateSlotView.wrapFrames + 1)
    let wrapMiddle = try #require(wrapFrames.dropFirst(wrapFrames.count / 2).first)
    try saveSnapshot(wrapMiddle, name: "intelligent-cut-wrap-mid-\(label)")
    #expect(inkPixels(wrapMiddle) > 30)
  }
}

@Test @MainActor func intelligentCutFramesRenderBothFacesForEveryCut() throws {
  let view = slotView(appearance: .darkAqua)
  let readouts = view.readouts
  let modules = readouts.compactMap(\.module)
  for index in 0..<modules.count {
    let cut = RotateCut(
      from: modules[index], to: modules[(index + 1) % modules.count],
      wraps: index == modules.count - 1)
    let frames = try #require(view.renderCutFrames(cut, scale: 2))
    #expect(
      frames.count == (cut.wraps ? RotateSlotView.wrapFrames : RotateSlotView.advanceFrames) + 1)
    #expect(frames.allSatisfy { inkPixels($0) > 20 })
  }
}

@Test @MainActor func intelligentCutIsReleasedWhenTheItemLeavesItsWindow() throws {
  let view = slotView(appearance: .aqua, animatesCuts: true)
  view.tick(now: RotateAdvancer.dwell, clockOnly: false)
  let cover = try #require(view.cutCover)
  #expect(cover.layer?.animation(forKey: RotateCutFrameView.animationKey) != nil)
  view.viewWillMove(toWindow: nil)
  #expect(!view.isCutting)
  #expect(cover.layer?.animation(forKey: RotateCutFrameView.animationKey) == nil)
  #expect(cover.layer?.contents == nil)
  #expect(cover.superview == nil)
}

@Test @MainActor func rotateControllerPushesTheDropdownToTheSlotAtOnce() throws {
  _ = NSApplication.shared
  let slot = slotView(appearance: .aqua, animatesCuts: true)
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
  // Keyboard/VoiceOver activation opens the currently displayed module, not Overview.
  #expect(app.detail?.selected == .cpu)
  popover.close()
  #expect(!popover.isShown && !slot.popoverOpen)
}

@Test @MainActor func rotateControllerResetsItsBandsAndRotationWhenTheLayoutChanges() throws {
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
  // not skip the sustained wait. Rotation also restarts from the first available readout.
  controller.applyLayout(.separate)
  #expect(controller.rotateBands.isEmpty && !controller.isRotating)
  controller.applyLayout(.rotate)
  #expect(controller.isRotating && controller.rotateBands.isEmpty)
  #expect(slot.spokenSummary().hasPrefix("CPU 23 percent"))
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

@Test @MainActor func intelligentSlotTooltipsExposeScrollAndCurrentModule() throws {
  #expect(
    StatusItemController.intelligentToolTip(module: .cpu, paused: false)
      == "TinyStats — click for CPU details; scroll to switch; right-click for options")
  #expect(
    StatusItemController.intelligentToolTip(module: .battery, paused: true)
      .contains("paused")
      && StatusItemController.intelligentToolTip(module: .battery, paused: true).contains(
        "Power details")
  )
  #expect(
    StatusItemController.intelligentHelp(module: .memory)
      == "Scroll over the item to switch readouts; click for Memory details; right-click for options."
  )
}

@Test @MainActor func intelligentAppDelegateConsumesScrollOnlyOverTheStatusItem() throws {
  _ = NSApplication.shared
  let screen = try #require(NSScreen.main).frame
  let window = NSWindow(
    contentRect: .init(x: screen.minX + 100, y: screen.maxY - 110, width: 300, height: 60),
    styleMask: [.titled], backing: .buffered, defer: false)
  window.isReleasedWhenClosed = false
  window.orderFrontRegardless()
  let slot = RotateSlotView()
  slot.animatesCuts = false
  slot.readouts = rotateReadouts().filter { $0.module == .cpu || $0.module == .memory }
  slot.tick(now: 0, clockOnly: false)
  slot.frame = .init(x: 0, y: 0, width: slot.preferredWidth, height: 24)
  let button = NSButton(frame: .init(x: 20, y: 20, width: slot.preferredWidth, height: 24))
  slot.frame = button.bounds
  button.addSubview(slot)
  window.contentView?.addSubview(button)
  window.layoutIfNeeded()
  var settings = Settings()
  settings.layout = .rotate
  settings.readouts = [.cpu, .memory]
  let items = StatusItemController(
    targets: [.init(module: .overview, button: button, readout: slot)], rotating: true)
  let app = AppDelegate(
    statusItems: items, popoverInteraction: PopoverInteraction(), settings: settings,
    clickTrace: MenuBarClickTrace(environment: [:]))
  defer {
    app.popoverInteraction.stop()
    window.close()
  }
  let point = window.convertPoint(
    toScreen: button.convert(.init(x: button.bounds.midX, y: button.bounds.midY), to: nil))
  #expect(PopoverInteraction.screenRect(of: button)?.contains(point) == true)
  #expect(slot.spokenSummary().hasPrefix("CPU 23 percent"))
  #expect(
    app.handleStatusScroll(
      deltaY: -1, precise: false, phase: .none, momentum: false, timestamp: 1,
      screenPoint: point))
  slot.interruptCut()
  #expect(slot.spokenSummary().hasPrefix("Memory 58 percent"))
  // Tooltip and accessibility chrome update immediately with the scroll switch.
  #expect(button.toolTip?.contains("Memory details") == true)
  #expect(button.accessibilityLabel()?.contains("Memory 58 percent") == true)
  #expect(button.accessibilityHelp()?.contains("Memory details") == true)
  // Scrolling elsewhere in the app passes through and never switches the item.
  #expect(
    !app.handleStatusScroll(
      deltaY: -1, precise: false, phase: .none, momentum: false, timestamp: 2,
      screenPoint: .init(x: point.x - 600, y: point.y - 400)))
  #expect(slot.spokenSummary().hasPrefix("Memory 58 percent"))
  // Scrolling back up refreshes chrome to the previous readout immediately.
  #expect(
    app.handleStatusScroll(
      deltaY: 1, precise: false, phase: .none, momentum: false, timestamp: 5,
      screenPoint: point))
  slot.interruptCut()
  #expect(slot.spokenSummary().hasPrefix("CPU 23 percent"))
  #expect(button.toolTip?.contains("CPU details") == true)
  #expect(button.accessibilityLabel()?.contains("CPU 23 percent") == true)
  #expect(button.accessibilityHelp()?.contains("CPU details") == true)
  // In Separate/One the Intelligent handler never consumes scrolling.
  var separate = settings
  separate.layout = .separate
  let plainItems = StatusItemController(
    targets: [.init(module: .overview, button: button, readout: slot)], rotating: true)
  let plainApp = AppDelegate(
    statusItems: plainItems, popoverInteraction: PopoverInteraction(), settings: separate,
    clickTrace: MenuBarClickTrace(environment: [:]))
  defer { plainApp.popoverInteraction.stop() }
  #expect(
    !plainApp.handleStatusScroll(
      deltaY: -1, precise: false, phase: .none, momentum: false, timestamp: 3,
      screenPoint: point))
}

@Test @MainActor func intelligentIncreaseContrastUsesTheNamedLightDarkAndContrastTints() throws {
  for (name, dark) in [(NSAppearance.Name.aqua, false), (.darkAqua, true)] {
    let appearance = try #require(NSAppearance(named: name))
    let palette = MenuBarPalette.resolve(appearance)
    let normal = RotateSlotPalette.resolve(
      appearance: appearance, palette: palette, increaseContrast: false)
    let contrast = RotateSlotPalette.resolve(
      appearance: appearance, palette: palette, increaseContrast: true)
    #expect(
      normal.onColor(.midHigh)
        == SystemStyle.rotateOnMidHigh.color(dark: dark, increaseContrast: false))
    #expect(
      normal.onColor(.high) == SystemStyle.rotateOnHigh.color(dark: dark, increaseContrast: false))
    #expect(
      contrast.onColor(.midHigh)
        == SystemStyle.rotateOnMidHigh.color(dark: dark, increaseContrast: true))
    #expect(
      contrast.onColor(.high) == SystemStyle.rotateOnHigh.color(dark: dark, increaseContrast: true))
    #expect(
      contrast.waitingColor(.midHigh)
        == SystemStyle.rotateWaitingMidHigh.color(dark: dark, increaseContrast: true))
    #expect(
      contrast.waitingColor(.high)
        == SystemStyle.rotateWaitingHigh.color(dark: dark, increaseContrast: true))
    #expect(normal.onColor(.midHigh) != contrast.onColor(.midHigh))
    #expect(normal.waitingColor(.high) != contrast.waitingColor(.high))
    let view = faceView(.cpu, appearance: name) { item in
      item.value = "23%"
      item.progress = 23
    }
    view.bands = [.cpu: .midHigh]
    view.increaseContrastOverride = true
    let rep = try render(view, name: "intelligent-ic-\(dark ? "dark" : "light")")
    #expect(inkPixels(rep) > 20)
    // Every face in its banded (or unbanded) state under Increase Contrast.
    let banded: Set<Module> = [.cpu, .gpu, .memory, .disks, .sensors, .battery]
    for module in rotateReadouts().compactMap(\.module) {
      for band in banded.contains(module) ? [RotateBand.midHigh, .high] : [RotateBand.none] {
        let face = faceView(module, appearance: name)
        face.bands = [module: band]
        face.increaseContrastOverride = true
        let bandName = band == .high ? "high" : band == .midHigh ? "midhigh" : "none"
        let bandRep = try render(
          face,
          name: "intelligent-ic-\(bandName)-\(module.rawValue)-\(dark ? "dark" : "light")")
        #expect(inkPixels(bandRep) > 20, "\(module.title) \(bandName)")
      }
    }
  }
}

@Test @MainActor func intelligentFacesFillCompactAndTallMenuBarHeightsWithoutResizing() throws {
  for module in rotateReadouts().compactMap(\.module) {
    for appearance in [NSAppearance.Name.aqua, .darkAqua] {
      let label = appearance == .aqua ? "light" : "dark"
      let view = faceView(module, appearance: appearance)
      let width = view.preferredWidth
      for height in [22.0, 24.0, 37.0] {
        view.frame = .init(x: 0, y: 0, width: width, height: height)
        #expect(view.preferredWidth == width)
        let rep = try render(
          view,
          name: "intelligent-\(module.rawValue)-\(label)-height-\(Int(height))", scale: 2)
        #expect(rep.pixelsHigh == Int(height * 2))
        #expect(inkPixels(rep) > 10, "\(module.title) at \(height)")
      }
    }
  }
}

@MainActor private func multiClockReadouts() -> [MenuBarReadout] {
  var settings = Settings()
  settings.layout = .rotate
  settings.clockMenu.custom = true
  settings.clockMenu.entries = [
    ClockMenuEntry(
      name: "AAA", zone: "UTC", firstLine: "{name} {hour24}:{minute}", secondLine: "{zone}"),
    ClockMenuEntry(
      name: "BBB", zone: "UTC", firstLine: "{name}", secondLine: "{hour24}:{minute}:{second}"),
  ]
  var snapshot = Snapshot()
  snapshot.timestamp = Date(timeIntervalSince1970: 1_700_000_000)
  snapshot.uptime = 0
  snapshot.cpu = CPUReading(usage: 23, cores: [], load: [])
  snapshot.memory = MemoryReading(
    total: 100, active: 58, inactive: 0, wired: 0, compressed: 0, free: 42, speculative: 0,
    purgeable: 0, swapUsed: 0, swapTotal: 0, pressure: 1)
  let clocks = MenuBarReadout.makeAll(
    module: .clock, snapshot: snapshot, settings: settings, history: [],
    clockDate: snapshot.timestamp)
  let cpu = MenuBarReadout.make(
    module: .cpu, snapshot: snapshot, settings: settings, history: [])
  let memory = MenuBarReadout.make(
    module: .memory, snapshot: snapshot, settings: settings, history: [])
  return [cpu] + clocks + [memory]
}

@Test @MainActor func intelligentRotationAndScrollReachEveryCustomClockEntry() throws {
  let readouts = multiClockReadouts()
  #expect(readouts.filter { $0.module == .clock }.count == 2)
  let view = RotateSlotView()
  view.animatesCuts = false
  view.appearance = NSAppearance(named: .aqua)
  view.readouts = readouts
  view.tick(now: 0, clockOnly: false)
  view.frame = .init(x: 0, y: 0, width: view.preferredWidth, height: 24)
  #expect(view.spokenSummary().hasPrefix("CPU 23 percent, 1 of 4"))
  // Timed rotation reaches first clock, second clock, Memory, then wraps to CPU.
  view.tick(now: 4, clockOnly: false)
  view.interruptCut()
  let firstClockSummary = view.spokenSummary()
  #expect(firstClockSummary.hasPrefix("Time AAA"))
  #expect(firstClockSummary.contains("2 of 4"))
  let firstClockImage = try png(
    try render(view, name: "intelligent-clock-multi-AAA"))
  view.tick(now: 8, clockOnly: false)
  view.interruptCut()
  let secondClockSummary = view.spokenSummary()
  #expect(secondClockSummary.hasPrefix("Time BBB"))
  #expect(secondClockSummary.contains("3 of 4"))
  #expect(secondClockSummary != firstClockSummary)
  let secondClockImage = try png(
    try render(view, name: "intelligent-clock-multi-BBB"))
  #expect(secondClockImage != firstClockImage)
  view.tick(now: 12, clockOnly: false)
  view.interruptCut()
  #expect(view.spokenSummary().hasPrefix("Memory 58 percent, 4 of 4"))
  view.tick(now: 16, clockOnly: false)
  view.interruptCut()
  #expect(view.spokenSummary().hasPrefix("CPU 23 percent, 1 of 4"))

  // Scroll down from CPU visits both clocks, Memory, and wraps; scroll up walks back.
  view.hovered = true
  let down = [("Time AAA", 2), ("Time BBB", 3), ("Memory 58 percent", 4), ("CPU 23 percent", 1)]
  for (index, (prefix, position)) in down.enumerated() {
    #expect(
      view.handleScroll(
        deltaY: -1, precise: false, phase: .none, momentum: false,
        timestamp: Double(index + 1), now: Double(index + 20)))
    view.interruptCut()
    let summary = view.spokenSummary()
    #expect(summary.hasPrefix(prefix), "\(summary)")
    #expect(summary.contains("\(position) of 4"), "\(summary)")
  }
  let up = [("Memory 58 percent", 4), ("Time BBB", 3), ("Time AAA", 2), ("CPU 23 percent", 1)]
  for (index, (prefix, position)) in up.enumerated() {
    #expect(
      view.handleScroll(
        deltaY: 1, precise: false, phase: .none, momentum: false,
        timestamp: Double(index + 10), now: Double(index + 30)))
    view.interruptCut()
    let summary = view.spokenSummary()
    #expect(summary.hasPrefix(prefix), "\(summary)")
    #expect(summary.contains("\(position) of 4"), "\(summary)")
  }
}

@Test @MainActor func intelligentSensorFaceRendersAt8x() throws {
  let view = faceView(.sensors)
  let rep = try render(view, name: "intelligent-sensor-temperature-8x", scale: 8)
  #expect(rep.pixelsWide == Int(ceil(view.bounds.width * 8)))
  #expect(rep.pixelsHigh == 192)
  #expect(inkPixels(rep) > 200)
}

@Test @MainActor func intelligentFacesRenderOnTheSharedGridWithMeasuredInk() throws {
  let readouts = rotateReadouts()
  let view = slotView(appearance: .aqua)
  let count = view.readouts.count
  view.frame = .init(x: 0, y: 0, width: view.preferredWidth, height: 24)
  let faceX = CGFloat(RotateSlotMetrics.railReserve)
  let faceWidth =
    view.preferredWidth - faceX - CGFloat(RotateSlotMetrics.trailingPadding)
  let faceRect = NSRect(x: faceX, y: 0, width: faceWidth, height: 24)
  var topInk: [Module: NSRect] = [:]
  var bottomInk: [Module: NSRect] = [:]
  var trailingInk: [Module: NSRect] = [:]
  for cut in 0..<count {
    if cut > 0 {
      view.tick(now: Double(cut) * RotateAdvancer.dwell, clockOnly: false)
      view.interruptCut()
    }
    let module = try #require(readouts[cut].module)
    if module == .battery { continue }
    let geometry = try #require(view.currentFaceGeometry)
    let contentMaxX = geometry.contentMaxX
    let contentWidth = contentMaxX - geometry.contentOriginX
    let topRect = NSRect(
      x: geometry.contentOriginX, y: 12, width: contentWidth, height: 12)
    let bottomRect = NSRect(
      x: geometry.contentOriginX, y: 0, width: contentWidth, height: 12)
    let rep = try render(view, name: "intelligent-grid-\(module.rawValue)")
    let top = try #require(inkBounds(rep, in: topRect), "\(module.title) top label ink")
    let bottom = try #require(inkBounds(rep, in: bottomRect), "\(module.title) bottom value ink")
    // Every text row starts at the shared content origin and stays inside this face's
    // reserved template width.
    #expect(top.minX >= geometry.contentOriginX - 0.25)
    #expect(top.minX <= geometry.contentOriginX + 2.5, "\(module.title) top left \(top.minX)")
    #expect(bottom.minX >= geometry.contentOriginX - 0.25)
    #expect(
      bottom.minX <= geometry.contentOriginX + 2.5, "\(module.title) bottom left \(bottom.minX)")
    #expect(top.maxX <= contentMaxX + 0.5, "\(module.title) top collides trailing")
    #expect(bottom.maxX <= contentMaxX + 0.5, "\(module.title) bottom collides trailing")
    topInk[module] = top
    bottomInk[module] = bottom
    if let box = geometry.trailingBox {
      // The trailing visual starts exactly one tight gap after this face's reserved
      // template width, never at the global right edge.
      #expect(abs(box.minX - (contentMaxX + RotateSlotView.trailingGap)) <= 0.001)
      #expect(box.width == view.trailingVisualWidth(for: readouts[cut]))
      #expect(box.maxX <= faceRect.maxX + 0.5, "\(module.title) trailing overruns face")
      let trailing = try #require(
        inkBounds(rep, in: box.insetBy(dx: -1, dy: 0)),
        "\(module.title) trailing ink")
      trailingInk[module] = trailing
      #expect(abs(trailing.minX - box.minX) <= 1.5, "\(module.title) trailing left")
      #expect(trailing.maxX <= box.maxX + 1.5, "\(module.title) trailing right")
      #expect(
        trailing.minX >= max(top.maxX, bottom.maxX) - 0.5,
        "\(module.title) trailing overlaps text")
      if module != .network {
        #expect(
          box.maxX < faceRect.maxX - 5,
          "\(module.title) trailing is pinned to the far right: \(box) in \(faceRect)")
      }
    } else {
      let afterContent = NSRect(
        x: contentMaxX + 1, y: 0,
        width: max(0, faceRect.maxX - contentMaxX - 1), height: 24)
      #expect(
        inkCount(rep, in: afterContent) == 0,
        "\(module.title) reserves no trailing visual but draws after its content")
    }
  }
  // Measured 9 pt label tops match across faces at the shared label baseline.
  let standardLabels: [Module] = [.cpu, .gpu, .memory, .disks, .sensors, .clock, .weather]
  let labelTops = standardLabels.compactMap { topInk[$0]?.maxY }
  #expect(labelTops.count == standardLabels.count)
  #expect(
    (labelTops.max() ?? 0) - (labelTops.min() ?? 0) <= 0.75,
    "9 pt label ink tops: \(labelTops)")
  // Measured standard-font numeric values share the same bottom baseline and cap top.
  let valueBottoms = standardLabels.compactMap { bottomInk[$0]?.minY }
  let valueTops = standardLabels.compactMap { bottomInk[$0]?.maxY }
  #expect(
    (valueBottoms.max() ?? 0) - (valueBottoms.min() ?? 0) <= 1.25,
    "value bottom edges: \(valueBottoms)")
  #expect(
    (valueTops.max() ?? 0) - (valueTops.min() ?? 0) <= 0.75, "value top edges: \(valueTops)")
  // Network's two rate rows share the same top/bottom row-centre pitch as text faces.
  if let netTop = topInk[.network], let netBottom = bottomInk[.network] {
    #expect(abs((netTop.midY - netBottom.midY) - 12) <= 0.75)
    #expect(abs((netTop.minY - netBottom.minY) - 12) <= 0.75)
    #expect(netTop.minY >= 0 && netBottom.minY >= 0)
  } else {
    Issue.record("network rows missing")
  }
  // Non-Network trailing visuals hug their own content; only Network may reach the global
  // right edge. Seven faces draw a trailing visual in the all-nine fixture.
  #expect(trailingInk.count == 7)
  #expect(trailingInk[.network]?.maxX ?? 0 >= faceRect.maxX - 1.5)
}

@Test @MainActor func intelligentDescenderLabelsAndValuesStayUnclippedAtEveryHeight() throws {
  let cases: [(Module, String, String, NSFont, NSFont)] = [
    (
      .weather, "Partly cloudy", "-12°F", .systemFont(ofSize: 9),
      .monospacedDigitSystemFont(
        ofSize: 11, weight: .regular)
    ),
    (
      .weather, "Thunderstorms", "104°F", .systemFont(ofSize: 9),
      .monospacedDigitSystemFont(
        ofSize: 11, weight: .regular)
    ),
    (
      .sensors, "FAN", "1200 rpm", .systemFont(ofSize: 9),
      .monospacedDigitSystemFont(
        ofSize: 11, weight: .regular)
    ),
    (
      .sensors, "FAN", "9999 RPM", .systemFont(ofSize: 9),
      .monospacedDigitSystemFont(
        ofSize: 11, weight: .regular)
    ),
  ]
  for height in [22.0, 24.0, 37.0] {
    let barHeight = CGFloat(height)
    for (module, label, value, labelFont, valueFont) in cases {
      let view = faceView(module) { item in
        item.label = label
        item.value = value
        item.progress = nil
        item.isTemperatureSensor = false
        if module == .sensors { item.sensorKind = .fan }
        item.historyMaximum = nil
        item.values = []
      }
      view.frame = .init(x: 0, y: 0, width: view.preferredWidth, height: barHeight)
      let geometry = try #require(view.currentFaceGeometry)
      let contentMaxX = geometry.contentMaxX
      let contentWidth = contentMaxX - geometry.contentOriginX
      let topRect = NSRect(
        x: geometry.contentOriginX, y: barHeight / 2, width: contentWidth,
        height: barHeight / 2)
      let bottomRect = NSRect(
        x: geometry.contentOriginX, y: 0, width: contentWidth, height: barHeight / 2)
      let rep = try render(
        view, name: "intelligent-descender-\(module.rawValue)-\(Int(height))", scale: 4)
      let top = try #require(inkBounds(rep, in: topRect), "\(module) label at \(height)")
      let bottom = try #require(inkBounds(rep, in: bottomRect), "\(module) value at \(height)")
      #expect(top.minY >= 0 && top.maxY <= barHeight, "label clipped \(height) \(top)")
      #expect(bottom.minY >= 0 && bottom.maxY <= barHeight, "value clipped \(height) \(bottom)")
      #expect(top.maxX <= contentMaxX + 0.5 && bottom.maxX <= contentMaxX + 0.5)
      let labelReference = try textInkBounds(
        label, font: labelFont, origin: .init(x: 4, y: 10),
        canvas: .init(x: 0, y: 0, width: 120, height: 40))
      let valueReference: NSRect
      if module == .weather || module == .sensors {
        // Sensor/Weather compact values draw 11 pt digits plus an 8 pt unit on the same
        // baseline; compare the combined reference ink union rather than one full string.
        let parts = RotateSlotView.displayParts(value)
        let mainRect = try textInkBounds(
          parts.main, font: valueFont, origin: .init(x: 4, y: 10),
          canvas: .init(x: 0, y: 0, width: 160, height: 40))
        var union = mainRect
        if let unitText = parts.unit, !unitText.isEmpty {
          let unitFont = MenuBarTypography.forWeight(.regular).rotateValueUnitFont
          let mainWidth = (parts.main as NSString).size(withAttributes: [.font: valueFont]).width
          let unitOriginY = 10 - valueFont.descender + unitFont.descender
          let unitRect = try textInkBounds(
            unitText, font: unitFont,
            origin: .init(x: 4 + mainWidth + RotateSlotView.valueUnitGap, y: unitOriginY),
            canvas: .init(x: 0, y: 0, width: 160, height: 40))
          union = union.union(unitRect)
        }
        valueReference = union
      } else {
        valueReference = try textInkBounds(
          value, font: valueFont, origin: .init(x: 4, y: 10),
          canvas: .init(x: 0, y: 0, width: 120, height: 40))
      }
      #expect(
        abs(top.height - labelReference.height) <= 0.5,
        "\(module) label clipped at \(height): \(top.height) vs \(labelReference.height)")
      #expect(
        abs(bottom.height - valueReference.height) <= 0.75,
        "\(module) value clipped at \(height): \(bottom.height) vs \(valueReference.height)")
    }
  }
}

@Test(arguments: MenuBarWeight.allCases) @MainActor
func intelligentEveryFaceUsesTheSharedGridAtEveryHeightAndWeight(weight: MenuBarWeight) throws {
  let count = rotateReadouts().count
  for height in [22.0, 24.0, 37.0] {
    let view = RotateSlotView()
    view.weight = weight
    view.appearance = NSAppearance(named: .aqua)
    view.readouts = rotateReadouts()
    view.tick(now: 0, clockOnly: false)
    view.frame = .init(x: 0, y: 0, width: view.preferredWidth, height: height)
    let typography = view.typography
    let faceX = CGFloat(RotateSlotMetrics.railReserve)
    let faceWidth =
      view.preferredWidth - CGFloat(RotateSlotMetrics.railReserve)
      - CGFloat(RotateSlotMetrics.trailingPadding)
    let reservedWidths = view.readouts.map { view.reservedFaceWidth(for: $0) }
    #expect(faceWidth == max(RotateSlotView.minimumFaceWidth, reservedWidths.max() ?? 0))
    var expectedLabelCenterY: CGFloat?
    var expectedValueCenterY: CGFloat?
    for cut in 0..<count {
      if cut > 0 {
        view.tick(now: Double(cut) * RotateAdvancer.dwell, clockOnly: false)
        view.interruptCut()
      }
      let item = view.readouts[cut]
      if item.module == .battery { continue }
      let geometry = try #require(view.currentFaceGeometry)
      let layoutWidth = view.layoutContentWidth(for: item)
      #expect(abs(geometry.contentWidth - layoutWidth) < 0.001)
      if view.hasTrailingVisual(for: item) {
        #expect(abs(layoutWidth - view.contentReserveWidth(for: item)) < 0.001)
      } else {
        #expect(
          layoutWidth <= view.contentReserveWidth(for: item) + 0.001,
          "\(item.module!) actual layout exceeds reserved template")
      }
      if let expectedLabelCenterY, let expectedValueCenterY {
        #expect(geometry.labelCenterY == expectedLabelCenterY)
        #expect(geometry.valueCenterY == expectedValueCenterY)
      } else {
        expectedLabelCenterY = geometry.labelCenterY
        expectedValueCenterY = geometry.valueCenterY
      }
      let trailingWidth = view.trailingVisualWidth(for: item)
      let clusterWidth =
        RotateSlotView.leadingChromeWidth + geometry.contentWidth
        + (trailingWidth > 0 ? RotateSlotView.trailingGap + trailingWidth : 0)
      let expectedOriginX = faceX + floor((faceWidth - clusterWidth) / 2)
      #expect(geometry.iconBox.minX == expectedOriginX, "\(item.module!) cluster origin")
      #expect(geometry.iconBox.width == RotateSlotView.iconColumnWidth)
      #expect(
        geometry.contentOriginX
          == geometry.iconBox.minX + RotateSlotView.leadingChromeWidth)
      #expect(geometry.contentMaxX <= faceX + faceWidth + 0.5)
      #expect((geometry.trailingBox != nil) == view.hasTrailingVisual(for: item))
      if let box = geometry.trailingBox {
        #expect(box.minX == geometry.contentMaxX + RotateSlotView.trailingGap)
        #expect(box.width == trailingWidth)
        #expect(box.height == CGFloat(height))
        #expect(box.maxX <= faceX + faceWidth + 0.5)
      }
      let clusterRight =
        geometry.trailingBox?.maxX ?? geometry.contentMaxX
      let leftMargin = geometry.iconBox.minX - faceX
      let rightMargin = faceX + faceWidth - clusterRight
      #expect(leftMargin >= 0 && rightMargin >= 0, "\(item.module!) cluster margins")
      #expect(
        abs(leftMargin - rightMargin) <= 1.0,
        "\(item.module!) cluster not centered: left \(leftMargin), right \(rightMargin)")
      let barHeight = CGFloat(height)
      #expect(abs(geometry.labelCenterY - barHeight * 0.75) < 0.001)
      #expect(abs(geometry.valueCenterY - barHeight * 0.25) < 0.001)
      // Shared origin and baseline calculation for every face, including Network's
      // compact number/unit/arrow fonts on the same row centers.
      #expect(
        geometry.labelOriginY(for: typography.small)
          == RotateFaceGeometry.originY(centerY: geometry.labelCenterY, font: typography.small))
      #expect(
        geometry.valueOriginY(for: typography.fonts[.standard]!)
          == RotateFaceGeometry.originY(
            centerY: geometry.valueCenterY, font: typography.fonts[.standard]!))
      #expect(
        geometry.labelOriginY(for: typography.rotateNetworkNumberFont)
          == RotateFaceGeometry.originY(
            centerY: geometry.labelCenterY, font: typography.rotateNetworkNumberFont))
      #expect(
        geometry.valueOriginY(for: typography.rotateNetworkNumberFont)
          == RotateFaceGeometry.originY(
            centerY: geometry.valueCenterY, font: typography.rotateNetworkNumberFont))
      let numberOrigin = geometry.valueOriginY(for: typography.rotateNetworkNumberFont)
      let unitOrigin = RotateFaceGeometry.unitOriginY(
        numberOriginY: numberOrigin, numberFont: typography.rotateNetworkNumberFont,
        unitFont: typography.rotateNetworkUnitFont)
      #expect(
        abs(
          (numberOrigin - typography.rotateNetworkNumberFont.descender)
            - (unitOrigin - typography.rotateNetworkUnitFont.descender)) < 0.001)
      // The label line box fits inside the bar at every supported height; the number
      // line box stays within the bar's top edge and its descender ink stays on-screen.
      let labelLine = RotateFaceGeometry.lineHeight(for: typography.small)
      let valueLine = RotateFaceGeometry.lineHeight(for: typography.fonts[.standard]!)
      #expect(geometry.labelOriginY(for: typography.small) >= 0)
      #expect(geometry.labelOriginY(for: typography.small) + labelLine <= barHeight + 0.001)
      #expect(
        geometry.valueOriginY(for: typography.fonts[.standard]!) + valueLine <= barHeight + 0.001)
      let networkLine = RotateFaceGeometry.lineHeight(for: typography.rotateNetworkNumberFont)
      #expect(
        geometry.valueOriginY(for: typography.rotateNetworkNumberFont) + networkLine
          <= barHeight + 0.001)
    }
  }
}

@Test @MainActor func intelligentTemplatesFitWidestTextInTheSharedContentColumn() throws {
  let view = slotView(appearance: .aqua)
  let items = view.readouts
  let small = view.typography.small
  let value = view.typography.fonts[.standard]!
  let unit = view.typography.rotateValueUnitFont
  func width(_ string: String, _ font: NSFont) -> CGFloat {
    ceil(view.size(string, font: font).width)
  }
  func compactWidth(_ string: String) -> CGFloat {
    let parts = RotateSlotView.displayParts(string)
    var total = view.size(parts.main, font: value).width
    if let unitText = parts.unit, !unitText.isEmpty {
      total += RotateSlotView.valueUnitGap + view.size(unitText, font: unit).width
    }
    return ceil(total)
  }
  let weather = try #require(items.first { $0.module == .weather })
  let weatherReserve = view.contentReserveWidth(for: weather)
  for label in RotateSlotView.weatherLabelTemplates {
    #expect(width(label, small) <= weatherReserve, "\(label)")
  }
  for template in ["100°F", "-12°F", "18°C", "18°"] {
    #expect(compactWidth(template) <= weatherReserve, "\(template)")
  }
  let sensors = try #require(items.first { $0.module == .sensors })
  let sensorReserve = view.contentReserveWidth(for: sensors)
  for template in ["CPU", "GPU", "TEMP"] {
    #expect(width(template, small) <= sensorReserve, "\(template)")
  }
  // The default fixture is an available temperature sensor (`CPU` / `52°`), so its
  // compact degree-only value and actual labels fit without SENSOR or fan widths.
  for template in ["257°", "-12°", "52°", "126°"] {
    #expect(compactWidth(template) <= sensorReserve, "\(template)")
  }
  #expect(width("SENSOR", small) > sensorReserve)
  #expect(compactWidth("9999 RPM") > sensorReserve)
  #expect(compactWidth("100°C") > sensorReserve)
  for module in [Module.cpu, .gpu, .memory, .disks] {
    let item = try #require(items.first { $0.module == module })
    #expect(
      width(module == .memory ? "MEM" : module == .disks ? "SSD" : "CPU", small)
        <= view.contentReserveWidth(for: item))
    #expect(width("100%", value) <= view.contentReserveWidth(for: item))
  }
  let clock = try #require(items.first { $0.module == .clock })
  #expect(width("00:00", value) <= view.contentReserveWidth(for: clock))
  #expect(width("WED", small) <= view.contentReserveWidth(for: clock))
  let network = try #require(items.first { $0.module == .network })
  let geometry = view.faceGeometry(for: network, in: .init(x: 0, y: 0, width: 200, height: 24))
  let columns = view.networkColumns(in: geometry)
  #expect(columns.fieldWidth == view.contentReserveWidth(for: network))
  #expect(columns.arrowX == geometry.contentOriginX)
  #expect(columns.unitStartX <= geometry.contentMaxX)
  #expect(
    columns.unitStartX + view.typography.rotateNetworkUnitWidth
      <= geometry.contentMaxX + 0.001)
  // The compact Network field must be narrower than the existing stacked rate template.
  #expect(
    columns.fieldWidth < ceil(view.typography.networkStackWidths[.standard]!),
    "network field \(columns.fieldWidth) vs old \(view.typography.networkStackWidths[.standard]!)")
}

@Test @MainActor func intelligentFacesDrawModuleIconsAndTrailingVisualsInTheGrid() throws {
  let readouts = rotateReadouts()
  let view = slotView(appearance: .aqua)
  let count = view.readouts.count
  view.frame = .init(x: 0, y: 0, width: view.preferredWidth, height: 24)
  let faceX = CGFloat(RotateSlotMetrics.railReserve)
  let faceWidth =
    view.preferredWidth - faceX - CGFloat(RotateSlotMetrics.trailingPadding)
  for cut in 0..<count {
    if cut > 0 {
      view.tick(now: Double(cut) * RotateAdvancer.dwell, clockOnly: false)
      view.interruptCut()
    }
    let item = readouts[cut]
    let module = try #require(item.module)
    let geometry = try #require(view.currentFaceGeometry)
    let rep = try render(view, name: "intelligent-icon-\(module.rawValue)-\(cut)")
    if module == .battery {
      let ink = inkCount(
        rep, in: .init(x: geometry.iconBox.minX, y: 0, width: faceWidth, height: 24))
      #expect(ink > 80, "Battery icon face ink")
      continue
    }
    #expect(inkCount(rep, in: geometry.iconBox) > 20, "\(module.title) icon column")
    let content = NSRect(
      x: geometry.contentOriginX, y: 0,
      width: geometry.contentMaxX - geometry.contentOriginX, height: 24)
    #expect(inkCount(rep, in: content) > 20, "\(module.title) text column")
    if let box = geometry.trailingBox {
      #expect(inkCount(rep, in: box) > 0, "\(module.title) trailing visual")
    } else {
      // Weather/custom clocks reserve no trailing column and draw nothing after content.
      #expect(
        inkCount(
          rep,
          in: .init(
            x: geometry.contentMaxX + 1, y: 0,
            width: max(0, faceX + faceWidth - geometry.contentMaxX - 1), height: 24)) == 0,
        "\(module.title) draws after content without a trailing visual")
    }
  }
}

@Test @MainActor func intelligentBatteryFaceUsesHeightAndIsCentered() throws {
  let view = faceView(.battery)
  view.frame = .init(x: 0, y: 0, width: view.preferredWidth, height: 24)
  let rep = try render(view, name: "intelligent-battery-centered")
  let faceX = CGFloat(RotateSlotMetrics.railReserve)
  let faceWidth =
    view.preferredWidth - faceX - CGFloat(RotateSlotMetrics.trailingPadding)
  let bounds = try #require(
    inkBounds(rep, in: .init(x: faceX, y: 0, width: faceWidth, height: 24)))
  #expect(abs(bounds.midX - (faceX + faceWidth / 2)) <= 2)
  #expect(abs(bounds.midY - 12) <= 1.5)
  #expect(bounds.height >= 24 * 0.5)
}
