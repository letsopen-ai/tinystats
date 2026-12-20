import AppKit
import QuartzCore
import TinyStatsCore

/// Band colours for the Intelligent slot, resolved in the status item's appearance.
/// Status-item graphics stay monochrome except these approved semantic-state colours:
/// data marks and numeric values take the full mid-high/high tones and waiting dots take
/// the muted tan/rose, with Increase Contrast variants. Every value is a named constant
/// in `SystemStyle` (`rotateOn…`, `rotateWaiting…`).
@MainActor struct RotateSlotPalette {
  let dark: Bool
  let increaseContrast: Bool
  let ink: NSColor

  static func resolve(
    appearance: NSAppearance, palette: MenuBarPalette, increaseContrast: Bool? = nil
  ) -> Self {
    let dark = SystemStyle.isDark(appearance)
    return Self(
      dark: dark,
      increaseContrast: increaseContrast
        ?? NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast,
      ink: palette.text)
  }

  /// Data marks and numeric values: ink at low/mid/unbanded, full orange at mid-high,
  /// full red at high.
  func onColor(_ band: RotateBand) -> NSColor {
    switch band {
    case .midHigh: SystemStyle.rotateOnMidHigh.color(dark: dark, increaseContrast: increaseContrast)
    case .high: SystemStyle.rotateOnHigh.color(dark: dark, increaseContrast: increaseContrast)
    case .none: ink
    }
  }

  /// A waiting dot's muted tan or rose.
  func waitingColor(_ band: RotateBand) -> NSColor {
    switch band {
    case .midHigh:
      SystemStyle.rotateWaitingMidHigh.color(dark: dark, increaseContrast: increaseContrast)
    case .high:
      SystemStyle.rotateWaitingHigh.color(dark: dark, increaseContrast: increaseContrast)
    case .none: ink
    }
  }

  /// Fill and opacity for a plan colour token: grey dots fade with rotation distance,
  /// elevated dots draw their muted tint at 100%.
  func dotFill(_ color: RotateMarkColor) -> (fill: NSColor, alpha: Double) {
    switch color {
    case .ink(let alpha): (ink, alpha)
    case .waiting(let band): (waitingColor(band), 1)
    }
  }
}

/// Shared geometry for every Intelligent text face: one leading icon column and one
/// left-aligned two-line text column at a single x origin, plus an optional per-face
/// trailing data-visual column placed immediately after that face's reserved content
/// template width. Every face and height uses the same row centers and baseline
/// calculation; faces that draw no trailing visual reserve no trailing gap or width.
struct RotateFaceGeometry: Equatable {
  let iconBox: NSRect
  let contentOriginX: CGFloat
  /// Layout content width for this face: the reserved template for trailing-visual faces,
  /// or the actual current label/value width for no-trailing faces (Weather/custom clocks/
  /// Overview) so those visible clusters can center without resizing the fixed slot.
  let contentWidth: CGFloat
  /// Tight trailing data-visual box immediately after the reserved content block, or nil
  /// for faces without a trailing visual (Weather, custom clocks, Overview, Battery).
  let trailingBox: NSRect?
  let labelCenterY: CGFloat
  let valueCenterY: CGFloat

  var contentMaxX: CGFloat { contentOriginX + contentWidth }
  var trailingRightEdge: CGFloat? { trailingBox?.maxX }

  static func lineHeight(for font: NSFont) -> CGFloat {
    ceil(font.ascender - font.descender + font.leading)
  }

  /// Origin y for text drawn with AppKit's lower-left line-box origin, centered on a
  /// shared row center. Shared by every face so labels and values share baselines.
  static func originY(centerY: CGFloat, font: NSFont) -> CGFloat {
    floor(centerY - lineHeight(for: font) / 2)
  }

  /// Baseline-aligned origin for a smaller unit beside a numeric value, preserving the
  /// larger number font's shared row origin.
  static func unitOriginY(
    numberOriginY: CGFloat, numberFont: NSFont, unitFont: NSFont
  ) -> CGFloat {
    numberOriginY - numberFont.descender + unitFont.descender
  }

  func labelOriginY(for font: NSFont) -> CGFloat {
    Self.originY(centerY: labelCenterY, font: font)
  }

  func valueOriginY(for font: NSFont) -> CGFloat {
    Self.originY(centerY: valueCenterY, font: font)
  }

  func rowRect(centerY: CGFloat, font: NSFont, width: CGFloat) -> NSRect {
    NSRect(
      x: contentOriginX, y: Self.originY(centerY: centerY, font: font), width: width,
      height: Self.lineHeight(for: font))
  }
}

/// Splits an existing formatted menu-bar rate (for example `↑ 512 B/s`,
/// `↓ 2.0 KB/s`, `↑ >999 EB/s` or `↑ —`) into its direction arrow, numeric field and
/// optional unit without changing the displayed text.
struct RotateNetworkRateParts: Equatable {
  let arrow: String?
  let number: String
  let unit: String?
}

/// Splits a formatted numeric value (for example `9999 RPM`, `52°`, `-12°F` or `6.8W`)
/// into its numeric portion and optional unit. Non-numeric and missing values pass
/// through unchanged with no unit.
struct RotateValueParts: Equatable {
  let number: String
  let unit: String?
}

/// Display split for compact values: a degree sign stays attached to the number at the
/// main value font (so `52°` does not look like `52 o`), leaving only a trailing `C`/`F`
/// or measurement unit for the smaller font.
struct RotateValueDisplayParts: Equatable {
  let main: String
  let unit: String?
}

/// Fixed column geometry for one Intelligent Network face. Both rate rows share the
/// arrow x, number right edge and unit start x.
struct RotateNetworkColumns: Equatable {
  let arrowX: CGFloat
  let numberRightEdge: CGFloat
  let unitStartX: CGFloat
  let fieldWidth: CGFloat
}

/// The Intelligent layout's single slot: a slim vertical position rail at the leading
/// edge and one full-height, purpose-built face for the current metric. The slot width
/// is reserved from every enabled readout's templates and never changes between readouts;
/// rotation advances only on the sampler ticks supplied through `tick`. A cut plays as a
/// bounded Core Animation over precomputed frames (no timer or display link) and falls
/// back to an instant redraw under Reduce Motion.
@MainActor final class RotateSlotView: MenuBarReadoutView {
  private var advancer = RotateAdvancer()
  /// Per-readout template widths are measured once per readouts/weight change, not on
  /// every cut frame (font measurement is comparatively expensive in immediate-mode cuts).
  private var contentReserveCache: [String: CGFloat] = [:]

  override var readouts: [MenuBarReadout] {
    didSet { contentReserveCache.removeAll(keepingCapacity: true) }
  }

  override var weight: MenuBarWeight {
    didSet { contentReserveCache.removeAll(keepingCapacity: true) }
  }
  private var scrollGate = RotateScrollGate()
  /// Bands per module, evaluated by the owner on each sampler tick.
  var bands: [Module: RotateBand] = [:] {
    didSet { if bands != oldValue { needsDisplay = true } }
  }
  /// True while the summary dropdown is open: rotation freezes and a running cut jumps
  /// to its end state.
  var popoverOpen = false {
    didSet {
      if popoverOpen { interruptCut() }
      if popoverOpen != oldValue { needsDisplay = true }
    }
  }
  var hovered = false
  /// Test-only switch to advance rotation/scroll state without precomputing cut frames;
  /// production always animates cuts (unless Reduce Motion is enabled).
  var animatesCuts = true
  /// Test-only override so Increase Contrast rendering can be snapshot without changing
  /// the host's system accessibility settings; production always reads the OS setting.
  var increaseContrastOverride: Bool? {
    didSet { if increaseContrastOverride != oldValue { needsDisplay = true } }
  }
  private var hoverTracking: NSTrackingArea?
  private var cutView: RotateCutFrameView?

  // MARK: - Rotation input

  private var order: [Module] { readouts.compactMap(\.module) }

  private var unavailable: Set<Module> {
    Set(readouts.filter { !$0.hasReading }.compactMap(\.module))
  }

  /// Index of the readout currently shown on screen. Duplicate modules (multiple
  /// configured custom clock entries) stay distinct through `currentIndex`.
  private var currentReadoutIndex: Int? {
    if let index = advancer.currentIndex, readouts.indices.contains(index),
      order.indices.contains(index), let current = advancer.current, order[index] == current
    {
      return index
    }
    if let showing = advancer.current,
      let index = readouts.firstIndex(where: { $0.module == showing })
    {
      return index
    }
    if let available = readouts.firstIndex(where: { $0.hasReading }) { return available }
    return readouts.indices.first
  }

  /// Module currently shown on screen (including a mid-dwell missing reading); falls
  /// back to the first available enabled readout, then the first enabled module.
  private var currentModule: Module? {
    currentItem?.module ?? order.first
  }

