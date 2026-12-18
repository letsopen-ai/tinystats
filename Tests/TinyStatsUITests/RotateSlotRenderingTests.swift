import AppKit
import Testing

@testable import TinyStats
@testable import TinyStatsCore

@MainActor private func render(
  _ view: NSView, name: String, scale: CGFloat = 2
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
  if let path = ProcessInfo.processInfo.environment["TINYSTATS_ROTATE_SNAPSHOT_DIR"] {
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
  let warmRep = try render(warm, name: "intelligent-sensor-sparkline-warm")
  let flatRep = try render(flat, name: "intelligent-sensor-sparkline-zero")
  let unavailableRep = try render(unavailable, name: "intelligent-sensor-sparkline-unavailable")
  #expect(try png(warmRep) != png(flatRep))
  #expect(try png(warmRep) != png(unavailableRep))
  // Valid zeros remain data (no fake unavailable dash); an empty history stays honest.
  #expect(inkCount(warmRep, in: geometry.trailingBox) > 0)
  #expect(inkCount(flatRep, in: geometry.trailingBox) > 0)
  #expect(inkCount(unavailableRep, in: geometry.trailingBox) > 0)
  #expect(
    inkCount(flatRep, in: geometry.trailingBox)
      != inkCount(unavailableRep, in: geometry.trailingBox))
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
  let singleLine = faceView(.clock) { item in
    item.clock = ClockMenuContent(first: ClockMenuLine([.text("12:41")]), second: nil)
  }
  #expect(inkPixels(try render(singleLine, name: "intelligent-clock-single-line")) > 10)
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
  readouts[network].value = "↑ 999 MB/s"
  readouts[network].secondary = "↓ 1.0 KB/s"
  view.readouts = readouts
  #expect(view.preferredWidth == width)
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

@Test(arguments: MenuBarWeight.allCases) @MainActor
func intelligentEveryFaceUsesTheSharedGridAtEveryHeightAndWeight(weight: MenuBarWeight) throws {
  let view = RotateSlotView()
  view.weight = weight
  view.appearance = NSAppearance(named: .aqua)
  view.readouts = rotateReadouts()
  view.tick(now: 0, clockOnly: false)
  let count = view.readouts.count
  for height in [22.0, 24.0, 37.0] {
    view.frame = .init(x: 0, y: 0, width: view.preferredWidth, height: height)
    let typography = view.typography
    let faceX = CGFloat(RotateSlotMetrics.railReserve)
    let faceWidth =
      view.preferredWidth - CGFloat(RotateSlotMetrics.railReserve)
      - CGFloat(RotateSlotMetrics.trailingPadding)
    var expected: RotateFaceGeometry?
    for cut in 0..<count {
      if cut > 0 {
        view.tick(now: Double(cut) * RotateAdvancer.dwell, clockOnly: false)
        view.interruptCut()
      }
      let geometry = try #require(view.currentFaceGeometry)
      if let expected {
        #expect(geometry == expected)
      } else {
        expected = geometry
      }
      #expect(geometry.iconBox.minX == faceX)
      #expect(geometry.iconBox.width == 18)
      #expect(
        geometry.contentOriginX
          == faceX + RotateSlotView.iconColumnWidth + RotateSlotView.iconGap)
      #expect(geometry.trailingBox.width == 18)
      #expect(geometry.trailingRightEdge == faceX + faceWidth)
      let barHeight = CGFloat(height)
      #expect(abs(geometry.labelCenterY - barHeight * 0.75) < 0.001)
      #expect(abs(geometry.valueCenterY - barHeight * 0.25) < 0.001)
      // Shared origin and baseline calculation for every face, including Network's
      // smaller rate font on the same row centers.
      #expect(
        geometry.labelOriginY(for: typography.small)
          == RotateFaceGeometry.originY(centerY: geometry.labelCenterY, font: typography.small))
      #expect(
        geometry.valueOriginY(for: typography.fonts[.standard]!)
          == RotateFaceGeometry.originY(
            centerY: geometry.valueCenterY, font: typography.fonts[.standard]!))
      #expect(
        geometry.labelOriginY(for: typography.networkFonts[.standard]!)
          == RotateFaceGeometry.originY(
            centerY: geometry.labelCenterY, font: typography.networkFonts[.standard]!))
      #expect(
        geometry.valueOriginY(for: typography.networkFonts[.standard]!)
          == RotateFaceGeometry.originY(
            centerY: geometry.valueCenterY, font: typography.networkFonts[.standard]!))
      // The label line box fits inside the bar at every supported height; the value
      // line box stays within the bar's top edge and its descender ink stays on-screen.
      let labelLine = RotateFaceGeometry.lineHeight(for: typography.small)
      let valueLine = RotateFaceGeometry.lineHeight(for: typography.fonts[.standard]!)
      #expect(geometry.labelOriginY(for: typography.small) >= 0)
      #expect(geometry.labelOriginY(for: typography.small) + labelLine <= barHeight + 0.001)
      #expect(
        geometry.valueOriginY(for: typography.fonts[.standard]!) + valueLine <= barHeight + 0.001)
      let networkLine = RotateFaceGeometry.lineHeight(for: typography.networkFonts[.standard]!)
      #expect(
        geometry.valueOriginY(for: typography.networkFonts[.standard]!) + networkLine
          <= barHeight + 0.001)
    }
  }
}

