import AppKit
import TinyStatsCore

/// Rotate-slot module glyphs, ported from the approved round-6c icon family
/// ("B · default set": family B with Sensors T1, Weather W1 and GPU G2). The glyphs are
/// drawn in code as template shapes in a 13 × 13 pt box where box-local integer
/// coordinates are 1× pixel centres: a 1 pt stroke is centred on an integer and solid
/// fills have half-integer edges, so one drawing snaps at 1×, 2× and 3×. These glyphs
/// are used only by the Rotate slot; Separate/One and the app windows keep their
/// existing symbols.
@MainActor enum RotateGlyphs {
  enum Glyph: Equatable, Sendable {
    case cpu, gpu, mem, ssd, net, temp, bat75, bat25, time, wx
  }

  /// The glyph for a module. Power is the only state-dependent face: on battery at
  /// 20% or below the slot never shows a fuller battery than the number.
  static func glyph(for module: Module, powerLowFace: Bool) -> Glyph? {
    switch module {
    case .cpu: .cpu
    case .gpu: .gpu
    case .memory: .mem
    case .disks: .ssd
    case .network: .net
    case .sensors: .temp
    case .battery: powerLowFace ? .bat25 : .bat75
    case .clock: .time
    case .weather: .wx
    case .overview: nil
    }
  }

  /// Draws the glyph centred in a `size` pt square at `center`, tinted with `color`.
  /// `size` is 13 pt at rest; the advance animation scales it between the dot and icon
  /// sizes, exactly as the approved renderer does.
  static func draw(_ glyph: Glyph, center: NSPoint, size: Double, color: NSColor) {
    guard size > 0, let context = NSGraphicsContext.current?.cgContext else { return }
    context.saveGState()
    // Work in the glyph's own y-down box, as the reference geometry is specified.
    context.translateBy(x: center.x - size / 2, y: center.y + size / 2)
    context.scaleBy(x: size / 13, y: -size / 13)
    color.setStroke()
    color.setFill()
    drawBody(glyph)
    context.restoreGState()
  }

  // MARK: - Body drawing (box-local points, y down)

