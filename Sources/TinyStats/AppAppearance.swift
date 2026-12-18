import AppKit
import TinyStatsCore

extension CPUCoreKind {
  var chartColor: NSColor {
    SystemStyle.core(self)
  }
  var chartTitle: String { self == .unknown ? "Unclassified" : title }
}

extension AppTheme {
  /// Apply to TinyStats content windows, never to macOS's menu bar hosting window.
  var nativeAppearance: NSAppearance? {
    switch self {
    case .system: nil
    case .light: NSAppearance(named: .aqua)
    case .dark: NSAppearance(named: .darkAqua)
    }
  }
}

/// Shared template glyphs: detached native items versus readouts inside a single item.
@MainActor enum MenuBarLayoutIcons {
  static func control(includeRotate: Bool = false) -> NSSegmentedControl {
    let titles = includeRotate ? ["Separate", "One", "Intelligent"] : ["Separate", "One"]
    let images =
      [image(separate: true), image(separate: false)] + (includeRotate ? [rotateImage()] : [])
    let control = NSSegmentedControl(
      images: images, trackingMode: .selectOne, target: nil, action: nil)
    control.controlSize = .small
    control.segmentStyle = .rounded
    for (index, title) in titles.enumerated() {
      control.setWidth(34, forSegment: index)
      control.setToolTip(title, forSegment: index)
    }
    control.setAccessibilityLabel("Menu bar layout")
    return control
  }

  private static func image(separate: Bool) -> NSImage {
    let image = NSImage(size: .init(width: 21, height: 14), flipped: false) { _ in
      NSColor.black.setFill()
      NSColor.black.setStroke()
      if separate {
        for x in [1.0, 8.0, 15.0] {
          NSBezierPath(
            roundedRect: .init(x: x, y: 2, width: 5, height: 10), xRadius: 1.5, yRadius: 1.5
          ).fill()
        }
      } else {
        let outline = NSBezierPath(
          roundedRect: .init(x: 0.5, y: 1.5, width: 20, height: 11), xRadius: 2.5, yRadius: 2.5)
        outline.lineWidth = 1
        outline.stroke()
        for x in [4.0, 9.0, 14.0] {
          NSBezierPath(
            roundedRect: .init(x: x, y: 4, width: 3, height: 6), xRadius: 0.5, yRadius: 0.5
          ).fill()
        }
      }
      return true
    }
    image.isTemplate = true
    image.accessibilityDescription = separate ? "Separate" : "One"
    return image
  }

  /// The Intelligent glyph: one slot with a slim vertical position rail at the leading
  /// edge and a full-height face.
  private static func rotateImage() -> NSImage {
    let image = NSImage(size: .init(width: 21, height: 14), flipped: false) { _ in
      NSColor.black.setFill()
      let outline = NSBezierPath(
        roundedRect: .init(x: 0.5, y: 1.5, width: 20, height: 11), xRadius: 2.5, yRadius: 2.5)
      outline.lineWidth = 1
      outline.stroke()
      NSBezierPath(
        roundedRect: .init(x: 3.4, y: 4.5, width: 4.6, height: 5), xRadius: 1, yRadius: 1
      ).fill()
      for y in [4.3, 6.4, 8.5] {
        NSBezierPath(ovalIn: .init(x: 9.4, y: y, width: 1.7, height: 1.7)).fill()
      }
      NSBezierPath(
        roundedRect: .init(x: 12.4, y: 4.5, width: 4.8, height: 5), xRadius: 1, yRadius: 1
      ).stroke()
      return true
    }
    image.isTemplate = true
    image.accessibilityDescription = "Intelligent"
    return image
  }
}

/// Production readout dimensions with preview-only native-item gaps and boundary outlines.
@MainActor final class MenuBarPreviewView: NSView {
  private(set) var renderers: [MenuBarReadoutView] = []
  private(set) var preferredWidth: CGFloat = 0
  static let nativeItemGap: CGFloat = 9
  /// Keep preview ink clear of its outline without changing production readout geometry.
  private static let outlineInset: CGFloat = 1.5
  func update(
    groups: [[MenuBarReadout]], paused: Bool, height: CGFloat, weight: MenuBarWeight = .regular,
    layout: MenuBarLayoutKind = .separate
  ) {
    // The Intelligent slot is its own renderer over the whole single group.
    let rotating = layout == .rotate && groups.count == 1
    if renderers.count != groups.count || rotating != (renderers.first is RotateSlotView) {
      for renderer in renderers { renderer.removeFromSuperview() }
      renderers = groups.map { _ in
        let view: MenuBarReadoutView = rotating ? RotateSlotView() : MenuBarReadoutView()
        addSubview(view)
        return view
      }
    }
    var x: CGFloat = 0
    for (index, pair) in zip(renderers, groups).enumerated() {
      let (renderer, readings) = pair
      if index > 0 { x += Self.nativeItemGap }
      x += Self.outlineInset
      renderer.weight = weight
      renderer.readouts = readings
      renderer.paused = paused
      if let renderer = renderer as? RotateSlotView {
        renderer.bands = rotatePreviewBands
      }
      renderer.frame = .init(
        x: x, y: max(0, (36 - height) / 2), width: renderer.preferredWidth, height: height)
      renderer.needsDisplay = true
      x += renderer.preferredWidth + Self.outlineInset
    }
    preferredWidth = x
    needsDisplay = true
  }
  /// Live band evaluation for the static Intelligent preview, supplied by the settings host.
  var rotatePreviewBands: [Module: RotateBand] = [:] {
    didSet {
      for renderer in renderers {
        (renderer as? RotateSlotView)?.bands = rotatePreviewBands
        renderer.needsDisplay = true
      }
    }
  }
  override func draw(_ dirtyRect: NSRect) {
    NSColor.labelColor.withAlphaComponent(0.06).setStroke()
    for renderer in renderers {
      let outline = NSBezierPath(
        roundedRect: renderer.frame.insetBy(dx: 0.5 - Self.outlineInset, dy: 0.5),
        xRadius: 4, yRadius: 4)
      outline.lineWidth = 1
      outline.stroke()
    }
  }
}