@Test @MainActor func intelligentTemplatesFitWidestTextInTheSharedContentColumn() throws {
  let view = slotView(appearance: .aqua)
  let faceWidth =
    view.preferredWidth - CGFloat(RotateSlotMetrics.railReserve)
    - CGFloat(RotateSlotMetrics.trailingPadding)
  let contentWidth = faceWidth - RotateSlotView.gridChromeWidth
  let small = view.typography.small
  let value = view.typography.fonts[.standard]!
  func width(_ string: String, _ font: NSFont) -> CGFloat {
    ceil(view.size(string, font: font).width)
  }
  for label in RotateSlotView.weatherLabelTemplates {
    #expect(width(label, small) <= contentWidth, "\(label)")
  }
  for template in ["CPU", "GPU", "MEM", "SSD", "SENSOR", "WED", "TinyStats"] {
    #expect(width(template, small) <= contentWidth, "\(template)")
  }
  for template in ["100%", "100°C", "9999 RPM", "100°F", "-12°F", "00:00", "—"] {
    #expect(width(template, value) <= contentWidth, "\(template)")
  }
  #expect(ceil(view.typography.networkStackWidths[.standard]!) <= contentWidth)
}

@Test @MainActor func intelligentFacesDrawModuleIconsAndTrailingVisualsInTheGrid() throws {
  let readouts = rotateReadouts()
  let view = slotView(appearance: .aqua)
  let count = view.readouts.count
  view.frame = .init(x: 0, y: 0, width: view.preferredWidth, height: 24)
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
        rep,
        in: .init(
          x: geometry.iconBox.minX, y: 0,
          width: geometry.trailingRightEdge - geometry.iconBox.minX, height: 24))
      #expect(ink > 80, "Battery icon face ink")
      continue
    }
    #expect(inkCount(rep, in: geometry.iconBox) > 20, "\(module.title) icon column")
    let content = NSRect(
      x: geometry.contentOriginX, y: 0,
      width: geometry.trailingBox.minX - RotateSlotView.trailingGap - geometry.contentOriginX,
      height: 24)
    #expect(inkCount(rep, in: content) > 20, "\(module.title) text column")
    let trailing = inkCount(rep, in: geometry.trailingBox)
    if module == .weather {
      // Weather keeps the reserved trailing column honest and empty.
      #expect(trailing == 0, "Weather trailing column")
    } else {
      #expect(trailing > 0, "\(module.title) trailing visual")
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