  private static func drawBody(_ glyph: Glyph) {
    switch glyph {
    case .cpu:
      // Die with two pins per side, aligned with the die edges; a small solid core.
      strokeRect(x: 3, y: 3, width: 7, height: 7, radius: 1.5)
      fillRect(x: 4.5, y: 4.5, width: 4, height: 4, radius: 0.8)
      strokeSegments([
        (5, 1, 5, 2), (8, 1, 8, 2), (5, 11, 5, 12), (8, 11, 8, 12),
        (1, 5, 2, 5), (1, 8, 2, 8), (11, 5, 12, 5), (11, 8, 12, 8),
      ])
    case .gpu:
      // G2: the old stacked-layers metaphor redrawn flat, no 45° edges.
      strokeSegments([(3, 2, 10, 2), (2, 4, 11, 4)])
      strokeRect(x: 1, y: 6, width: 11, height: 5, radius: 1.5)
    case .mem:
      // Stick with two chips and four legs around a centre notch.
      strokeRect(x: 1, y: 3, width: 11, height: 5, radius: 1)
      fillRect(x: 2.5, y: 4.5, width: 3, height: 2, radius: 0.5)
      fillRect(x: 7.5, y: 4.5, width: 3, height: 2, radius: 0.5)
      strokeSegments([(2, 9, 2, 10), (4, 9, 4, 10), (9, 9, 9, 10), (11, 9, 11, 10)])
    case .ssd:
      // Drive with a slot and a small activity light.
      strokeRect(x: 1, y: 3, width: 11, height: 7, radius: 2)
      strokeSegments([(3, 8, 6, 8)])
      fillEllipse(x: 9.5, y: 7.5, radius: 1)
    case .net:
      // Up/down arrows: the readout is a rate pair.
      strokePolylines([
        [(4, 11), (4, 2)],
        [(1.5, 4.5), (4, 2), (6.5, 4.5)],
        [(9, 2), (9, 11)],
        [(6.5, 8.5), (9, 11), (11.5, 8.5)],
      ])
    case .temp:
      // T1: narrow tube (walls on columns 5 and 7), ring bulb, solid 3 × 3 mercury.
      strokeThermometer(tubeHalfWidth: 1, bulbRadius: 3, top: 1, center: (6, 9))
      fillRect(x: 5.5, y: 3.5, width: 1, height: 4, radius: 0.5)
      fillEllipse(x: 6, y: 9, radius: 1.5)
      strokeSegments([(9, 2, 10, 2), (9, 4, 10, 4)])
    case .bat75:
      // Body with a nub; a 5 pt level bar (75%).
      strokeRect(x: 1, y: 4, width: 10, height: 5, radius: 1.5)
      fillRect(x: 11.5, y: 5.5, width: 1, height: 2, radius: 0.5)
      fillRect(x: 2.5, y: 5.5, width: 5, height: 2, radius: 0.5)
    case .bat25:
      // The low face: the same body with a 2 pt level bar (25%).
      strokeRect(x: 1, y: 4, width: 10, height: 5, radius: 1.5)
      fillRect(x: 11.5, y: 5.5, width: 1, height: 2, radius: 0.5)
      fillRect(x: 2.5, y: 5.5, width: 2, height: 2, radius: 0.5)
    case .time:
      // Dial with an L of hands meeting near the pixel-corner optical centre.
      strokeEllipse(x: 6.5, y: 6.5, radius: 5.5)
      strokePolylines([[(6, 3.5), (6, 7), (8.5, 7)]])
    case .wx:
      // W1: one closed cloud outline, three lobes on a flat base.
      strokeCloud(lobes: [(3, 8, 2), (7, 6, 3), (10, 8, 2)], base: 10)
    }
  }

  // MARK: - Primitives (1 pt strokes, round caps and joins)

  private static func configureStroke(_ path: NSBezierPath) {
    path.lineWidth = 1
    path.lineCapStyle = .round
    path.lineJoinStyle = .round
  }

  private static func strokeRect(
    x: Double, y: Double, width: Double, height: Double, radius: Double
  ) {
    stroke(
      NSBezierPath(
        roundedRect: .init(x: x, y: y, width: width, height: height), xRadius: radius,
        yRadius: radius))
  }

  private static func fillRect(x: Double, y: Double, width: Double, height: Double, radius: Double)
  {
    NSBezierPath(
      roundedRect: .init(x: x, y: y, width: width, height: height), xRadius: radius, yRadius: radius
    )
    .fill()
  }

  private static func strokeSegments(_ segments: [(Double, Double, Double, Double)]) {
    let path = NSBezierPath()
    for (x1, y1, x2, y2) in segments {
      path.move(to: .init(x: x1, y: y1))
      path.line(to: .init(x: x2, y: y2))
    }
    stroke(path)
  }

  private static func strokePolylines(_ lines: [[(Double, Double)]]) {
    let path = NSBezierPath()
    for line in lines {
      guard let first = line.first else { continue }
      path.move(to: .init(x: first.0, y: first.1))
      for point in line.dropFirst() {
        path.line(to: .init(x: point.0, y: point.1))
      }
    }
    stroke(path)
  }

  private static func strokeEllipse(x: Double, y: Double, radius: Double) {
    stroke(
      NSBezierPath(
        ovalIn: .init(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2)))
  }

  private static func fillEllipse(x: Double, y: Double, radius: Double) {
    NSBezierPath(ovalIn: .init(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2))
      .fill()
  }

  private static func stroke(_ path: NSBezierPath) {
    configureStroke(path)
    path.stroke()
  }

