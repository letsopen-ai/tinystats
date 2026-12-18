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

/// The Intelligent layout's single slot: a slim vertical position rail at the leading
/// edge and one full-height, purpose-built face for the current metric. The slot width
/// is reserved from every enabled readout's templates and never changes between readouts;
/// rotation advances only on the sampler ticks supplied through `tick`. A cut plays as a
/// bounded Core Animation over precomputed frames (no timer or display link) and falls
/// back to an instant redraw under Reduce Motion.
@MainActor final class RotateSlotView: MenuBarReadoutView {
  private var advancer = RotateAdvancer()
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
  /// values, so the item width stays fixed across readouts and changing readings. A
  /// custom clock's own content can still widen the reserved column.
  static let minimumFaceWidth: CGFloat = 44

  private var faceColumnWidth: CGFloat {
    max(Self.minimumFaceWidth, ceil(readouts.map(reservedFaceWidth).max() ?? 0))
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

  private var faceValueFont: NSFont { typography.fonts[.standard]! }
  private var faceNetworkFont: NSFont { typography.networkFonts[.standard]! }
  private var faceSmallFont: NSFont { typography.small }
  private var faceVerticalFont: NSFont { typography.verticalLabelFont }
  private var faceClockFont: NSFont { typography.fonts[.standard]! }
  private var faceBatteryFont: NSFont { typography.batteryCaptionFont }

  private var valueTemplateWidth: CGFloat {
    ceil(size("100%", font: faceValueFont).width)
  }

  private var sensorValueTemplateWidth: CGFloat {
    max(
      ceil(size("100°C", font: faceValueFont).width),
      ceil(size("9999 RPM", font: faceValueFont).width))
  }

  private var networkFieldWidth: CGFloat {
    ceil(typography.networkStackWidths[.standard]!)
  }

  private var weatherLabelWidth: CGFloat {
    Self.weatherLabelTemplates.map { ceil(size($0, font: faceSmallFont).width) }.max() ?? 0
  }

  private var weatherValueTemplateWidth: CGFloat {
    max(
      ceil(size("100°F", font: faceValueFont).width),
      ceil(size("-12°F", font: faceValueFont).width))
  }

  /// Every label the Weather readout can show: status labels plus each
  /// `WeatherPoint.condition` (mapped by `MenuBarReadout.make` to a few adjectives).
  static let weatherLabelTemplates = [
    "Off", "Set location", "Updating", "Unavailable", "Unknown", "Sunny", "Clear",
    "Mostly clear", "Partly cloudy", "Cloudy", "Foggy", "Thunderstorms", "Sleet", "Snowy",
    "Rainy",
  ]

  private func reservedFaceWidth(_ item: MenuBarReadout) -> CGFloat {
    guard let module = item.module else { return Self.minimumFaceWidth }
    let value = valueTemplateWidth
    switch module {
    case .cpu, .gpu:
      let letters = ceil(size("U", font: faceVerticalFont).width) + 1
      // letters + gap2 + capsule9 + gap3 + value + gap3 + sparkline16
      return letters + 2 + 9 + 3 + value + 3 + 16
    case .memory:
      return 18 + 3 + value
    case .disks:
      return max(40, ceil(size("SSD", font: faceSmallFont).width) + 4 + value)
    case .battery:
      return 28 + 2 + 4 + 9
    case .network:
      return 16 + 3 + networkFieldWidth
    case .sensors:
      let label = ceil(size("SENSOR", font: faceSmallFont).width)
      return 10 + 3 + max(label, sensorValueTemplateWidth)
    case .weather:
      return 16 + 3 + max(weatherLabelWidth, weatherValueTemplateWidth)
    case .clock:
      if let clock = item.clock {
        let content = max(
          clockWidth(clock.first, font: faceClockFont, stacked: true),
          clock.second.map { clockWidth($0, font: faceClockFont, stacked: true) } ?? 0)
        return max(content, ceil(size("00:00", font: faceClockFont).width))
      }
      return max(
        ceil(size("00:00", font: faceClockFont).width),
        ceil(size("WED", font: faceSmallFont).width))
    case .overview:
      return Self.minimumFaceWidth
    }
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

  private enum FaceAlignment { case left, right, center }

  private func drawFaceText(
    _ string: String, in rect: NSRect, font: NSFont, color: NSColor, palette: MenuBarPalette,
    alignment: FaceAlignment = .left
  ) {
    guard !string.isEmpty, rect.width > 0, rect.height > 0 else { return }
    let extent = size(string, font: font)
    let x: CGFloat =
      switch alignment {
      case .left: rect.minX
      case .right: ceil(rect.maxX - extent.width)
      case .center: floor(rect.midX - extent.width / 2)
      }
    let y = floor(rect.midY - extent.height / 2)
    var attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
    if let shadow = palette.textShadow { attributes[.shadow] = shadow }
    (string as NSString).draw(at: .init(x: x, y: y), withAttributes: attributes)
  }

  private func fillRounded(_ rect: NSRect, radius: CGFloat, color: NSColor) {
    guard rect.width > 0, rect.height > 0 else { return }
    color.setFill()
    NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
  }

  private func strokeRounded(
    _ rect: NSRect, radius: CGFloat, color: NSColor, lineWidth: CGFloat
  ) {
    guard rect.width > 0, rect.height > 0 else { return }
    color.setStroke()
    let path = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
    path.lineWidth = lineWidth
    path.stroke()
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
    let rect = NSRect(x: sidePadding, y: 0, width: 12, height: bounds.height)
    drawFaceText(
      "Ⅱ", in: rect, font: typography.fonts[.standard]!, color: palette.text, palette: palette)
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
    case .cpu:
      drawComputeFace(
        item, letters: "CPU", in: rect, valueColor: valueColor, ink: ink, palette: palette)
    case .gpu:
      drawComputeFace(
        item, letters: "GPU", in: rect, valueColor: valueColor, ink: ink, palette: palette)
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

  private func drawComputeFace(
    _ item: MenuBarReadout, letters: String, in rect: NSRect, valueColor: NSColor,
    ink: RotateSlotPalette, palette: MenuBarPalette
  ) {
    let letterWidth = ceil(size("U", font: faceVerticalFont).width) + 1
    let letters = Array(letters)
    for (index, letter) in letters.enumerated() {
      let slot = rect.height / CGFloat(letters.count)
      let top = rect.maxY - CGFloat(index) * slot
      let box = NSRect(x: rect.minX, y: top - slot, width: letterWidth, height: slot)
      drawFaceText(
        String(letter), in: box, font: faceVerticalFont, color: ink.ink, palette: palette,
        alignment: .center)
    }
    let gaugeX = rect.minX + letterWidth + 2
    let gaugeRect = snapRect(
      .init(
        x: gaugeX, y: rect.minY + 2, width: 9, height: max(4, rect.height - 4)))
    drawCapsuleGauge(item.progress, in: gaugeRect, fill: valueColor, ink: ink.ink, palette: palette)
    let valueX = gaugeRect.maxX + 3
    let valueRect = NSRect(
      x: valueX, y: rect.minY, width: valueTemplateWidth, height: rect.height)
    drawFaceText(
      item.value, in: valueRect, font: faceValueFont, color: valueColor, palette: palette,
      alignment: .right)
    let sparkX = valueRect.maxX + 3
    let sparkRect = NSRect(
      x: sparkX, y: rect.minY + 4, width: max(6, rect.maxX - sparkX),
      height: max(4, rect.height - 8))
    drawSparkline(
      item.values, in: sparkRect,
      domain: GraphDomain(values: item.values, fixedUpper: item.historyMaximum),
      color: valueColor, ink: ink.ink, palette: palette, dashed: false,
      showUnavailable: true)
  }

  private func drawCapsuleGauge(
    _ progress: Double?, in rect: NSRect, fill: NSColor, ink: NSColor, palette: MenuBarPalette
  ) {
    let radius = rect.width / 2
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
          x: rect.minX, y: rect.minY, width: rect.width, height: rect.height * fraction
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

  private func drawSparkline(
    _ values: [Double?], in rect: NSRect, domain: GraphDomain, color: NSColor, ink: NSColor,
    palette: MenuBarPalette, dashed: Bool, showUnavailable: Bool = false
  ) {
    guard rect.width > 0, rect.height > 0 else { return }
    guard values.contains(where: { $0?.isFinite == true }) else {
      if showUnavailable {
        drawFaceText(
          "—", in: rect, font: faceSmallFont, color: ink.withAlphaComponent(0.65), palette: palette,
          alignment: .center)
      }
      return
    }
    let path = NSBezierPath()
    var continuing = false
    for (index, value) in values.enumerated() {
      guard let fraction = domain.fraction(value) else {
        continuing = false
        continue
      }
      let point = NSPoint(
        x: rect.minX + rect.width * CGFloat(index) / CGFloat(max(1, values.count - 1)),
        y: rect.minY + rect.height * CGFloat(fraction))
      if continuing { path.line(to: point) } else { path.move(to: point) }
      continuing = true
    }
    color.setStroke()
    if dashed { path.setLineDash([2, 1.5], count: 2, phase: 0) }
    path.lineWidth = max(1, typography.historyStroke)
    path.lineJoinStyle = .round
    path.lineCapStyle = .round
    path.stroke()
  }

  private func drawMemoryFace(
    _ item: MenuBarReadout, in rect: NSRect, valueColor: NSColor, ink: RotateSlotPalette,
    palette: MenuBarPalette
  ) {
    let diameter = min(18, max(12, rect.height - 6))
    let ringRect = snapRect(
      .init(
        x: rect.minX, y: rect.midY - diameter / 2, width: diameter, height: diameter))
    drawRing(item.progress, in: ringRect, fill: valueColor, ink: ink.ink)
    let textX = ringRect.maxX + 3
    let textWidth = max(0, rect.maxX - textX)
    let split = rect.height / 2
    let topRect = NSRect(x: textX, y: rect.midY, width: textWidth, height: split)
    let bottomRect = NSRect(x: textX, y: rect.minY, width: textWidth, height: split)
    drawFaceText(
      item.label, in: topRect, font: faceSmallFont, color: ink.ink, palette: palette,
      alignment: .right)
    drawFaceText(
      item.value, in: bottomRect, font: faceValueFont, color: valueColor, palette: palette,
      alignment: .right)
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
    let barHeight: CGFloat = min(6, max(4, rect.height * 0.25))
    let barRect = snapRect(
      .init(x: rect.minX, y: rect.minY + 3, width: rect.width, height: barHeight))
    let topHeight = max(10, rect.height - barRect.height - 5)
    let topRect = NSRect(
      x: rect.minX, y: rect.minY + barRect.height + 4, width: rect.width, height: topHeight)
    drawFaceText(
      "SSD", in: topRect, font: faceSmallFont, color: ink.ink, palette: palette, alignment: .left)
    drawFaceText(
      item.value, in: topRect, font: faceValueFont, color: valueColor, palette: palette,
      alignment: .right)
    let radius = barRect.height / 2
    let track = NSBezierPath(roundedRect: barRect, xRadius: radius, yRadius: radius)
    ink.ink.withAlphaComponent(0.16).setFill()
    track.fill()
    if let progress = item.progress, progress.isFinite {
      let fraction = CGFloat(min(1, max(0, progress / 100)))
      if fraction > 0 {
        NSGraphicsContext.saveGraphicsState()
        track.addClip()
        valueColor.setFill()
        NSRect(
          x: barRect.minX, y: barRect.minY, width: barRect.width * fraction, height: barRect.height
        ).fill()
        NSGraphicsContext.restoreGraphicsState()
      }
    }
    palette.gaugeOutline.setStroke()
    let outline = NSBezierPath(
      roundedRect: barRect.insetBy(dx: 0.5, dy: 0.5), xRadius: max(0, radius - 0.5),
      yRadius: max(0, radius - 0.5))
    outline.lineWidth = typography.outlineStroke
    outline.stroke()
  }

  private func drawBatteryFace(
    _ item: MenuBarReadout, in rect: NSRect, valueColor: NSColor, ink: RotateSlotPalette,
    palette: MenuBarPalette
  ) {
    if item.batteryAbsent {
      let symbolSize: CGFloat = 16
      let textWidth = ceil(size(item.value, font: faceSmallFont).width)
      let gap: CGFloat = 2
      let groupWidth = symbolSize + gap + textWidth
      let x = floor(rect.midX - groupWidth / 2)
      let symbolRect = NSRect(
        x: x, y: rect.midY - symbolSize / 2, width: symbolSize, height: symbolSize)
      symbol("powerplug", in: symbolRect, color: valueColor)
      let textRect = NSRect(
        x: x + symbolSize + gap, y: rect.minY, width: textWidth, height: rect.height)
      drawFaceText(
        item.value, in: textRect, font: faceSmallFont, color: ink.ink, palette: palette,
        alignment: .left)
      return
    }
    let bodyHeight = min(16, max(10, rect.height * 0.62))
    let bodyWidth = min(28, max(18, bodyHeight * 1.8))
    let boltWidth: CGFloat = item.charging ? 9 : 0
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
    drawFaceText(
      caption, in: bodyRect, font: faceBatteryFont, color: valueColor, palette: palette,
      alignment: .center)
    let nubRect = snapRect(
      .init(
        x: bodyRect.maxX + 1, y: rect.midY - bodyHeight * 0.2, width: 2, height: bodyHeight * 0.4))
    fillRounded(nubRect, radius: 1, color: valueColor)
    if item.charging {
      let boltHeight = min(14, max(8, rect.height - 4))
      let boltRect = NSRect(
        x: nubRect.maxX + boltGap, y: floor(rect.midY - boltHeight / 2), width: boltWidth,
        height: boltHeight)
      symbol("bolt.fill", in: boltRect, color: valueColor)
    }
  }

  private func drawNetworkFace(
    _ item: MenuBarReadout, in rect: NSRect, valueColor: NSColor, ink: RotateSlotPalette,
    palette: MenuBarPalette
  ) {
    let fieldWidth = min(networkFieldWidth, rect.width)
    let sparkWidth = max(8, rect.width - fieldWidth - 3)
    let sparkRect = NSRect(
      x: rect.minX, y: rect.minY + 4, width: sparkWidth, height: max(4, rect.height - 8))
    let combined = item.values + item.secondValues
    if combined.contains(where: { $0?.isFinite == true }) {
      // Both paired series share one domain, as in the graph/history style.
      let domain = GraphDomain(values: combined, fixedUpper: item.historyMaximum)
      drawSparkline(
        item.values, in: sparkRect, domain: domain, color: valueColor, ink: ink.ink,
        palette: palette, dashed: false)
      drawSparkline(
        item.secondValues, in: sparkRect, domain: domain, color: valueColor, ink: ink.ink,
        palette: palette, dashed: true)
    } else {
      drawFaceText(
        "—", in: sparkRect, font: faceSmallFont, color: ink.ink.withAlphaComponent(0.65),
        palette: palette, alignment: .center)
    }
    let textX = sparkRect.maxX + 3
    let width = max(0, min(fieldWidth, rect.maxX - textX))
    let split = rect.height / 2
    let topRect = NSRect(x: textX, y: rect.midY, width: width, height: split)
    let bottomRect = NSRect(x: textX, y: rect.minY, width: width, height: split)
    drawNetworkRate(
      item.value, in: topRect, font: faceNetworkFont, color: valueColor, palette: palette)
    drawNetworkRate(
      item.secondary ?? "↓ —", in: bottomRect, font: faceNetworkFont, color: valueColor,
      palette: palette)
  }

  /// Arrow-leading, fixed right-aligned numeric field matching the shared network format.
  private func drawNetworkRate(
    _ value: String, in rect: NSRect, font: NSFont, color: NSColor, palette: MenuBarPalette
  ) {
    guard let first = value.first, first == "↑" || first == "↓" else {
      drawFaceText(
        value, in: rect, font: font, color: color, palette: palette, alignment: .right)
      return
    }
    drawFaceText(
      String(first), in: rect, font: font, color: color, palette: palette, alignment: .left)
    drawFaceText(
      String(value.dropFirst()), in: rect, font: font, color: color, palette: palette,
      alignment: .right)
  }

  private func drawSensorFace(
    _ item: MenuBarReadout, in rect: NSRect, valueColor: NSColor, ink: RotateSlotPalette,
    palette: MenuBarPalette
  ) {
    let temperature = item.isTemperatureSensor
    var textRect = rect
    if temperature {
      let thermWidth: CGFloat = 10
      let thermRect = NSRect(
        x: rect.minX, y: rect.minY + 2, width: thermWidth, height: max(6, rect.height - 4))
      drawThermometer(
        item.progress, in: thermRect, fill: valueColor, outline: palette.gaugeOutline,
        palette: palette)
      textRect = NSRect(
        x: thermRect.maxX + 3, y: rect.minY, width: max(0, rect.maxX - thermRect.maxX - 3),
        height: rect.height)
    }
    let split = rect.height / 2
    let topRect = NSRect(x: textRect.minX, y: rect.midY, width: textRect.width, height: split)
    let bottomRect = NSRect(
      x: textRect.minX, y: rect.minY, width: textRect.width, height: split)
    drawFaceText(
      item.label, in: topRect, font: faceSmallFont, color: ink.ink, palette: palette,
      alignment: .left)
    drawFaceText(
      item.value, in: bottomRect, font: faceValueFont, color: valueColor, palette: palette,
      alignment: .right)
  }

  /// Shared thermometer outline geometry (tube with round cap + full bulb). The bulb arc
  /// sweeps clockwise from the right tube joint around the bottom to the left joint so the
  /// fill clip covers the whole bulb and the cap closes over the top without a notch.
  static func thermometerPath(in rect: NSRect) -> NSBezierPath {
    let bulbRadius: CGFloat = min(rect.width / 2, 3.2)
    let halfWidth: CGFloat = 1.35
    let bulbCenter = NSPoint(x: rect.midX, y: rect.minY + bulbRadius)
    let top = rect.maxY - 0.5
    let jointOffset = sqrt(max(0, bulbRadius * bulbRadius - halfWidth * halfWidth))
    let jointY = bulbCenter.y + jointOffset
    let rightAngle = atan2(jointOffset, halfWidth) * 180 / .pi
    let leftAngle = 180 - rightAngle
    let path = NSBezierPath()
    path.move(to: .init(x: bulbCenter.x - halfWidth, y: jointY))
    path.line(to: .init(x: bulbCenter.x - halfWidth, y: top - halfWidth))
    path.appendArc(
      withCenter: .init(x: bulbCenter.x, y: top - halfWidth), radius: halfWidth, startAngle: 180,
      endAngle: 0, clockwise: true)
    path.line(to: .init(x: bulbCenter.x + halfWidth, y: jointY))
    path.appendArc(
      withCenter: bulbCenter, radius: bulbRadius, startAngle: rightAngle, endAngle: leftAngle,
      clockwise: true)
    path.close()
    return path
  }

  private func drawThermometer(
    _ progress: Double?, in rect: NSRect, fill: NSColor, outline: NSColor,
    palette: MenuBarPalette
  ) {
    let bulbRadius: CGFloat = min(rect.width / 2, 3.2)
    let halfWidth: CGFloat = 1.35
    let bulbCenter = NSPoint(x: rect.midX, y: rect.minY + bulbRadius)
    let path = Self.thermometerPath(in: rect)
    if let progress, progress.isFinite {
      let fraction = CGFloat(min(1, max(0, progress / 100)))
      if fraction > 0 {
        NSGraphicsContext.saveGraphicsState()
        path.addClip()
        fill.setFill()
        let topOfFill = rect.minY + rect.height * fraction
        let tube = NSRect(
          x: bulbCenter.x - halfWidth + 0.4, y: rect.minY, width: (halfWidth - 0.4) * 2,
          height: max(0, topOfFill - rect.minY))
        tube.fill()
        NSBezierPath(
          ovalIn: .init(
            x: bulbCenter.x - bulbRadius + 1.2, y: bulbCenter.y - bulbRadius + 1.2,
            width: (bulbRadius - 1.2) * 2, height: (bulbRadius - 1.2) * 2)
        ).fill()
        NSGraphicsContext.restoreGraphicsState()
      }
    }
    outline.setStroke()
    path.lineWidth = typography.outlineStroke
    path.stroke()
  }

  private func drawClockFace(
    _ item: MenuBarReadout, in rect: NSRect, valueColor: NSColor, ink: RotateSlotPalette,
    palette: MenuBarPalette
  ) {
    if let clock = item.clock {
      if let second = clock.second {
        let split = rect.height / 2
        let topRect = NSRect(x: rect.minX, y: rect.midY, width: rect.width, height: split)
        let bottomRect = NSRect(x: rect.minX, y: rect.minY, width: rect.width, height: split)
        drawClock(
          palette: palette, clock.first, in: topRect, font: faceClockFont, color: valueColor,
          stacked: true)
        drawClock(
          palette: palette, second, in: bottomRect, font: faceClockFont, color: valueColor,
          stacked: true)
      } else {
        drawClock(
          palette: palette, clock.first, in: rect, font: faceClockFont, color: valueColor,
          stacked: true)
      }
      return
    }
    let split = rect.height / 2
    drawFaceText(
      item.label, in: .init(x: rect.minX, y: rect.midY, width: rect.width, height: split),
      font: faceSmallFont, color: ink.ink, palette: palette, alignment: .left)
    drawFaceText(
      item.value, in: .init(x: rect.minX, y: rect.minY, width: rect.width, height: split),
      font: faceValueFont, color: valueColor, palette: palette, alignment: .right)
  }

  private func drawWeatherFace(
    _ item: MenuBarReadout, in rect: NSRect, valueColor: NSColor, ink: RotateSlotPalette,
    palette: MenuBarPalette
  ) {
    let symbolSize: CGFloat = 16
    let symbolRect = NSRect(
      x: rect.minX, y: rect.midY - symbolSize / 2, width: symbolSize, height: symbolSize)
    symbol(item.symbol, in: symbolRect, color: ink.ink)
    let textX = rect.minX + symbolSize + 3
    let width = max(0, rect.maxX - textX)
    let split = rect.height / 2
    drawFaceText(
      item.label, in: .init(x: textX, y: rect.midY, width: width, height: split),
      font: faceSmallFont, color: ink.ink, palette: palette, alignment: .left)
    drawFaceText(
      item.value, in: .init(x: textX, y: rect.minY, width: width, height: split),
      font: faceValueFont, color: valueColor, palette: palette, alignment: .right)
  }

  private func drawOverviewFace(
    _ item: MenuBarReadout, in rect: NSRect, valueColor: NSColor, ink: RotateSlotPalette,
    palette: MenuBarPalette
  ) {
    if item.value == "—" {
      drawFaceText(
        item.label, in: rect, font: faceSmallFont, color: ink.ink, palette: palette,
        alignment: .center)
      return
    }
    let split = rect.height / 2
    drawFaceText(
      item.label, in: .init(x: rect.minX, y: rect.midY, width: rect.width, height: split),
      font: faceSmallFont, color: ink.ink, palette: palette, alignment: .left)
    drawFaceText(
      item.value, in: .init(x: rect.minX, y: rect.minY, width: rect.width, height: split),
      font: faceValueFont, color: valueColor, palette: palette, alignment: .right)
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
