import AppKit
import QuartzCore
import TinyStatsCore

/// Band colours for the Rotate slot, resolved in the status item's appearance. Status-item
/// graphics stay monochrome except these approved semantic-state colours: the on-screen
/// icon and value take the full mid-high/high tones and waiting dots take the muted
/// tan/rose, with Increase Contrast variants. Every value is a named constant in
/// `SystemStyle` (`rotateOn…`, `rotateWaiting…`), taken from the approved designs.
@MainActor struct RotateSlotPalette {
  let dark: Bool
  let increaseContrast: Bool
  let ink: NSColor

  static func resolve(appearance: NSAppearance, palette: MenuBarPalette) -> Self {
    let dark = SystemStyle.isDark(appearance)
    return Self(
      dark: dark,
      increaseContrast: NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast,
      ink: palette.text)
  }

  /// The on-screen icon and the value number: ink at low/mid/unbanded, full orange at
  /// mid-high, full red at high.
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

/// The Rotate layout's single slot: the active module's 13 pt glyph centred on the bar
/// between two rows of small dots (readouts before it above, readouts after it below),
/// beside the current stacked label + value. The slot width never changes between
/// readouts. Rotation advances only on the sampler ticks the owner reports through
/// `tick`; a cut plays as a bounded Core Animation started from that tick (a precomputed
/// frame sequence on a cover layer, no timer or display link), and every cut is an
/// instant redraw under Reduce Motion.
@MainActor final class RotateSlotView: MenuBarReadoutView {
  private var advancer = RotateAdvancer()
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
  private var hovered = false
  private var hoverTracking: NSTrackingArea?
  private var cutView: RotateCutFrameView?

  // MARK: - Rotation input

  private var order: [Module] { readouts.compactMap(\.module) }

  private var unavailable: Set<Module> {
    Set(readouts.filter { !$0.hasReading }.compactMap(\.module))
  }

  private var currentModule: Module? {
    advancer.current ?? readouts.first(where: { $0.hasReading })?.module ?? order.first
  }

  /// One sampler tick. `clockOnly` deliveries refresh the Time text without advancing.
  func tick(now: Double, clockOnly: Bool) {
    guard !clockOnly else {
      needsDisplay = true
      return
    }
    let cut = advancer.tick(
      order: order, unavailable: unavailable, now: now, frozen: hovered || popoverOpen)
    guard let cut else {
      needsDisplay = true
      return
    }
    if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
      needsDisplay = true
    } else {
      playCut(cut)
    }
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

  override var preferredWidth: CGFloat {
    var total = 2 * sidePadding
    if paused { total += 12 }
    return total + CGFloat(RotateSlotMetrics.leadingColumn) + textColumnWidth
      + CGFloat(RotateSlotMetrics.trailingPadding)
  }

  /// The design's text column (about 50 pt for the stacked style) is the minimum.
  static let minimumTextColumn: CGFloat = 50

  /// The text column is sized from reserved per-module templates ("100%", the widest
  /// weather label, the network stack, …), not from the values on screen, so the item
  /// width stays fixed as the slot rotates and as readings change. The current content
  /// only widens it when it exceeds its template (a custom clock format).
  private var textColumnWidth: CGFloat {
    max(Self.minimumTextColumn, ceil(readouts.map(reservedWidth).max() ?? 0))
  }

  private func reservedWidth(_ item: MenuBarReadout) -> CGFloat {
    var width = columnWidth(item)
    guard let module = item.module else { return width }
    let value = stackedFont(item)
    func reserve(_ template: String, font: NSFont) {
      width = max(width, ceil(size(template, font: font).width))
    }
    switch module {
    case .cpu, .gpu, .memory, .disks, .battery:
      reserve("100%", font: value)
    case .sensors:
      reserve("100°C", font: value)
      reserve("9999 RPM", font: value)
    case .weather:
      reserve("100°F", font: value)
      for label in Self.weatherLabelTemplates {
        reserve(label, font: typography.small)
      }
    case .clock:
      reserve("00:00 AM", font: value)
    case .network, .overview:
      break
    }
    return width
  }