  /// The module a click, keyboard or VoiceOver activation targets. A hidden current
  /// module falls back to the first available enabled readout (or the first enabled
  /// module) and an unavailable current module falls back the same safe way.
  var routedModule: Module {
    if let index = currentReadoutIndex, readouts.indices.contains(index),
      readouts[index].hasReading, let module = readouts[index].module
    {
      return module
    }
    if let module = readouts.first(where: { $0.hasReading })?.module {
      return module
    }
    return currentItem?.module ?? order.first ?? .overview
  }

  private var currentItem: MenuBarReadout? {
    guard let index = currentReadoutIndex, readouts.indices.contains(index) else { return nil }
    return readouts[index]
  }

  private var availableReadoutIndices: [Int] {
    readouts.indices.filter { readouts[$0].hasReading }
  }

  /// One sampler tick. `clockOnly` deliveries refresh the Time text without advancing.
  func tick(now: Double, clockOnly: Bool) {
    guard !clockOnly else {
      needsDisplay = true
      return
    }
    let cut = advancer.tick(
      order: order, unavailable: unavailable, bands: bands, now: now,
      frozen: hovered || popoverOpen)
    guard let cut else {
      needsDisplay = true
      return
    }
    if !animatesCuts || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
      needsDisplay = true
    } else {
      playCut(cut, fromIndex: advancer.previousIndex, toIndex: advancer.currentIndex)
    }
  }

  /// Pointer-over scroll switches manually through every enabled available readout,
  /// including while anomalies exist (no anomaly preemption while hovered/frozen).
  /// Resets the dwell timer and returns whether the scroll changed the readout.
  @discardableResult func handleScroll(
    deltaY: Double, precise: Bool, phase: RotateScrollPhase, momentum: Bool,
    timestamp: Double, now: Double
  ) -> Bool {
    guard !popoverOpen else { return false }
    guard
      let direction = scrollGate.step(
        deltaY: deltaY, precise: precise, phase: phase, momentum: momentum, timestamp: timestamp)
    else { return false }
    let beforeModule = advancer.current
    let beforeIndex = advancer.currentIndex
    if let cut = advancer.manualStep(
      order: order, unavailable: unavailable, direction: direction, now: now)
    {
      if !animatesCuts || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
        needsDisplay = true
      } else {
        playCut(cut, fromIndex: advancer.previousIndex, toIndex: advancer.currentIndex)
      }
      return true
    }
    needsDisplay = true
    return advancer.current != beforeModule || advancer.currentIndex != beforeIndex
  }

  /// Resets rotation, scroll accumulation and any running cut when entering or leaving
  /// Intelligent.
  func resetRotation() {
    advancer.reset()
    scrollGate.reset()
    interruptCut()
    needsDisplay = true
  }

  // MARK: - Hover pause

  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    if let hoverTracking { removeTrackingArea(hoverTracking) }
    let tracking = NSTrackingArea(
      rect: .zero, options: [.inVisibleRect, .activeAlways, .mouseEnteredAndExited], owner: self)
    addTrackingArea(tracking)
    hoverTracking = tracking
  }

  override func mouseEntered(with event: NSEvent) { hovered = true }
  override func mouseExited(with event: NSEvent) { hovered = false }

  // MARK: - Geometry

  /// Full-height face column sized from reserved per-module templates, not current
  /// values, so the item width stays fixed across readouts and changing readings. Each
  /// face keeps the shared leading icon/text grid and places its optional trailing visual
  /// immediately after its own reserved content template; faces with no trailing visual
  /// reserve no trailing gap or width. A custom clock's own content can still widen the
  /// reserved column.
  static let minimumFaceWidth: CGFloat = 44
  static let iconColumnWidth: CGFloat = 18
  static let iconSize: CGFloat = 17
  static let iconGap: CGFloat = 4
  static let leadingChromeWidth: CGFloat = iconColumnWidth + iconGap
  static let trailingColumnWidth: CGFloat = 15
  static let historyChartWidth: CGFloat = 21
  static let historyChartHeight: CGFloat = 12
  static let trailingGap: CGFloat = 2
  static let networkArrowGap: CGFloat = 1
  static let networkNumberUnitGap: CGFloat = 1
  static let valueUnitGap: CGFloat = 1
  static let batteryReserveWidth: CGFloat = 48

  static func faceGeometry(
    in rect: NSRect, contentWidth: CGFloat, trailingWidth: CGFloat
  ) -> RotateFaceGeometry {
    // Center each face's compact cluster inside the fixed face area, keeping the rail
    // fixed. The floor keeps the cluster origin on a whole point for crisp 1×/2×/3× text;
    // the two margins then differ by at most one point.
    let hasTrailing = trailingWidth > 0
    let clusterWidth =
      leadingChromeWidth + contentWidth + (hasTrailing ? trailingGap + trailingWidth : 0)
    let clusterOriginX = rect.minX + floor((rect.width - clusterWidth) / 2)
    let contentOriginX = clusterOriginX + leadingChromeWidth
    let trailingBox: NSRect? =
      hasTrailing
      ? .init(
        x: contentOriginX + contentWidth + trailingGap, y: rect.minY,
        width: trailingWidth, height: rect.height)
      : nil
    return RotateFaceGeometry(
      iconBox: .init(
        x: clusterOriginX, y: rect.minY, width: iconColumnWidth, height: rect.height),
      contentOriginX: contentOriginX,
      contentWidth: contentWidth,
      trailingBox: trailingBox,
      labelCenterY: rect.minY + rect.height * 0.75,
      valueCenterY: rect.minY + rect.height * 0.25)
  }

  private var faceColumnWidth: CGFloat {
    max(Self.minimumFaceWidth, ceil(readouts.map(reservedFaceWidth(for:)).max() ?? 0))
  }

  override var preferredWidth: CGFloat {
    var total = 2 * sidePadding
    if paused { total += 12 }
    return total + CGFloat(RotateSlotMetrics.railReserve) + faceColumnWidth
      + CGFloat(RotateSlotMetrics.trailingPadding)
  }

  private var leadingX: CGFloat { sidePadding + (paused ? 12 : 0) }

  private var increaseContrast: Bool {
    increaseContrastOverride ?? NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
  }

  private func faceRect(in bounds: NSRect) -> NSRect {
    .init(
      x: leadingX + CGFloat(RotateSlotMetrics.railReserve), y: bounds.minY,
      width: faceColumnWidth, height: bounds.height)
  }

  /// Geometry of the face currently on screen (used by alignment regression tests).
  var currentFaceGeometry: RotateFaceGeometry? {
    guard let index = currentReadoutIndex, readouts.indices.contains(index) else { return nil }
    return faceGeometry(for: readouts[index], in: faceRect(in: bounds))
  }

  private var faceValueFont: NSFont { typography.fonts[.standard]! }
  private var faceNetworkFont: NSFont { typography.networkFonts[.standard]! }
  private var faceNetworkNumberFont: NSFont { typography.rotateNetworkNumberFont }
  private var faceNetworkUnitFont: NSFont { typography.rotateNetworkUnitFont }
  private var faceNetworkArrowFont: NSFont { typography.rotateNetworkArrowFont }
  private var faceValueUnitFont: NSFont { typography.rotateValueUnitFont }
  private var faceSmallFont: NSFont { typography.small }
  private var faceClockFont: NSFont { typography.fonts[.standard]! }
  private var faceBatteryFont: NSFont { typography.batteryCaptionFont }

  private var valueTemplateWidth: CGFloat {
    ceil(size("100%", font: faceValueFont).width)
  }

  /// Width of a compact numeric+unit value using the prominent numeric font and the
  /// smaller legible unit font, with a tight fixed gap.
  /// Splits a compact value for drawing/measurement: degree signs stay attached to the
  /// main number (`52°`, `18°`), while `C`/`F` or other units draw smaller on the same
  /// baseline.
  static func displayParts(_ raw: String) -> RotateValueDisplayParts {
    let parts = splitValue(raw)
    guard let unit = parts.unit, unit.hasPrefix("°") else {
      return RotateValueDisplayParts(main: parts.number, unit: parts.unit)
    }
    let suffix = String(unit.dropFirst())
    return RotateValueDisplayParts(
      main: parts.number + "°", unit: suffix.isEmpty ? nil : suffix)
  }

  private func compactValueWidth(_ value: String) -> CGFloat {
    let parts = Self.displayParts(value)
    var width = size(parts.main, font: faceValueFont).width
    if let unit = parts.unit, !unit.isEmpty {
      width += Self.valueUnitGap + size(unit, font: faceValueUnitFont).width
    }
    return width
  }

  private static func resolvedSensorKind(for item: MenuBarReadout) -> SensorReading.Kind? {
    if let kind = item.sensorKind { return kind }
    if item.isTemperatureSensor { return .temperature }
    switch item.label {
    case "FAN": return .fan
    case "PWR": return .power
    case "VOLT": return .voltage
    case "AMP", "CUR": return .current
    case "CPU", "GPU", "TEMP": return .temperature
    default: break
    }
    switch Self.splitValue(item.value).unit?.lowercased() {
    case "rpm": return .fan
    case "w": return .power
    case "v": return .voltage
    case "a": return .current
    case "°", "°c", "°f": return .temperature
    default: return nil
    }
  }

  /// Sensor reservation follows the selected kind: temperature faces use temperature
  /// templates, while fan/power/voltage/current faces reserve their own unit template.
  /// An unknown kind falls back to the widest known non-temperature template only.
  private func sensorValueTemplateWidth(for item: MenuBarReadout) -> CGFloat {
    let templates: [String]
    switch Self.resolvedSensorKind(for: item) {
    case .temperature:
      // SensorReading.formatted(compact:) prints digits + attached degree only
      // (`52°`, `126°`, `-12°`, up to 257°F / 125°C); reserve those actual compact
      // templates, not the wider C/F letter forms used by non-compact displays.
      templates = ["257°", "-12°"]
    case .fan:
      // Hardware.valid allows 0 <= rpm < 20000; compact fan output is lowercase `rpm`.
      templates = ["19999 rpm", "9999 RPM"]
    case .power:
      // Hardware.valid allows 0 <= W < 1500; compact output has one decimal.
      templates = ["1499.9 W", "1000 W", "6.8W"]
    case .voltage:
      templates = ["100.0 V", "59.9 V", "1.2V"]
    case .current:
      // Hardware.valid allows |A| < 300; reserve the signed extreme.
      templates = ["-300.0 A", "300.0 A", "2.4A"]
    case nil:
      templates = ["19999 rpm", "1499.9 W", "100.0 V", "-300.0 A"]
    }
    return templates.map { ceil(compactValueWidth($0)) }.max() ?? 0
  }

  private func sensorLabelTemplateWidth(for item: MenuBarReadout) -> CGFloat {
    var templates: [String]
    switch Self.resolvedSensorKind(for: item) {
    case .temperature:
      templates = ["CPU", "GPU", "TEMP"]
    case .fan:
      templates = ["FAN"]
    case .power:
      templates = ["PWR"]
    case .voltage:
      templates = ["VOLT"]
    case .current:
      templates = ["AMP", "CUR"]
    case nil:
      templates = ["CPU", "GPU", "TEMP", "FAN", "PWR", "VOLT", "AMP", "CUR", "SENSOR"]
    }
    // Availability never changes the reserve: missing readings use the same short kind
    // labels (`TEMP`/`FAN`/`PWR`/`VOLT`/`AMP`) and therefore never jump the slot width.
    return templates.map { ceil(size($0, font: faceSmallFont).width) }.max() ?? 0
  }

  private var networkFieldWidth: CGFloat {
    ceil(
      typography.rotateNetworkArrowWidth + Self.networkArrowGap
        + typography.rotateNetworkNumberWidth + Self.networkNumberUnitGap
        + typography.rotateNetworkUnitWidth)
  }

  /// Fixed columns shared by both Network rows: arrow at the content origin, number
  /// right-aligned in its reserved field, unit left-aligned in its own column after a
  /// small gap. Units are omitted for the missing `—` state.
  func networkColumns(in geometry: RotateFaceGeometry) -> RotateNetworkColumns {
    let arrowX = geometry.contentOriginX
    let numberRightEdge =
      arrowX + typography.rotateNetworkArrowWidth + Self.networkArrowGap
      + typography.rotateNetworkNumberWidth
    return RotateNetworkColumns(
      arrowX: arrowX, numberRightEdge: numberRightEdge,
      unitStartX: numberRightEdge + Self.networkNumberUnitGap, fieldWidth: networkFieldWidth)
  }

  private var weatherLabelWidth: CGFloat {
    Self.weatherLabelTemplates.map { ceil(size($0, font: faceSmallFont).width) }.max() ?? 0
  }

  private var weatherValueTemplateWidth: CGFloat {
    ["100°F", "-12°F"].map { ceil(compactValueWidth($0)) }.max() ?? 0
  }

  /// Every label the Weather readout can show: status labels plus each
  /// `WeatherPoint.condition` (mapped by `MenuBarReadout.make` to a few adjectives).
  static let weatherLabelTemplates = [
    "Off", "Set location", "Updating", "Unavailable", "Unknown", "Sunny", "Clear",
    "Mostly clear", "Partly cloudy", "Cloudy", "Foggy", "Thunderstorms", "Sleet", "Snowy",
    "Rainy",
  ]

  /// Splits an existing formatted rate string into arrow, number and unit. Preserves
  /// every displayed character and the existing decimal/binary formatting.
  static func splitNetworkRate(_ raw: String) -> RotateNetworkRateParts {
    var rest = raw.trimmingCharacters(in: .whitespaces)
    var arrow: String?
    if let first = rest.first, first == "↑" || first == "↓" {
      arrow = String(first)
      rest = String(rest.dropFirst()).trimmingCharacters(in: .whitespaces)
    }
    guard !rest.isEmpty, rest != "—" else {
      return RotateNetworkRateParts(arrow: arrow, number: rest, unit: nil)
    }
    if let space = rest.lastIndex(of: " ") {
      let number = String(rest[..<space])
      let unit = String(rest[rest.index(after: space)...])
      return RotateNetworkRateParts(
        arrow: arrow, number: number, unit: unit.isEmpty ? nil : unit)
    }
    return RotateNetworkRateParts(arrow: arrow, number: rest, unit: nil)
  }

  /// Splits a formatted numeric value such as `9999 RPM`, `52°` or `-12°F` into its
  /// numeric portion and optional unit; missing/non-numeric values pass through whole.
  static func splitValue(_ raw: String) -> RotateValueParts {
    guard !raw.isEmpty, raw != "—" else { return RotateValueParts(number: raw, unit: nil) }
    var index = raw.startIndex
    if raw[index] == "-" || raw[index] == "+" {
      index = raw.index(after: index)
    }
    var sawDigit = false
    while index < raw.endIndex, raw[index].isNumber || raw[index] == "." {
      if raw[index].isNumber { sawDigit = true }
      index = raw.index(after: index)
    }
    guard sawDigit else { return RotateValueParts(number: raw, unit: nil) }
    let number = String(raw[..<index])
    let unit = raw[index...].trimmingCharacters(in: .whitespaces)
    return RotateValueParts(number: number, unit: unit.isEmpty ? nil : unit)
  }

  private func contentReserveCacheKey(for item: MenuBarReadout) -> String {
    let clock = item.clock
    return [
      item.module?.rawValue ?? "none", clock?.first.text ?? "", clock?.second?.text ?? "",
      item.sensorKind?.rawValue ?? "", item.isTemperatureSensor ? "temperature" : "", item.label,
    ].joined(separator: "|")
  }

  /// Per-face worst-case template width, independent of the current reading.
  func contentReserveWidth(for item: MenuBarReadout) -> CGFloat {
    guard item.module != nil else { return 0 }
    let key = contentReserveCacheKey(for: item)
    if let cached = contentReserveCache[key] { return cached }
    let width = measureContentReserveWidth(for: item)
    contentReserveCache[key] = width
    return width
  }

  private func measureContentReserveWidth(for item: MenuBarReadout) -> CGFloat {
    guard let module = item.module else { return 0 }
    let value = valueTemplateWidth
    switch module {
    case .cpu, .gpu:
      let label = max(
        ceil(size("CPU", font: faceSmallFont).width),
        ceil(size("GPU", font: faceSmallFont).width))
      return max(label, value)
    case .memory:
      return max(ceil(size("MEM", font: faceSmallFont).width), value)
    case .disks:
      return max(ceil(size("SSD", font: faceSmallFont).width), value)
    case .battery:
      return 0
    case .network:
      return networkFieldWidth
    case .sensors:
      return max(sensorLabelTemplateWidth(for: item), sensorValueTemplateWidth(for: item))
    case .weather:
      return max(weatherLabelWidth, weatherValueTemplateWidth)
    case .clock:
      let defaultWidth = max(
        ceil(size("00:00", font: faceClockFont).width),
        ceil(size("WED", font: faceSmallFont).width))
      if let clock = item.clock {
        let content = max(
          clockWidth(clock.first, font: faceClockFont, stacked: true),
          clock.second.map { clockWidth($0, font: faceClockFont, stacked: true) } ?? 0)
        return max(defaultWidth, content)
      }
      return defaultWidth
    case .overview:
      return max(
        ceil(size("TinyStats", font: faceSmallFont).width),
        ceil(size("—", font: faceValueFont).width))
    }
  }

  /// Faces that draw a trailing data visual reserve its tight gap and column; Weather,
  /// custom clocks, Overview and Battery reserve none.
  func hasTrailingVisual(for item: MenuBarReadout) -> Bool {
    guard let module = item.module else { return false }
    switch module {
    case .cpu, .gpu, .memory, .disks, .network, .sensors: return true
    case .clock: return item.clock == nil
    case .weather, .overview, .battery: return false
    }
  }

  /// Trend-chart faces use a horizontal History-style chart well; ring, bar and dial
  /// faces keep the compact 15 pt column.
  func trailingVisualWidth(for item: MenuBarReadout) -> CGFloat {
    guard hasTrailingVisual(for: item), let module = item.module else { return 0 }
    switch module {
    case .cpu, .gpu, .network, .sensors: return Self.historyChartWidth
    default: return Self.trailingColumnWidth
    }
  }

  /// Layout content width used to center and place a face. Trailing-visual faces stay on
  /// their reserved template so digits never jiggle; no-trailing faces (Weather, custom
  /// clocks, Overview) center their actual visible label/value cluster instead.
  func layoutContentWidth(for item: MenuBarReadout) -> CGFloat {
    guard !hasTrailingVisual(for: item), let module = item.module else {
      return contentReserveWidth(for: item)
    }
    switch module {
    case .weather:
      let label = ceil(size(item.label, font: faceSmallFont).width)
      return max(label, ceil(compactValueWidth(item.value)))
    case .clock:
      if let clock = item.clock {
        if let second = clock.second {
          return max(
            clockWidth(clock.first, font: faceNetworkFont, stacked: true),
            clockWidth(second, font: faceNetworkFont, stacked: true))
        }
        return clockWidth(clock.first, font: faceClockFont, stacked: true)
      }
      return contentReserveWidth(for: item)
    case .overview:
      let label = ceil(size(item.label, font: faceSmallFont).width)
      let value = ceil(size(item.value, font: faceValueFont).width)
      return max(label, value)
    default:
      return contentReserveWidth(for: item)
    }
  }

  func faceGeometry(for item: MenuBarReadout, in rect: NSRect) -> RotateFaceGeometry {
    Self.faceGeometry(
      in: rect, contentWidth: layoutContentWidth(for: item),
      trailingWidth: trailingVisualWidth(for: item))
  }

  func reservedFaceWidth(for item: MenuBarReadout) -> CGFloat {
    guard let module = item.module else { return Self.minimumFaceWidth }
    if module == .battery { return Self.batteryReserveWidth }
    let trailing = trailingVisualWidth(for: item)
    let trailingReserve = trailing > 0 ? Self.trailingGap + trailing : 0
    return ceil(Self.leadingChromeWidth + contentReserveWidth(for: item) + trailingReserve)
  }

  override var segments: [MenuBarClickRouter.Segment] {
    // One hit zone covers the whole slot: a click opens the displayed readout's details.
    [
      MenuBarClickRouter.Segment(
        module: routedModule, frame: .init(x: 0, y: 0, width: bounds.width, height: bounds.height))
    ]
  }

  override func module(at x: CGFloat) -> Module? { routedModule }

  // MARK: - Accessibility

  /// The item's accessibility label: the readout on screen with its label/value and
  /// rotation position, plus every elevated readout's band word, high first.
  func spokenSummary() -> String {
    guard let index = currentReadoutIndex, readouts.indices.contains(index) else {
      return "System overview"
    }
    let item = readouts[index]
    guard let module = item.module, module != .overview else { return "System overview" }
    let available = availableReadoutIndices
    let position = (available.firstIndex(of: index) ?? 0) + 1
    let value = Self.spokenValue(displayedValue(item))
    let title = Self.spokenTitle(for: item, allReadouts: readouts)
    var summary = "\(title) \(value), \(position) of \(max(1, available.count))"
    let elevated = available.filter {
      (bands[readouts[$0].module ?? .overview] ?? .none).isElevated
    }.sorted {
      let left = bands[readouts[$0].module ?? .overview] ?? .none
      let right = bands[readouts[$1].module ?? .overview] ?? .none
      if left != right { return left > right }
      return $0 < $1
    }
    if !elevated.isEmpty {
      let attention = elevated.map { index -> String in
        let item = readouts[index]
        let module = item.module ?? .overview
        let band = bands[module] ?? .none
        let words = Self.bandWords(module, band)
        return "\(module.title) \(words), \(Self.spokenValue(displayedValue(item)))"
      }.joined(separator: "; ")
      summary += ". Attention: \(attention)."
    }
    return summary
  }

  /// Multi-entry custom clocks share Module.clock; name each entry in the spoken
  /// summary so VoiceOver callers can distinguish every rotation turn.
  private static func spokenTitle(for item: MenuBarReadout, allReadouts: [MenuBarReadout])
    -> String
  {
    let module = item.module ?? .overview
    if module == .clock, allReadouts.filter({ $0.module == .clock }).count > 1,
      !item.label.isEmpty
    {
      return "Time \(item.label)"
    }
    return module.title
  }

  /// The value the Intelligent face shows (Battery ignores saved formats and speaks the
  /// percentage printed inside the enlarged icon).
  private func displayedValue(_ item: MenuBarReadout) -> String {
    switch item.module {
    case .battery:
      if item.batteryAbsent { return item.value }
      if let progress = item.progress, progress.isFinite, (0...100).contains(progress) {
        return Display.percent(progress)
      }
      return "—"
    case .network:
      return [item.value, item.secondary].compactMap { $0 }.joined(separator: " ")
    default:
      return item.value
    }
  }

  private static func spokenValue(_ value: String) -> String {
    value
      .replacingOccurrences(of: "%", with: " percent")
      .replacingOccurrences(of: "°", with: " degrees")
      .replacingOccurrences(of: "↑", with: "upload ")
      .replacingOccurrences(of: "↓", with: "download ")
  }

  private static func bandWords(_ module: Module, _ band: RotateBand) -> String {
    switch module {
    case .cpu, .gpu:
      band == .high ? "utilization high" : "utilization elevated"
    case .memory:
      band == .high ? "pressure Critical" : "pressure Warning"
    case .disks:
      band == .high ? "almost out of space" : "nearly full"
    case .sensors:
      band == .high ? "thermal state Critical" : "thermal state elevated"
    case .battery:
      band == .high ? "battery very low" : "battery low"
    default:
      band == .high ? "high" : "elevated"
    }
  }

  // MARK: - Drawing helpers

  private func snapPoint(_ point: NSPoint) -> NSPoint {
    guard let context = NSGraphicsContext.current?.cgContext else { return point }
    let device = context.convertToDeviceSpace(CGPoint(x: point.x, y: point.y))
    return context.convertToUserSpace(CGPoint(x: device.x.rounded(), y: device.y.rounded()))
  }

  private func snapRect(_ rect: NSRect) -> NSRect {
    guard let context = NSGraphicsContext.current?.cgContext else { return rect }
    var a = context.convertToDeviceSpace(CGPoint(x: rect.minX, y: rect.minY))
    var b = context.convertToDeviceSpace(CGPoint(x: rect.maxX, y: rect.maxY))
    a.x = a.x.rounded()
    a.y = a.y.rounded()
    b.x = b.x.rounded()
    b.y = b.y.rounded()
    let low = context.convertToUserSpace(a)
    let high = context.convertToUserSpace(b)
    return NSRect(
      x: low.x, y: low.y, width: max(0, high.x - low.x), height: max(0, high.y - low.y))
  }

  private func drawText(
    _ string: String, at origin: NSPoint, font: NSFont, color: NSColor, palette: MenuBarPalette
  ) {
    guard !string.isEmpty else { return }
    var attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
    if let shadow = palette.textShadow { attributes[.shadow] = shadow }
    (string as NSString).draw(at: origin, withAttributes: attributes)
  }

  private func drawCenteredText(
    _ string: String, in rect: NSRect, font: NSFont, color: NSColor, palette: MenuBarPalette
  ) {
    guard !string.isEmpty, rect.width > 0, rect.height > 0 else { return }
    let extent = size(string, font: font)
    drawText(
      string,
      at: .init(x: floor(rect.midX - extent.width / 2), y: floor(rect.midY - extent.height / 2)),
      font: font, color: color, palette: palette)
  }

  /// One shared two-line text block for every text face: both lines start at the exact
  /// same content x origin and use the shared label/value row centers and baselines.
  private func drawTwoLineText(
    top: String, bottom: String, topFont: NSFont, bottomFont: NSFont, topColor: NSColor,
    bottomColor: NSColor, geometry: RotateFaceGeometry, palette: MenuBarPalette
  ) {
    drawText(
      top, at: .init(x: geometry.contentOriginX, y: geometry.labelOriginY(for: topFont)),
      font: topFont, color: topColor, palette: palette)
    drawText(
      bottom, at: .init(x: geometry.contentOriginX, y: geometry.valueOriginY(for: bottomFont)),
      font: bottomFont, color: bottomColor, palette: palette)
  }

  private func drawFaceIcon(
    _ symbolName: String, in geometry: RotateFaceGeometry, color: NSColor
  ) {
    aspectFitSymbol(symbolName, in: geometry.iconBox, color: color, size: Self.iconSize)
  }

  private func fillRounded(_ rect: NSRect, radius: CGFloat, color: NSColor) {
    guard rect.width > 0, rect.height > 0 else { return }
    color.setFill()
    NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
  }

  private func drawDisc(_ center: NSPoint, diameter: Double, fill: NSColor, alpha: Double) {
    guard alpha > 0.003, diameter > 0 else { return }
    fill.withAlphaComponent(CGFloat(alpha)).setFill()
    NSBezierPath(
      ovalIn: .init(
        x: center.x - CGFloat(diameter / 2), y: center.y - CGFloat(diameter / 2),
        width: CGFloat(diameter), height: CGFloat(diameter))
    ).fill()
  }

  private func drawPauseMarker(palette: MenuBarPalette) {
    guard paused else { return }
    let font = typography.fonts[.standard]!
    let extent = size("Ⅱ", font: font)
    drawText(
      "Ⅱ", at: .init(x: sidePadding, y: floor(bounds.midY - extent.height / 2)), font: font,
      color: palette.text, palette: palette)
  }

  // MARK: - Rail

  private func railY(for dot: RotateDot, in bounds: NSRect, maxDistance: Int) -> CGFloat {
    let usableHalf = max(3, bounds.height / 2 - 2.5)
    let pitch = min(3.6, Double(usableHalf) / Double(max(1, maxDistance)))
    let offset = CGFloat(pitch * Double(dot.distance))
    return dot.row == .top ? bounds.midY + offset : bounds.midY - offset
  }

  private func drawRail(
    _ plan: RotateSlotPlan, in bounds: NSRect, leadingX: CGFloat, ink: RotateSlotPalette,
    alpha: Double = 1
  ) {
    guard !plan.dots.isEmpty else { return }
    let x = leadingX + CGFloat(RotateSlotMetrics.railCenterX)
    for row in [RotateDotRow.top, .bottom] {
      let dots = plan.dots.filter { $0.row == row }
      guard let maxDistance = dots.map(\.distance).max() else { continue }
      for dot in dots {
        let center = snapPoint(
          .init(x: x, y: railY(for: dot, in: bounds, maxDistance: maxDistance)))
        let (fill, dotAlpha) = ink.dotFill(dot.color)
        drawDisc(center, diameter: dot.diameter, fill: fill, alpha: dotAlpha * alpha)
      }
    }
  }

  // MARK: - Resting drawing

  override func draw(_ dirtyRect: NSRect) {
    // The cut animation's cover layer draws every mark; the view beneath stays empty so
    // the two never double up.
    guard cutView == nil else { return }
    let palette = MenuBarPalette.resolve(effectiveAppearance)
    let ink = RotateSlotPalette.resolve(
      appearance: effectiveAppearance, palette: palette, increaseContrast: increaseContrast)
    if paused { drawPauseMarker(palette: palette) }
    guard bounds.width > leadingX + CGFloat(RotateSlotMetrics.railReserve),
      bounds.height > 0,
      let index = currentReadoutIndex, readouts.indices.contains(index),
      let current = readouts[index].module
    else { return }
    let item = readouts[index]
    let plan = currentPlan(for: current, at: index)
    drawRail(plan, in: bounds, leadingX: leadingX, ink: ink)
    drawFace(
      item, in: faceRect(in: bounds), ink: ink, palette: palette, alpha: 1)
  }

  private func currentPlan(for current: Module, at index: Int? = nil) -> RotateSlotPlan {
    RotateSlotPlan.plan(
      order: order, unavailable: unavailable, current: current, bands: bands,
      increaseContrast: increaseContrast, currentIndex: index)
  }

  /// Draws one full-height face within `rect` (the reserved face column). `alpha` fades
  /// the whole face during a cut frame via the graphics context.
  private func drawFace(
    _ item: MenuBarReadout, in rect: NSRect, ink: RotateSlotPalette, palette: MenuBarPalette,
    alpha: Double
  ) {
    guard alpha > 0.003, rect.width > 0, rect.height > 0, let module = item.module else { return }
    guard let context = NSGraphicsContext.current?.cgContext else { return }
    context.saveGState()
    context.setAlpha(CGFloat(min(1, max(0, alpha))))
    defer { context.restoreGState() }
    let band = bands[module] ?? RotateBand.none
    let valueColor = ink.onColor(band)
    switch module {
    case .cpu, .gpu:
      drawComputeFace(
        item, module: module, in: rect, valueColor: valueColor, ink: ink, palette: palette)
    case .memory:
      drawMemoryFace(item, in: rect, valueColor: valueColor, ink: ink, palette: palette)
    case .disks:
      drawDiskFace(item, in: rect, valueColor: valueColor, ink: ink, palette: palette)
    case .battery:
      drawBatteryFace(item, in: rect, valueColor: valueColor, ink: ink, palette: palette)
    case .network:
      drawNetworkFace(item, in: rect, valueColor: valueColor, ink: ink, palette: palette)
    case .sensors:
      drawSensorFace(item, in: rect, valueColor: valueColor, ink: ink, palette: palette)
    case .clock:
      drawClockFace(item, in: rect, valueColor: valueColor, ink: ink, palette: palette)
    case .weather:
      drawWeatherFace(item, in: rect, valueColor: valueColor, ink: ink, palette: palette)
    case .overview:
      drawOverviewFace(item, in: rect, valueColor: valueColor, ink: ink, palette: palette)
    }
  }

  // MARK: - Faces

  private func sparkRect(in box: NSRect) -> NSRect {
    let height = min(Self.historyChartHeight, max(8, box.height - 8))
    return NSRect(
      x: box.minX, y: floor(box.midY - height / 2), width: box.width, height: height)
  }

  private func trailingSquareRect(in box: NSRect) -> NSRect {
    let side = min(box.width, max(8, box.height - 6))
    return NSRect(
      x: floor(box.midX - side / 2), y: floor(box.midY - side / 2), width: side, height: side)
  }

  /// Draws a value whose numeric portion uses the standard value font and whose unit
  /// (degree, RPM, W, V, A, …) uses the smaller compact unit font on the same baseline.
  private func drawLabelAndCompactValue(
    top: String, bottom: String, geometry: RotateFaceGeometry, topColor: NSColor,
    bottomColor: NSColor, palette: MenuBarPalette
  ) {
    drawText(
      top, at: .init(x: geometry.contentOriginX, y: geometry.labelOriginY(for: faceSmallFont)),
      font: faceSmallFont, color: topColor, palette: palette)
    let origin = NSPoint(
      x: geometry.contentOriginX, y: geometry.valueOriginY(for: faceValueFont))
    let parts = Self.displayParts(bottom)
    drawText(parts.main, at: origin, font: faceValueFont, color: bottomColor, palette: palette)
    if let unit = parts.unit, !unit.isEmpty {
      let mainWidth = size(parts.main, font: faceValueFont).width
      let unitOriginY = RotateFaceGeometry.unitOriginY(
        numberOriginY: origin.y, numberFont: faceValueFont, unitFont: faceValueUnitFont)
      drawText(
        unit, at: .init(x: origin.x + mainWidth + Self.valueUnitGap, y: unitOriginY),
        font: faceValueUnitFont, color: bottomColor, palette: palette)
    }
  }

  private func drawComputeFace(
    _ item: MenuBarReadout, module: Module, in rect: NSRect, valueColor: NSColor,
    ink: RotateSlotPalette, palette: MenuBarPalette
  ) {
    let geometry = faceGeometry(for: item, in: rect)
    drawFaceIcon(module.symbol, in: geometry, color: valueColor)
    drawTwoLineText(
      top: item.label, bottom: item.value, topFont: faceSmallFont, bottomFont: faceValueFont,
      topColor: ink.ink, bottomColor: valueColor, geometry: geometry, palette: palette)
    guard let box = geometry.trailingBox else { return }
    drawSparkline(
      item.values, in: sparkRect(in: box),
      domain: GraphDomain(values: item.values, fixedUpper: item.historyMaximum),
      color: valueColor, ink: ink, palette: palette, dashed: false,
      showUnavailable: true)
  }

  private func drawSparkline(
    _ values: [Double?], in rect: NSRect, domain: GraphDomain, color: NSColor,
    ink: RotateSlotPalette, palette: MenuBarPalette, dashed: Bool,
    showUnavailable: Bool = false, drawsTrack: Bool = true
  ) {
    guard rect.width > 0, rect.height > 0 else { return }
    // Mirror the standalone History + value chart: rounded tinted track at low alpha,
    // an optional signed-domain zero hairline, and the trend drawn edge-to-edge with the
    // shared history stroke/dash treatment.
    if drawsTrack {
      color.withAlphaComponent(ink.increaseContrast ? 0.20 : 0.12).setFill()
      NSBezierPath(roundedRect: rect, xRadius: 2, yRadius: 2).fill()
    }
    guard values.contains(where: { $0?.isFinite == true }) else {
      if showUnavailable {
        drawCenteredText(
          "—", in: rect, font: faceSmallFont, color: ink.ink.withAlphaComponent(0.65),
          palette: palette)
      }
      return
    }
    if domain.lower < 0, let zero = domain.fraction(0) {
      color.withAlphaComponent(ink.increaseContrast ? 0.55 : 0.35).setFill()
      NSRect(
        x: rect.minX, y: rect.minY + rect.height * CGFloat(zero), width: rect.width, height: 0.5
      )
      .fill()
    }
    drawHistory(values, in: rect, domain: domain, color: color, dashed: dashed)
  }

  private func drawMemoryFace(
    _ item: MenuBarReadout, in rect: NSRect, valueColor: NSColor, ink: RotateSlotPalette,
    palette: MenuBarPalette
  ) {
    let geometry = faceGeometry(for: item, in: rect)
    drawFaceIcon(Module.memory.symbol, in: geometry, color: valueColor)
    drawTwoLineText(
      top: item.label, bottom: item.value, topFont: faceSmallFont, bottomFont: faceValueFont,
      topColor: ink.ink, bottomColor: valueColor, geometry: geometry, palette: palette)
    guard let box = geometry.trailingBox else { return }
    drawRing(
      item.progress, in: trailingSquareRect(in: box), fill: valueColor, ink: ink.ink)
  }

  private func drawRing(_ progress: Double?, in rect: NSRect, fill: NSColor, ink: NSColor) {
    let center = NSPoint(x: rect.midX, y: rect.midY)
    let lineWidth = typography.ringStroke
    let radius = max(1, min(rect.width, rect.height) / 2 - lineWidth / 2)
    let track = NSBezierPath()
    track.appendArc(withCenter: center, radius: radius, startAngle: 0, endAngle: 360)
    ink.withAlphaComponent(0.18).setStroke()
    track.lineWidth = lineWidth
    track.stroke()
    guard let progress, progress.isFinite else { return }
    let fraction = min(1, max(0, progress / 100))
    guard fraction > 0 else { return }
    let arc = NSBezierPath()
    arc.appendArc(
      withCenter: center, radius: radius, startAngle: 90, endAngle: 90 - CGFloat(fraction) * 360,
      clockwise: true)
    fill.setStroke()
    arc.lineWidth = lineWidth
    arc.stroke()
  }

  private func drawDiskFace(
    _ item: MenuBarReadout, in rect: NSRect, valueColor: NSColor, ink: RotateSlotPalette,
    palette: MenuBarPalette
  ) {
    let geometry = faceGeometry(for: item, in: rect)
    drawFaceIcon(Module.disks.symbol, in: geometry, color: valueColor)
    drawTwoLineText(
      top: item.label, bottom: item.value, topFont: faceSmallFont, bottomFont: faceValueFont,
      topColor: ink.ink, bottomColor: valueColor, geometry: geometry, palette: palette)
    guard let box = geometry.trailingBox else { return }
    let height: CGFloat = 6
    let barRect = snapRect(
      .init(
        x: box.minX, y: floor(rect.midY - height / 2), width: box.width, height: height))
    drawCapacityBar(item.progress, in: barRect, fill: valueColor, ink: ink.ink, palette: palette)
  }

  private func drawCapacityBar(
    _ progress: Double?, in rect: NSRect, fill: NSColor, ink: NSColor, palette: MenuBarPalette
  ) {
    let radius = rect.height / 2
    let track = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
    ink.withAlphaComponent(0.16).setFill()
    track.fill()
    if let progress, progress.isFinite {
      let fraction = CGFloat(min(1, max(0, progress / 100)))
      if fraction > 0 {
        NSGraphicsContext.saveGraphicsState()
        track.addClip()
        fill.setFill()
        NSRect(
          x: rect.minX, y: rect.minY, width: rect.width * fraction, height: rect.height
        ).fill()
        NSGraphicsContext.restoreGraphicsState()
      }
    }
    palette.gaugeOutline.setStroke()
    let outline = NSBezierPath(
      roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: max(0, radius - 0.5),
      yRadius: max(0, radius - 0.5))
    outline.lineWidth = typography.outlineStroke
    outline.stroke()
  }

  private func drawBatteryFace(
    _ item: MenuBarReadout, in rect: NSRect, valueColor: NSColor, ink: RotateSlotPalette,
    palette: MenuBarPalette
  ) {
    if item.batteryAbsent {
      let symbolSize: CGFloat = 17
      let textWidth = ceil(size(item.value, font: faceSmallFont).width)
      let gap: CGFloat = 3
      let groupWidth = symbolSize + gap + textWidth
      let x = floor(rect.midX - groupWidth / 2)
      let symbolBox = NSRect(x: x, y: rect.minY, width: symbolSize, height: rect.height)
      aspectFitSymbol("powerplug", in: symbolBox, color: valueColor, size: symbolSize)
      let extent = size(item.value, font: faceSmallFont)
      drawText(
        item.value,
        at: .init(
          x: x + symbolSize + gap, y: floor(rect.midY - extent.height / 2)),
        font: faceSmallFont, color: ink.ink, palette: palette)
      return
    }
    let bodyHeight = min(18, max(11, rect.height * 0.66))
    let bodyWidth = min(30, max(20, bodyHeight * 1.85))
    let boltWidth: CGFloat = item.charging ? 10 : 0
    let boltGap: CGFloat = item.charging ? 4 : 0
    let groupWidth = bodyWidth + 2 + boltGap + boltWidth
    let bodyX = floor(rect.midX - groupWidth / 2)
    let bodyY = floor(rect.midY - bodyHeight / 2)
    let bodyRect = snapRect(.init(x: bodyX, y: bodyY, width: bodyWidth, height: bodyHeight))
    let radius = max(2, bodyHeight * 0.22)
    let inner = bodyRect.insetBy(dx: max(1.5, bodyHeight * 0.13), dy: max(1.5, bodyHeight * 0.13))
    if let progress = item.progress, progress.isFinite {
      let fraction = CGFloat(min(1, max(0, progress / 100)))
      if fraction > 0, inner.width > 0, inner.height > 0 {
        NSGraphicsContext.saveGraphicsState()
        let clip = NSBezierPath(
          roundedRect: inner, xRadius: max(1, radius - 1), yRadius: max(1, radius - 1))
        clip.addClip()
        valueColor.withAlphaComponent(0.24).setFill()
        NSRect(
          x: inner.minX, y: inner.minY, width: inner.width * fraction, height: inner.height
        ).fill()
        NSGraphicsContext.restoreGraphicsState()
      }
    }
    palette.gaugeOutline.setStroke()
    let outline = NSBezierPath(roundedRect: bodyRect, xRadius: radius, yRadius: radius)
    outline.lineWidth = typography.outlineStroke
    outline.stroke()
    let caption: String
    if let progress = item.progress, progress.isFinite, (0...100).contains(progress) {
      caption = String(format: "%.0f", progress)
    } else {
      caption = "—"
    }
    drawCenteredText(
      caption, in: bodyRect, font: faceBatteryFont, color: valueColor, palette: palette)
    let nubRect = snapRect(
      .init(
        x: bodyRect.maxX + 1, y: rect.midY - bodyHeight * 0.2, width: 2, height: bodyHeight * 0.4))
    fillRounded(nubRect, radius: 1, color: valueColor)
    if item.charging {
      let boltHeight = min(14, max(8, rect.height - 4))
      let boltRect = NSRect(
        x: nubRect.maxX + boltGap, y: floor(rect.midY - boltHeight / 2), width: boltWidth,
        height: boltHeight)
      aspectFitSymbol("bolt.fill", in: boltRect, color: valueColor, size: 14)
    }
  }

  private func drawNetworkRow(
    _ raw: String, rowCenterY: CGFloat, columns: RotateNetworkColumns, color: NSColor,
    palette: MenuBarPalette
  ) {
    let parts = Self.splitNetworkRate(raw)
    let numberOriginY = RotateFaceGeometry.originY(centerY: rowCenterY, font: faceNetworkNumberFont)
    // One attributed line with right/left tab stops draws the arrow, right-aligned number
    // and fixed-start unit together: fewer text operations per cut frame while keeping
    // every row's columns identical.
    let paragraph = NSMutableParagraphStyle()
    paragraph.tabStops = [
      NSTextTab(
        textAlignment: .right, location: columns.numberRightEdge - columns.arrowX, options: [:]),
      NSTextTab(
        textAlignment: .left, location: columns.unitStartX - columns.arrowX, options: [:]),
    ]
    var baseAttributes: [NSAttributedString.Key: Any] = [
      .foregroundColor: color, .paragraphStyle: paragraph,
    ]
    if let shadow = palette.textShadow { baseAttributes[.shadow] = shadow }
    let line = NSMutableAttributedString()
    func append(_ text: String, font: NSFont) {
      guard !text.isEmpty else { return }
      var attributes = baseAttributes
      attributes[.font] = font
      line.append(NSAttributedString(string: text, attributes: attributes))
    }
    append(parts.arrow ?? "", font: faceNetworkArrowFont)
    append("\t", font: faceNetworkNumberFont)
    append(parts.number, font: faceNetworkNumberFont)
    if let unit = parts.unit, !unit.isEmpty {
      append("\t", font: faceNetworkUnitFont)
      append(unit, font: faceNetworkUnitFont)
    }
    line.draw(at: .init(x: columns.arrowX, y: numberOriginY))
  }

  private func drawNetworkFace(
    _ item: MenuBarReadout, in rect: NSRect, valueColor: NSColor, ink: RotateSlotPalette,
    palette: MenuBarPalette
  ) {
    let geometry = faceGeometry(for: item, in: rect)
    drawFaceIcon(Module.network.symbol, in: geometry, color: valueColor)
    let columns = networkColumns(in: geometry)
    drawNetworkRow(
      item.value, rowCenterY: geometry.labelCenterY, columns: columns, color: valueColor,
      palette: palette)
    drawNetworkRow(
      item.secondary ?? "↓ —", rowCenterY: geometry.valueCenterY, columns: columns,
      color: valueColor, palette: palette)
    guard let box = geometry.trailingBox else { return }
    let spark = sparkRect(in: box)
    let combined = item.values + item.secondValues
    let domain = GraphDomain(values: combined, fixedUpper: item.historyMaximum)
    if combined.contains(where: { $0?.isFinite == true }) {
      // Both paired series share one domain, as in the graph/history style.
      drawSparkline(
        item.values, in: spark, domain: domain, color: valueColor, ink: ink, palette: palette,
        dashed: false)
      drawSparkline(
        item.secondValues, in: spark, domain: domain, color: valueColor, ink: ink,
        palette: palette, dashed: true, drawsTrack: false)
    } else {
      drawSparkline(
        [], in: spark, domain: domain, color: valueColor, ink: ink, palette: palette,
        dashed: false, showUnavailable: true)
    }
  }

  private func drawSensorFace(
    _ item: MenuBarReadout, in rect: NSRect, valueColor: NSColor, ink: RotateSlotPalette,
    palette: MenuBarPalette
  ) {
    let geometry = faceGeometry(for: item, in: rect)
    drawFaceIcon(Module.sensors.symbol, in: geometry, color: valueColor)
    drawLabelAndCompactValue(
      top: item.label, bottom: item.value, geometry: geometry, topColor: ink.ink,
      bottomColor: valueColor, palette: palette)
    guard let box = geometry.trailingBox else { return }
    drawSparkline(
      item.values, in: sparkRect(in: box),
      domain: GraphDomain(values: item.values, fixedUpper: item.historyMaximum),
      color: valueColor, ink: ink, palette: palette, dashed: false,
      showUnavailable: true)
  }

  private func defaultClockDial(for item: MenuBarReadout) -> ClockDialReading? {
    if let dial = item.clockDial { return dial }
    let parts = item.value.split(separator: ":")
    guard parts.count == 2, let hour = Int(parts[0]), let minute = Int(parts[1]) else {
      return nil
    }
    return ClockDialReading(hour: hour, minute: minute)
  }

  private func drawClockFace(
    _ item: MenuBarReadout, in rect: NSRect, valueColor: NSColor, ink: RotateSlotPalette,
    palette: MenuBarPalette
  ) {
    let geometry = faceGeometry(for: item, in: rect)
    drawFaceIcon(Module.clock.symbol, in: geometry, color: valueColor)
    if let clock = item.clock {
      let width = max(0, geometry.contentWidth)
      if let second = clock.second {
        // Two-line custom content uses the smaller 10.5 pt stacked font and keeps both
        // row baselines inside the bar so descenders are never clipped at 22/24 pt.
        let font = faceNetworkFont
        let lineHeight = RotateFaceGeometry.lineHeight(for: font)
        let topRow = NSRect(
          x: geometry.contentOriginX,
          y: max(0, floor(geometry.labelCenterY - lineHeight / 2)),
          width: width, height: lineHeight)
        let bottomRow = NSRect(
          x: geometry.contentOriginX,
          y: max(0, floor(geometry.valueCenterY - lineHeight / 2)),
          width: width, height: lineHeight)
        drawClock(
          palette: palette, clock.first, in: topRow, font: font, color: valueColor, stacked: true)
        drawClock(
          palette: palette, second, in: bottomRow, font: font, color: valueColor, stacked: true)
      } else {
        // Single-line custom content is vertically centred in the bar at the shared
        // content x origin, matching the pre-shared-grid treatment.
        let line = NSRect(
          x: geometry.contentOriginX, y: rect.minY, width: width, height: rect.height)
        drawClock(
          palette: palette, clock.first, in: line, font: faceClockFont, color: valueColor,
          stacked: true)
      }
      return
    }
    drawTwoLineText(
      top: item.label, bottom: item.value, topFont: faceSmallFont, bottomFont: faceValueFont,
      topColor: ink.ink, bottomColor: valueColor, geometry: geometry, palette: palette)
    if let box = geometry.trailingBox, let dial = defaultClockDial(for: item) {
      drawDial(dial, in: trailingSquareRect(in: box), color: valueColor)
    }
  }

  private func drawWeatherFace(
    _ item: MenuBarReadout, in rect: NSRect, valueColor: NSColor, ink: RotateSlotPalette,
    palette: MenuBarPalette
  ) {
    let geometry = faceGeometry(for: item, in: rect)
    drawFaceIcon(
      item.symbol.isEmpty ? Module.weather.symbol : item.symbol, in: geometry, color: valueColor)
    drawLabelAndCompactValue(
      top: item.label, bottom: item.value, geometry: geometry, topColor: ink.ink,
      bottomColor: valueColor, palette: palette)
  }

  private func drawOverviewFace(
    _ item: MenuBarReadout, in rect: NSRect, valueColor: NSColor, ink: RotateSlotPalette,
    palette: MenuBarPalette
  ) {
    let geometry = faceGeometry(for: item, in: rect)
    drawFaceIcon(Module.overview.symbol, in: geometry, color: valueColor)
    drawTwoLineText(
      top: item.label, bottom: item.value, topFont: faceSmallFont, bottomFont: faceValueFont,
      topColor: ink.ink, bottomColor: valueColor, geometry: geometry, palette: palette)
  }

  /// The Power glyph's low face: on battery at 20% or below the slot never shows a fuller
  /// battery than the number. The Intelligent battery face uses the real fill level; this
  /// helper remains the source-reading decision for accessibility/regression coverage.
  func powerLowFace(for module: Module) -> Bool {
    guard module == .battery else { return false }
    return readouts.first { $0.module == module }?.powerLowFace == true
      || bands[.battery]?.isElevated == true
  }

  // MARK: - Cut animation

  private static let advanceDuration = 0.26
  private static let wrapDuration = 0.22
  static let advanceFrames = 14
  static let wrapFrames = 12

  private func playCut(_ cut: RotateCut, fromIndex: Int? = nil, toIndex: Int? = nil) {
    interruptCut()
    let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
    guard scale > 0, bounds.width > 0, bounds.height > 0 else {
      needsDisplay = true
      return
    }
    guard let images = renderCutFrames(cut, scale: scale, fromIndex: fromIndex, toIndex: toIndex)
    else {
      needsDisplay = true
      return
    }
    let cover = RotateCutFrameView(frame: bounds)
    cover.autoresizingMask = [.width, .height]
    cover.onFinished = { [weak self, weak cover] in self?.cutFinished(cover) }
    // The cover keeps showing the final frame (the cut's end state) once the animation
    // ends, so the slot never goes blank before the resting drawing takes over.
    cover.play(images, duration: cut.wraps ? Self.wrapDuration : Self.advanceDuration)
    addSubview(cover)
    cutView = cover
    // The resting drawing beneath stays empty while the cover plays; `cutFinished`
    // redraws it before the cover is removed.
    needsDisplay = true
  }

  /// Every frame of a cut, start and end states included; nil if any frame fails.
  func renderCutFrames(
    _ cut: RotateCut, scale: CGFloat, fromIndex: Int? = nil, toIndex: Int? = nil
  ) -> [CGImage]? {
    let frames = cut.wraps ? Self.wrapFrames : Self.advanceFrames
    var images: [CGImage] = []
    for index in 0...frames {
      let progress = Double(index) / Double(frames)
      if let image = renderCutFrame(
        cut, progress: progress, scale: scale, fromIndex: fromIndex, toIndex: toIndex)
      {
        images.append(image)
      }
    }
    return images.count == frames + 1 ? images : nil
  }

  /// A running cut jumps to its end state (used when the dropdown opens mid-cut and when
  /// the item leaves its window). The animation and its frames are released at once.
  func interruptCut() {
    guard let cutView else { return }
    self.cutView = nil
    needsDisplay = true
    // Draw the resting end state before the cover goes away.
    displayIfNeeded()
    cutView.interrupt()
  }

  private func cutFinished(_ cover: RotateCutFrameView?) {
    guard let cover, cutView === cover else { return }
    cutView = nil
    needsDisplay = true
    displayIfNeeded()
    cover.interrupt()
  }

  override func viewWillMove(toWindow newWindow: NSWindow?) {
    // A status item removed mid-cut must not keep the cover and its frames alive until
    // the animation stops.
    if newWindow == nil { interruptCut() }
    super.viewWillMove(toWindow: newWindow)
  }

  /// True while a cut's cover layer is playing (for tests).
  var isCutting: Bool { cutView != nil }
  var cutCover: RotateCutFrameView? { cutView }

  private func renderCutFrame(
    _ cut: RotateCut, progress: Double, scale: CGFloat, fromIndex: Int?, toIndex: Int?
  ) -> CGImage? {
    let width = Int((bounds.width * scale).rounded())
    let height = Int((bounds.height * scale).rounded())
    guard width > 0, height > 0,
      let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8,
        samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
        bytesPerRow: 0, bitsPerPixel: 0)
    else { return nil }
    rep.size = bounds.size
    let saved = NSGraphicsContext.current
    guard let context = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
    NSGraphicsContext.current = context
    let appearance = effectiveAppearance
    appearance.performAsCurrentDrawingAppearance {
      drawCut(
        cut, progress: progress, appearance: appearance, fromIndex: fromIndex, toIndex: toIndex)
    }
    NSGraphicsContext.current = saved
    return rep.cgImage
  }

  private func cutReadout(at index: Int?, fallbackModule: Module) -> MenuBarReadout? {
    if let index, readouts.indices.contains(index), readouts[index].module == fallbackModule {
      return readouts[index]
    }
    return readouts.first { $0.module == fallbackModule }
  }

  private func drawCut(
    _ cut: RotateCut, progress t: Double, appearance: NSAppearance, fromIndex: Int?,
    toIndex: Int?
  ) {
    guard
      let fromItem = cutReadout(at: fromIndex, fallbackModule: cut.from),
      let toItem = cutReadout(at: toIndex, fallbackModule: cut.to)
    else { return }
    let palette = MenuBarPalette.resolve(appearance)
    let ink = RotateSlotPalette.resolve(
      appearance: appearance, palette: palette, increaseContrast: increaseContrast)
    let bounds = self.bounds
    if paused { drawPauseMarker(palette: palette) }
    let contrast = increaseContrast
    let planFrom = RotateSlotPlan.plan(
      order: order, unavailable: unavailable, current: cut.from, bands: bands,
      increaseContrast: contrast, currentIndex: fromIndex)
    let planTo = RotateSlotPlan.plan(
      order: order, unavailable: unavailable, current: cut.to, bands: bands,
      increaseContrast: contrast, currentIndex: toIndex)
    let eased = Self.ease(t)
    drawRail(planFrom, in: bounds, leadingX: leadingX, ink: ink, alpha: 1 - eased)
    drawRail(planTo, in: bounds, leadingX: leadingX, ink: ink, alpha: eased)
    let face = faceRect(in: bounds)
    NSGraphicsContext.saveGraphicsState()
    NSBezierPath(rect: face).addClip()
    if cut.wraps {
      // Last → first crossfades in place.
      drawFace(fromItem, in: face, ink: ink, palette: palette, alpha: 1 - eased)
      drawFace(toItem, in: face, ink: ink, palette: palette, alpha: eased)
    } else {
      // Advance slides and crossfades within the fixed face column.
      let travel: CGFloat = 4
      drawFace(
        fromItem, in: face.offsetBy(dx: -CGFloat(eased) * travel, dy: 0), ink: ink,
        palette: palette, alpha: 1 - eased)
      drawFace(
        toItem, in: face.offsetBy(dx: CGFloat(1 - eased) * travel, dy: 0), ink: ink,
        palette: palette, alpha: eased)
    }
    NSGraphicsContext.restoreGraphicsState()
  }

  // MARK: - Interpolation

  /// Approved advance easing: CSS ease-in-out, cubic-bezier(0.42, 0, 0.58, 1).
  static func ease(_ x: Double) -> Double {
    guard x > 0 else { return 0 }
    guard x < 1 else { return 1 }
    let cx = 3 * 0.42
    let bx = 3 * (0.58 - 0.42) - cx
    let ax = 1 - cx - bx
    let cy = 3 * 0.0
    let by = 3 * (1.0 - 0.0) - cy
    let ay = 1 - cy - by
    func xAt(_ t: Double) -> Double { ((ax * t + bx) * t + cx) * t }
    func yAt(_ t: Double) -> Double { ((ay * t + by) * t + cy) * t }
    func slope(_ t: Double) -> Double { (3 * ax * t + 2 * bx) * t + cx }
    var t = x
    for _ in 0..<8 {
      let derivative = slope(t)
      if abs(derivative) < 1e-6 { break }
      t -= (xAt(t) - x) / derivative
    }
    t = min(1, max(0, t))
    return yAt(t)
  }

  static func smoothstep(_ from: Double, _ to: Double, _ value: Double) -> Double {
    let unit = min(1, max(0, (value - from) / (to - from)))
    return unit * unit * (3 - 2 * unit)
  }

  static func lerp(_ a: Double, _ b: Double, _ fraction: Double) -> Double {
    a + (b - a) * fraction
  }

  /// sRGB component blend, matching the reference renderer's colour interpolation.
  static func mix(_ a: NSColor, _ b: NSColor, _ fraction: Double) -> NSColor {
    guard
      let first = a.usingColorSpace(.sRGB), let second = b.usingColorSpace(.sRGB),
      fraction > 0
    else { return a }
    let f = CGFloat(min(1, fraction))
    return NSColor(
      srgbRed: first.redComponent + (second.redComponent - first.redComponent) * f,
      green: first.greenComponent + (second.greenComponent - first.greenComponent) * f,
      blue: first.blueComponent + (second.blueComponent - first.blueComponent) * f,
      alpha: first.alphaComponent + (second.alphaComponent - first.alphaComponent) * f)
  }
}

