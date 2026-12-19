import AppKit
import Testing

@testable import TinyStats
@testable import TinyStatsCore

private let timedCuts = 20
/// Upper bound for one cut's frame set at 3×. The tight per-face trailing layout narrows
/// the fixed slot to 108 pt with nine readouts, so advance cuts measure 1,416,960 bytes;
/// 1.5 MiB keeps bounded frame memory enforced with headroom for font-metric variation.
private let frameSetByteBudget = 1_572_864  // 1.5 MiB

private func milliseconds(_ duration: Duration) -> Double {
  let parts = duration.components
  return Double(parts.seconds) * 1_000 + Double(parts.attoseconds) / 1e15
}

/// Synthetic cost of rendering one cut's frame set offscreen. It times only
/// `renderCutFrames`; layer setup, compositing and the real menu bar are not involved.
/// The table is written to `TINYSTATS_ROTATE_COST_OUT` when set. Only upper budgets are
/// asserted.
@Test @MainActor func rotateCutCostStaysWithinBudgets() throws {
  _ = NSApplication.shared
  let clock = ContinuousClock()
  var table = [
    "| Scale | Readouts | Cut | Appearance | Frames | Pixels | Median ms/cut | p95 ms/cut "
      + "| Median ms/frame | Frame-set bytes |",
    "| ---: | ---: | --- | --- | ---: | --- | ---: | ---: | ---: | ---: |",
  ]
  for scale in [1, 2, 3] as [CGFloat] {
    for readouts in [rotateFiveReadouts(), rotateReadouts()] {
      for wraps in [false, true] {
        for appearance in [NSAppearance.Name.aqua, .darkAqua] {
          let view = slotView(appearance: appearance, readouts: readouts)
          let modules = readouts.compactMap(\.module)
          let middle = modules.count / 2
          let cut = RotateCut(
            from: wraps ? modules[modules.count - 1] : modules[middle - 1],
            to: wraps ? modules[0] : modules[middle], wraps: wraps)
          let kind = wraps ? "wrap" : "advance"
          let name = appearance == .aqua ? "aqua" : "darkAqua"
          let label: Comment = "\(scale)x, \(modules.count) readouts, \(kind), \(name)"

          _ = try #require(view.renderCutFrames(cut, scale: scale))  // warm-up
          var times: [Double] = []
          var images: [CGImage] = []
          for _ in 0..<timedCuts {
            var rendered: [CGImage]?
            let elapsed = clock.measure {
              autoreleasepool { rendered = view.renderCutFrames(cut, scale: scale) }
            }
            images = try #require(rendered)
            times.append(milliseconds(elapsed))
          }
          times.sort()
          let median = (times[timedCuts / 2 - 1] + times[timedCuts / 2]) / 2
          // Nearest-rank 95th percentile.
          let p95 = times[Int((Double(timedCuts) * 0.95).rounded(.up)) - 1]
          let bytes = images.reduce(0) { $0 + $1.bytesPerRow * $1.height }
          let width = Int((view.bounds.width * scale).rounded())
          let height = Int((view.bounds.height * scale).rounded())

          #expect(images.count == (wraps ? 13 : 15), label)
          #expect(images.allSatisfy { $0.width == width && $0.height == height }, label)
          if scale == 3 { #expect(bytes <= frameSetByteBudget, label) }
          #expect(p95 < 50, label)

          table.append(
            String(
              format: "| %.0f | %d | %@ | %@ | %d | %d×%d | %.2f | %.2f | %.3f | %d |",
              Double(scale), modules.count, kind, name, images.count, width, height, median,
              p95, median / Double(images.count), bytes))
        }
      }
    }
  }
  let output = table.joined(separator: "\n") + "\n"
  print(output)
  if let path = ProcessInfo.processInfo.environment["TINYSTATS_ROTATE_COST_OUT"] {
    try output.write(toFile: path, atomically: true, encoding: .utf8)
  }
}

@Test @MainActor func rotateCutCostInterruptReleasesTheCover() throws {
  let view = slotView(appearance: .aqua, animatesCuts: true)
  view.tick(now: RotateAdvancer.dwell, clockOnly: false)
  _ = try #require(view.cutCover)
  view.interruptCut()
  #expect(view.cutCover == nil)
}