  /// Every label the Weather readout can show: its status labels plus the label for each
  /// `WeatherPoint.condition` (`MenuBarReadout.make` maps a few of those to adjectives).
  static let weatherLabelTemplates = [
    "Off", "Set location", "Updating", "Unavailable", "Unknown", "Sunny", "Clear",
    "Mostly clear", "Partly cloudy", "Cloudy", "Foggy", "Thunderstorms", "Sleet", "Snowy",
    "Rainy",
  ]

  private func columnWidth(_ item: MenuBarReadout) -> CGFloat {
    if let clock = item.clock {
      let font = stackedFont(item)
      return max(
        29,
        ceil(
          max(
            clockWidth(clock.first, font: font, stacked: true),
            clock.second.map { clockWidth($0, font: font, stacked: true) } ?? 0)))
    }
    return stackWidth(item)
  }

  override var segments: [MenuBarClickRouter.Segment] {
    // One hit zone covers the whole slot: a click opens the overall summary.
    [
      MenuBarClickRouter.Segment(
        module: .overview,
        frame: .init(x: 0, y: 0, width: bounds.width, height: bounds.height))
    ]
  }

  override func module(at x: CGFloat) -> Module? { .overview }

  // MARK: - Accessibility

  /// The item's accessibility label: the readout on screen with its value and rotation
  /// position, plus every elevated readout's band word, high first.
  func spokenSummary() -> String {
    let unavailable = self.unavailable
    let cycle = order.filter { !unavailable.contains($0) }
    guard let current = currentModule else { return "System overview" }
    guard let item = readouts.first(where: { $0.module == current }) else {
      return current.title
    }
    let position = (cycle.firstIndex(of: current) ?? 0) + 1
    var summary =
      "\(current.title) \(Self.spokenValue(item.value)), \(position) of \(max(1, cycle.count))"
    let elevated = cycle.filter { (bands[$0] ?? .none).isElevated }
      .sorted {
        let left = bands[$0] ?? .none
        let right = bands[$1] ?? .none
        if left != right { return left > right }
        return order.firstIndex(of: $0)! < order.firstIndex(of: $1)!
      }
    if !elevated.isEmpty {
      let attention = elevated.map { module -> String in
        let band = bands[module] ?? .none
        let value = readouts.first { $0.module == module }?.value
        let words = Self.bandWords(module, band)
        return
          value.map { "\(module.title) \(words), \(Self.spokenValue($0))" }
          ?? "\(module.title) \(words)"
      }.joined(separator: "; ")
      summary += ". Attention: \(attention)."
    }
    return summary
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

  private var leadingX: CGFloat { sidePadding + (paused ? 12 : 0) }
  private var iconCenter: NSPoint {
    .init(x: leadingX + CGFloat(RotateSlotMetrics.iconCenterX), y: bounds.midY)
  }

  /// Row centres sit 3.1 pt from the bar's edges, snapped to backing pixels (y 3 and 21
  /// at 1×).
  private func rowY(_ row: RotateDotRow, in bounds: NSRect) -> CGFloat {
    let y =
      row == .top
      ? bounds.height - CGFloat(RotateSlotMetrics.rowInset)
      : CGFloat(
        RotateSlotMetrics.rowInset)
    guard let context = NSGraphicsContext.current?.cgContext else { return y.rounded() }
    let device = context.convertToDeviceSpace(CGPoint(x: 0, y: y))
    return context.convertToUserSpace(CGPoint(x: 0, y: device.y.rounded())).y
  }

  // MARK: - Resting drawing

  override func draw(_ dirtyRect: NSRect) {
    // The cut animation's cover layer draws every mark; the view beneath stays empty so
    // the two never double up.
    guard cutView == nil else { return }
    let palette = MenuBarPalette.resolve(effectiveAppearance)
    let ink = RotateSlotPalette.resolve(appearance: effectiveAppearance, palette: palette)
    if paused {
      drawLine(
        "Ⅱ", in: .init(x: sidePadding, y: 0, width: 12, height: bounds.height),
        font: typography.fonts[.standard]!, color: palette.text, alpha: 1,
        shadow: palette.textShadow)
    }
    let x = leadingX
    guard bounds.width > x + CGFloat(RotateSlotMetrics.leadingColumn),
      bounds.height > 0,
      let current = currentModule
    else { return }
    let plan = currentPlan(for: current)
    drawRest(plan, in: bounds, leadingX: x, ink: ink)
    drawText(
      for: current, in: textRect(bounds), ink: ink, palette: palette, alpha: 1)
  }

  private func textRect(_ bounds: NSRect) -> NSRect {
    .init(
      x: leadingX + CGFloat(RotateSlotMetrics.leadingColumn), y: 0,
      width: textColumnWidth, height: bounds.height)
  }

  private func currentPlan(for current: Module) -> RotateSlotPlan {
    RotateSlotPlan.plan(
      order: order, unavailable: unavailable, current: current, bands: bands,
      increaseContrast: NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast)
  }

  private struct Mark {
    var kind: Kind
    var x: Double, y: Double
    var diameter: Double
    var fill: NSColor
    var alpha: Double
    enum Kind { case icon, dot, hidden }
  }

  /// Every readout's mark in one resting plan: the icon, each dot's visible member and
  /// the hidden members folded into an edge dot (at the edge, with zero opacity, so a cut
  /// can peel them out of it).
  private func marks(
    _ plan: RotateSlotPlan, in bounds: NSRect, leadingX: CGFloat, ink: RotateSlotPalette
  ) -> [Module: Mark] {
    var result: [Module: Mark] = [:]
    for dot in plan.dots {
      let (fill, alpha) = ink.dotFill(dot.color)
      let visible = dot.row == .top ? dot.members.last! : dot.members.first!
      let y = Double(rowY(dot.row, in: bounds))
      for member in dot.members {
        result[member] = Mark(
          kind: member == visible ? .dot : .hidden, x: leadingX + dot.x, y: y,
          diameter: dot.diameter, fill: fill, alpha: member == visible ? alpha : 0)
      }
    }
    result[plan.current] = Mark(
      kind: .icon, x: Double(iconCenter.x), y: Double(bounds.midY),
      diameter: RotateSlotMetrics.iconSize, fill: ink.ink, alpha: 1)
    return result
  }

  private func drawRest(
    _ plan: RotateSlotPlan, in bounds: NSRect, leadingX: CGFloat, ink: RotateSlotPalette,
    alpha: Double = 1
  ) {
    for dot in plan.dots {
      let (fill, dotAlpha) = ink.dotFill(dot.color)
      drawDisc(
        .init(x: leadingX + dot.x, y: rowY(dot.row, in: bounds)), diameter: dot.diameter,
        fill: fill, alpha: dotAlpha * alpha)
    }
    let band = bands[plan.current] ?? RotateBand.none
    drawModuleGlyph(
      plan.current, band: band, center: iconCenter, size: RotateSlotMetrics.iconSize,
      ink: ink, alpha: alpha)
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

  /// The Power glyph's low face: on battery at 20% or below the slot never shows a fuller
  /// battery than the number (round-6 Q12, as designed in the round-5 mockups). The
  /// readout carries the decision from the battery reading's power source
  /// (`RotateBandEngine.powerUsesLowFace`), so AC at a low level keeps the normal face.
  func powerLowFace(for module: Module) -> Bool {
    guard module == .battery else { return false }
    // An elevated Power band can only come from an on-battery reading, so a failed read
    // that keeps the band raised keeps the low face too.
    return readouts.first { $0.module == module }?.powerLowFace == true
      || bands[.battery]?.isElevated == true
  }

  private func drawModuleGlyph(
    _ module: Module, band: RotateBand, center: NSPoint, size: Double,
    ink: RotateSlotPalette, alpha: Double
  ) {
    guard
      let glyph = RotateGlyphs.glyph(for: module, powerLowFace: powerLowFace(for: module))
    else { return }
    RotateGlyphs.draw(
      glyph, center: center, size: size,
      color: ink.onColor(band).withAlphaComponent(CGFloat(alpha)))
  }

  // MARK: - Stacked label + value

  private func drawText(
    for module: Module, in rect: NSRect, ink: RotateSlotPalette, palette: MenuBarPalette,
    alpha: Double
  ) {
    guard let item = readouts.first(where: { $0.module == module }) else { return }
    let band = bands[module] ?? RotateBand.none
    let valueColor = ink.onColor(band)
    let height = min(24, rect.height)
    let bottom = floor(rect.midY - height / 2)
    let split = item.secondary == nil ? height * 0.55 : height / 2
    if let clock = item.clock {
      drawClock(
        palette: palette,
        clock.first,
        in: .init(x: rect.minX, y: bottom + split, width: rect.width, height: height - split),
        font: stackedFont(item), color: palette.text, stacked: true)
      if let second = clock.second {
        drawClock(
          palette: palette,
          second, in: .init(x: rect.minX, y: bottom, width: rect.width, height: split),
          font: stackedFont(item), color: palette.text, stacked: true)
      }
      return
    }
    if item.isNetwork {
      networkText(
        palette: palette,
        item.value,
        in: .init(x: rect.minX, y: bottom + split, width: rect.width, height: height - split),
        font: stackedFont(item))
      networkText(
        palette: palette,
        item.secondary ?? "↓ —",
        in: .init(x: rect.minX, y: bottom, width: rect.width, height: split),
        font: stackedFont(item))
      return
    }
    drawLine(
      item.label,
      in: .init(x: rect.minX, y: bottom + split, width: rect.width, height: height - split),
      font: typography.small, color: palette.text, alpha: alpha, shadow: palette.textShadow)
    drawLine(
      item.value, in: .init(x: rect.minX, y: bottom, width: rect.width, height: split),
      font: stackedFont(item), color: valueColor, alpha: alpha, shadow: palette.textShadow)
  }

  private func drawLine(
    _ value: String, in rect: NSRect, font: NSFont, color: NSColor, alpha: Double,
    shadow: NSShadow?
  ) {
    guard alpha > 0.003 else { return }
    var attributes: [NSAttributedString.Key: Any] = [.font: font]
    if let shadow { attributes[.shadow] = shadow }
    attributes[.foregroundColor] = color.withAlphaComponent(CGFloat(alpha))
    let extent = size(value, font: font)
    (value as NSString).draw(
      at: .init(x: rect.minX, y: floor(rect.midY - extent.height / 2)),
      withAttributes: attributes)
  }

  // MARK: - Cut animation

  private static let advanceDuration = 0.26
  private static let wrapDuration = 0.22
  static let advanceFrames = 14
  static let wrapFrames = 12

  private func playCut(_ cut: RotateCut) {
    interruptCut()
    let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
    guard scale > 0, bounds.width > 0, bounds.height > 0 else {
      needsDisplay = true
      return
    }
    guard let images = renderCutFrames(cut, scale: scale) else {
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
  func renderCutFrames(_ cut: RotateCut, scale: CGFloat) -> [CGImage]? {
    let frames = cut.wraps ? Self.wrapFrames : Self.advanceFrames
    var images: [CGImage] = []
    for index in 0...frames {
      let progress = Double(index) / Double(frames)
      if let image = renderCutFrame(cut, progress: progress, scale: scale) {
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

  private func renderCutFrame(_ cut: RotateCut, progress: Double, scale: CGFloat) -> CGImage? {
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
      drawCut(cut, progress: progress, appearance: appearance)
    }
    NSGraphicsContext.current = saved
    return rep.cgImage
  }

  private func drawCut(_ cut: RotateCut, progress t: Double, appearance: NSAppearance) {
    guard
      readouts.contains(where: { $0.module == cut.from }),
      readouts.contains(where: { $0.module == cut.to })
    else { return }
    let palette = MenuBarPalette.resolve(appearance)
    let ink = RotateSlotPalette.resolve(appearance: appearance, palette: palette)
    let leadingX = self.leadingX
    let bounds = self.bounds
    let contrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
    let planFrom = RotateSlotPlan.plan(
      order: order, unavailable: unavailable, current: cut.from, bands: bands,
      increaseContrast: contrast)
    let planTo = RotateSlotPlan.plan(
      order: order, unavailable: unavailable, current: cut.to, bands: bands,
      increaseContrast: contrast)
    let eased = Self.ease(t)
    if cut.wraps {
      // The wrap (last → first) crossfades in place; nothing travels.
      drawRest(planFrom, in: bounds, leadingX: leadingX, ink: ink, alpha: 1 - eased)
      drawRest(planTo, in: bounds, leadingX: leadingX, ink: ink, alpha: eased)
    } else {
      drawAdvance(planFrom, planTo, eased: eased, in: bounds, leadingX: leadingX, ink: ink)
    }
    // Label and value crossfade 52 ms at 40–60% of the time, inside the glyph swap.
    let textMix = Self.smoothstep(0.4, 0.6, t)
    if textMix < 1 {
      drawText(
        for: cut.from, in: textRect(bounds), ink: ink, palette: palette, alpha: 1 - textMix)
    }
    if textMix > 0 {
      drawText(
        for: cut.to, in: textRect(bounds), ink: ink, palette: palette, alpha: textMix)
    }
  }

  private struct MovingMark {
    var module: Module
    var dot: Mark
    /// Icon-ness: 1 is the full glyph, 0 the waiting dot.
    var iconness: Double
    var center: NSPoint
  }

  /// The advance cut: the outgoing icon rises and shrinks into the top row's rightmost
  /// slot while the bottom row's leftmost dot rises and grows into the icon, glyph and
  /// disc crossfading between 35% and 65% of the eased progress. Other dots stay still
  /// (up to five readouts); with capped rows the edge dot stays in its slot and only
  /// recolours while readouts peel out of it or merge into it. A faithful port of the
  /// approved renderer's `drawAdvance`.
  private func drawAdvance(
    _ from: RotateSlotPlan, _ to: RotateSlotPlan, eased e: Double, in bounds: NSRect,
    leadingX: CGFloat, ink: RotateSlotPalette
  ) {
    let before = marks(from, in: bounds, leadingX: leadingX, ink: ink)
    let after = marks(to, in: bounds, leadingX: leadingX, ink: ink)
    var moving: [MovingMark] = []

    // The edge (overflow) dots are owned by their slot, not by a readout: they stay put
    // and interpolate size, colour and opacity while their membership changes. Members
    // hidden inside an edge in one plan start or end there, so they can peel out of and
    // merge into the slot-owned dot.
    var owned: [Module: (from: Mark?, to: Mark?)] = [:]
    for row in [RotateDotRow.top, .bottom] {
      guard
        let a = from.edgeDot(in: row), let b = to.edgeDot(in: row),
        abs(a.x - b.x) < 0.000001, a.isEdge || b.isEdge
      else { continue }
      let (fillA, alphaA) = ink.dotFill(a.color)
      let (fillB, alphaB) = ink.dotFill(b.color)
      let y = rowY(row, in: bounds)
      let center = NSPoint(x: leadingX + a.x, y: y)
      drawDisc(
        center, diameter: Self.lerp(a.diameter, b.diameter, e),
        fill: fillA == fillB ? fillA : Self.mix(fillA, fillB, e),
        alpha: Self.lerp(alphaA, alphaB, e))
      let edgeMark = Mark(
        kind: .dot, x: Double(center.x), y: Double(y), diameter: a.diameter, fill: fillA,
        alpha: alphaA)
      let other = Mark(
        kind: .dot, x: Double(center.x), y: Double(y), diameter: b.diameter, fill: fillB,
        alpha: alphaB)
      for member in a.members { owned[member, default: (nil, nil)].from = edgeMark }
      for member in b.members { owned[member, default: (nil, nil)].to = other }
    }

    let keys = Set(before.keys).union(after.keys)
    for key in keys.sorted(by: { $0.rawValue < $1.rawValue }) {
      guard let a = before[key], let b = after[key] else { continue }
      if let ownership = owned[key] {
        if ownership.from != nil && ownership.to != nil { continue }
        if let start = ownership.from, b.kind == .dot {
          // A readout peeling out of the edge: from half size and 0% opacity at the
          // edge to its own dot one slot in.
          let x = Self.lerp(start.x, b.x, e)
          let y = Self.lerp(start.y, b.y, e)
          drawDisc(
            .init(x: x, y: y), diameter: Self.lerp(b.diameter * 0.5, b.diameter, e),
            fill: b.fill, alpha: b.alpha * e)
          continue
        }
        if let end = ownership.to, a.kind == .dot {
          // A readout merging into the edge: it slides onto the slot and fades.
          let x = Self.lerp(a.x, end.x, e)
          let y = Self.lerp(a.y, end.y, e)
          drawDisc(
            .init(x: x, y: y), diameter: Self.lerp(a.diameter, a.diameter * 0.5, e),
            fill: a.fill, alpha: a.alpha * (1 - e))
          continue
        }
      }
      let x = Self.lerp(a.x, b.x, e)
      let y = Self.lerp(a.y, b.y, e)
      if a.kind == .icon && b.kind == .icon {
        moving.append(MovingMark(module: key, dot: b, iconness: 1, center: .init(x: x, y: y)))
      } else if a.kind == .icon {
        // Outgoing: up into the top row.
        moving.append(MovingMark(module: key, dot: b, iconness: 1 - e, center: .init(x: x, y: y)))
      } else if b.kind == .icon {
        // Incoming: up from the bottom row.
        moving.append(MovingMark(module: key, dot: a, iconness: e, center: .init(x: x, y: y)))
      } else {
        // Plain dots interpolate size, colour and opacity in place.
        let alphaA = a.alpha
        let alphaB = b.alpha
        drawDisc(
          .init(x: x, y: y), diameter: Self.lerp(a.diameter, b.diameter, e),
          fill: a.fill == b.fill ? a.fill : Self.mix(a.fill, b.fill, e),
          alpha: Self.lerp(alphaA, alphaB, e))
      }
    }

    for mark in moving {
      drawMorph(mark, ink: ink)
    }
  }

  /// One readout morphing between its dot and the 13 pt glyph. The glyph grows from the
  /// dot size to the icon while a small disc (growing to 6 pt) carries the colour blend;
  /// glyph and disc crossfade between 35% and 65% of the eased progress.
  private func drawMorph(_ mark: MovingMark, ink: RotateSlotPalette) {
    let u = mark.iconness
    let glyphAlpha = Self.smoothstep(0.35, 0.65, u)
    let band = bands[mark.module] ?? RotateBand.none
    if glyphAlpha < 1 {
      let discAlpha =
        (1 - glyphAlpha) * Self.lerp(mark.dot.kind == .hidden ? 0 : mark.dot.alpha, 1, u)
      drawDisc(
        mark.center, diameter: Self.lerp(mark.dot.diameter, 6, u),
        fill: Self.mix(mark.dot.fill, ink.onColor(band), u), alpha: discAlpha)
    }
    if glyphAlpha > 0.003 {
      drawModuleGlyph(
        mark.module, band: band, center: mark.center,
        size: Self.lerp(mark.dot.diameter, RotateSlotMetrics.iconSize, u), ink: ink,
        alpha: glyphAlpha)
    }
  }

  // MARK: - Interpolation

  /// The approved advance easing: CSS ease-in-out, cubic-bezier(0.42, 0, 0.58, 1),
  /// symmetric so the two marks leave and arrive together.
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