/// The cut animation's cover layer: one precomputed frame sequence per cut, played as a
/// discrete `contents` keyframe animation started from the sampler tick. Core Animation
/// owns the timing; TinyStats adds no timer or display link.
@MainActor final class RotateCutFrameView: NSView, @preconcurrency CAAnimationDelegate {
  var onFinished: (() -> Void)?

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    wantsLayer = true
  }
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  // Clicks belong to the parent status button.
  override func hitTest(_ point: NSPoint) -> NSView? { nil }

  static let animationKey = "rotate-cut"

  /// Plays `frames` as a discrete `contents` animation. A discrete keyframe animation
  /// takes one more key time than values: frame i shows over [i/n, (i+1)/n), so the last
  /// frame (the end state) is on screen for its full slice. The layer's own contents are
  /// that last frame, so it stays visible after the animation is removed.
  func play(_ frames: [CGImage], duration: Double) {
    guard let layer, let last = frames.last else { return }
    let count = Double(frames.count)
    let animation = CAKeyframeAnimation(keyPath: "contents")
    animation.values = frames
    animation.keyTimes = (0...frames.count).map { NSNumber(value: Double($0) / count) }
    animation.calculationMode = .discrete
    animation.duration = duration
    animation.delegate = self
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    layer.contents = last
    layer.add(animation, forKey: Self.animationKey)
    CATransaction.commit()
  }

  /// Ends the cut: drops the animation (and with it every frame but the final one), the
  /// delegate callback and the view itself.
  func interrupt() {
    onFinished = nil
    layer?.removeAnimation(forKey: Self.animationKey)
    layer?.contents = nil
    removeFromSuperview()
  }

  func animationDidStop(_ animation: CAAnimation, finished flag: Bool) {
    onFinished?()
  }
}