  /// The T1 thermometer outline: a tube of half-width `tubeHalfWidth` around the centre
  /// column, a round top and a bulb ring of `bulbRadius`, ported from the reference
  /// `thermoAt` generator.
  private static func strokeThermometer(
    tubeHalfWidth: Double, bulbRadius: Double, top: Double, center: (x: Double, y: Double)
  ) {
    let jointY = center.y - (bulbRadius * bulbRadius - tubeHalfWidth * tubeHalfWidth).squareRoot()
    let left = center.x - tubeHalfWidth
    let right = center.x + tubeHalfWidth
    let path = NSBezierPath()
    path.move(to: .init(x: left, y: jointY))
    path.line(to: .init(x: left, y: top + tubeHalfWidth))
    appendArc(
      path, center: .init(x: center.x, y: top + tubeHalfWidth), radius: tubeHalfWidth,
      from: .init(x: left, y: top + tubeHalfWidth), to: .init(x: right, y: top + tubeHalfWidth),
      sweepIncreasing: true)
    path.line(to: .init(x: right, y: jointY))
    appendArc(
      path, center: .init(x: center.x, y: center.y), radius: bulbRadius,
      from: .init(x: right, y: jointY), to: .init(x: left, y: jointY), sweepIncreasing: true)
    path.close()
    stroke(path)
  }

  /// The W1 cloud: circle lobes left to right, tangent to a flat base, joined at their
  /// upper intersections, ported from the reference `cloudPath` generator so the lobes
  /// can be retuned without hand-editing arcs.
  private static func strokeCloud(lobes: [(x: Double, y: Double, r: Double)], base: Double) {
    func upperIntersection(
      _ a: (x: Double, y: Double, r: Double), _ b: (x: Double, y: Double, r: Double)
    ) -> NSPoint {
      let dx = b.x - a.x
      let dy = b.y - a.y
      let distance = (dx * dx + dy * dy).squareRoot()
      let along = (a.r * a.r - b.r * b.r + distance * distance) / (2 * distance)
      let height = (a.r * a.r - along * along).squareRoot()
      let midX = a.x + along * dx / distance
      let midY = a.y + along * dy / distance
      let first = NSPoint(x: midX + height * dy / distance, y: midY - height * dx / distance)
      let second = NSPoint(x: midX - height * dy / distance, y: midY + height * dx / distance)
      return first.y < second.y ? first : second
    }
    let path = NSBezierPath()
    path.move(to: .init(x: lobes.first!.x, y: base))
    path.line(to: .init(x: lobes.last!.x, y: base))
    var previous = NSPoint(x: lobes.last!.x, y: base)
    for index in stride(from: lobes.count - 1, through: 0, by: -1) {
      let lobe = lobes[index]
      let end =
        index > 0 ? upperIntersection(lobe, lobes[index - 1]) : NSPoint(x: lobe.x, y: base)
      appendArc(
        path, center: .init(x: lobe.x, y: lobe.y), radius: lobe.r, from: previous, to: end,
        sweepIncreasing: false)
      previous = end
    }
    path.close()
    stroke(path)
  }

  /// Appends the arc from `from` to `to` around `center`, going in increasing-angle
  /// direction (`sweepIncreasing`, the SVG sweep-1 flag) or decreasing; the direction
  /// alone determines the span, so no separate large-arc flag is needed.
  private static func appendArc(
    _ path: NSBezierPath, center: NSPoint, radius: Double, from: NSPoint, to: NSPoint,
    sweepIncreasing: Bool
  ) {
    func degrees(_ point: NSPoint) -> CGFloat {
      atan2(CGFloat(point.y) - center.y, CGFloat(point.x) - center.x) * 180 / .pi
    }
    let start = degrees(from)
    var end = degrees(to)
    if sweepIncreasing {
      while end <= start { end += 360 }
      path.appendArc(
        withCenter: center, radius: radius, startAngle: start, endAngle: end, clockwise: false)
    } else {
      while end >= start { end -= 360 }
      path.appendArc(
        withCenter: center, radius: radius, startAngle: start, endAngle: end, clockwise: true)
    }
  }
}
