# Performance

TinyStats aims to be a low-overhead menu bar monitor: one shared collection timer, power-aware cadence, work only for visible pages, and no routine network requests unless you opt in to a feature that needs them. Numeric history saving is on by default (you can turn it off); it stays local and bounded.

## How to measure

Build the app, then use the benchmark harness:

```sh
scripts/build-app.sh --universal
python3 scripts/benchmark-app.py --warmup 15 --duration 60 --output build/closed.json
python3 scripts/benchmark-app.py --warmup 15 --duration 60 --preview --output build/open.json
# Requests a normal close after 10 s; allow settling before sampling.
python3 scripts/benchmark-app.py --after-close --warmup 30 --duration 30 --output build/after-close.json
# Settings workloads: --settings opens Menu Bar, --settings-general opens General.
python3 scripts/benchmark-app.py --settings-general --warmup 30 --duration 60
```

The harness creates an isolated, local-only preferences suite (stacked CPU/memory/network readouts at a 2-second cadence by default), launches the actual `.app` executable, and terminates only its own child process. It reports:

- **CPU** as a percentage of one core, from libproc Mach CPU ticks converted with the queried timebase.
- **RSS** (resident set size), which includes resident shared framework and code pages.
- **Physical footprint** (`ri_phys_footprint`), macOS's per-process memory accounting. RSS and footprint are reported separately and are not interchangeable.
- **Idle wakeups** per second and **bytes written** by the process.

Run `python3 scripts/benchmark-app.py --help` for other workloads (menu bar styles, History, Weather, clocks, rules and more). For meaningful numbers, keep the bundle fixed, avoid other builds or tests during the run, and do not interact with the app while sampling.

## Intelligent (formerly Rotate) vs One menu-bar workload

This compares the Intelligent layout (one status item that moves through the readouts about every 4 s, pre-rendering 13–15 full-face frames on the main thread for each cut) with the One layout (the same readouts side by side in one status item). The CLI flag keeps its historical name `--menubar-rotate`, and the persisted layout raw value remains `"rotate"` for 0.39.x compatibility. Quit any running TinyStats first, build once, then measure both with the same bundle:

```sh
scripts/build-app.sh --universal
python3 scripts/benchmark-app.py --menubar-rotate --warmup 15 --duration 60 --output build/menubar-rotate.json
python3 scripts/benchmark-app.py --menubar-one --warmup 15 --duration 60 --output build/menubar-one.json
```

Both flags seed CPU, GPU, Memory, Disks, Network, Sensors, Battery and Time with default stacked styles, standard size and regular weight; One uses those seeded styles, while Intelligent ignores per-module styles/fonts and renders its purpose-built faces with the seeded regular weight. The seeded settings differ only in `menuBarLayout: "rotate"` (the legacy raw value for Intelligent). Weather stays off. Both are closed-popover workloads, so they cannot be combined with window or Settings workloads, or with `--menubar-mixed`, `--battery-formats`, `--clock-formats` or `--clock-graphics`.

In the two JSON files, first check that `menubar_layout` is `rotate` (Intelligent) and `one` respectively and that `executable_sha256` matches. Then compare:

- `cpu_percent_one_core`
- `idle_wakeups_per_second`
- `footprint_mib_after` and `footprint_mib_peak` (also `rss_mib_median` and `rss_mib_peak`)

Caveats:

- The harness uses isolated preferences. One run of each on one machine is indicative only; repeat and alternate the order before reading much into a small difference.
- Do not interact with the Mac during a run. A pointer resting over the status item, or an open summary, pauses rotation.
- Keep the status item visible (not hidden by a crowded menu bar or the notch) and the display awake. The harness does not verify either, or that any cut happened.
- Turn Reduce Motion off yourself before measuring cut cost: with it on, Intelligent switches readouts without cut frames. Use the same power source and Low Power Mode setting for both runs.
- Intelligent skips readouts that have no reading, such as Battery on a desktop Mac. Battery on a laptop renders its enlarged icon face; a desktop shows the plug/AC state.
- Do not compare process CPU with figures from before 0.29.0 (see the erratum below).

## Recent observations

Single Release runs on an Apple M4 Mac (arm64), 0.35.x builds, with eight mixed menu bar readouts at a 2-second cadence, History saving on with a fresh store, and online features off:

| Build / scenario | CPU (% of one core) | Median RSS | Peak footprint | Writes during sampling |
| --- | ---: | ---: | ---: | ---: |
| 0.35.4, popover closed (30 s warm-up + 30 s) | 1.28% | 81.6 MiB | 20.7 MiB | 0 B |
| 0.35.5, after opening and closing a popover (20 s + 15 s) | 1.14% | 98.9 MiB | 38.6 MiB | 0 B |

The 0.35.4 universal app was 9.2 MB. With the minimal default readouts, the earliest builds measured roughly 0.02–0.04% of one core and a ~15 MiB fresh-launch footprint; the mixed eight-readout workload above is much heavier than the defaults.

## CPU measurement erratum (0.29.0)

Before 0.29.0, process/self CPU percentages derived from rusage/libproc treated Mach absolute ticks as nanoseconds. On Apple Silicon (timebase 125/3) that understated CPU by about 41.67×. Machine-wide CPU ratios, RSS, physical footprint, writes and timings were unaffected. The C collectors and both Python benchmark samplers now convert using the queried timebase, with conversion/saturation regressions. Do not compare pre-0.29.0 process CPU figures with current ones.

## Caveats and open work

- These are single observations on one machine, not controlled benchmarks; treat them as indicative only.
- After native windows or popovers are opened and closed, macOS keeps framework caches, so footprint stays higher than a fresh launch.
- The original targets (<40 MiB RSS and <25 MiB fresh-launch footprint) are not fully met; memory reduction is ongoing work.
- Not yet measured: Intel runtime overhead, overhead on macOS 14/15, long-duration stability, laptop battery impact, and every menu bar style combination.


## Process app grouping cost and bounds

CPU/Memory **Apps** reuses the full existing general process scan only while one of those detail pages is visible and already requests that scan. Processes mode, Disk I/O, closed details and Network do not run the new general app projection. There is no extra recurring scan, timer, polling loop, subprocess or internet request; a live grouping action can request one sample through the shared scheduler, with at least one second since the previous collection. Network retains its separate complete 1,024-owner ledger and cached ready-snapshot projection.

Cost estimate (operation counts, **not a measured whole-app CPU/RSS promise**): for P accessible processes, at most 8,192, the added general work is up to three guarded native calls per process (rusage/path/rusage, including PID start and executable UUID checks), one dictionary aggregation pass, and two sorts of at most P groups before keeping eight CPU and eight memory rows. This is O(P + G log G), O(P) temporary state, with a single reused 4,096-byte path buffer. Native raw rows and calculated readings are checked for matching PID/index order before bundle projection. Path strings decode the existing NUL-terminated buffer without an intermediate mapped byte array. Paths are fetched again to observe exec changes; there are **zero filesystem stat calls** in collection. Pure lexical path resolution caches both bundle/non-bundle results, capped at 256 paths shorter than 4,096 UTF-8 bytes (less than 1 MiB path payload plus names/containers), admitted on a first-available-slot basis (not LRU eviction), pruned to paths observed in the latest scan and cleared when general scanning/grouping stops or baselines reset. Scan-local path membership is bounded by P and released after projection. The existing 8,192-row collection cap remains an accessible bounded inventory, not proof of every process on an arbitrarily large system.

Only the two eight-row projections cross to the main actor; no full process history/ledger is retained for UI regrouping. NSWorkspace icon and bundle display-name lookup occur only for actually drawn summary rows or realized All readings cells, with a 32-entry FIFO display cache per detail presentation (shared between its table and summary), including failures/fallback icons. Accepted tradeoff: the first visible miss performs synchronous Bundle/NSWorkspace metadata lookup on the main actor. Keys are bundle paths, not mtimes; same-path app updates can remain stale until eviction or reopening the detail. This avoids per-paint stat calls and another asynchronous UI lifetime; no first-paint latency or whole-app savings have been measured. Those native icon objects have framework-dependent allocation sizes, so 32 entries is an object bound, not a measured byte cap. Each icon draws at 16 points; repeated renders hit the cache. Network gains at most eight retained bundle paths in its existing display snapshot. No app paths, icons or names enter persisted history/preferences/logs.

The change is validated with bounded/cache/aggregation regressions and synthetic gallery fixtures. Whole-app Release overhead under real process churn and Intel/macOS 14/15 runtime cost remain unmeasured; the maintainer’s full verification and benchmark workflow is separate.

Grouping changes on visible CPU/Memory rearm the existing shared timer/schedule for a sample, immediately if the last collection is at least one second old or deferred to that boundary; they do not reset process rate baselines or restart the unrelated Network ledger. Pause/sleep suppress collection. The deliberate one-shot response to a user action adds no recurring polling or retained full scan. CPU partial sums retain an unmeasured-member count in the same eight-row projections, with no full UI process ledger. All readings reloads only changed body cells when its grouping header remains at the same index, preserving the native control/focus; structural refreshes restore focus. These are bounded operation/lifetime changes, not measured performance claims.

## Intelligent cut-frame cost (synthetic)

An Intelligent cut renders its whole frame set synchronously on the main actor before Core Animation plays it. `Tests/TinyStatsUITests/RotateCutCostTests.swift` times that rendering offscreen. These figures are **synthetic**: they are not measurements of the running app.

### Measured (synthetic, offscreen, debug test build)

Apple M4 (arm64), macOS 27.2.1 (26B131), Xcode 27.1, 2026-12-19. One filtered run (`swift test --build-system native --filter RotateCutCost`) with 1 warm-up and 20 timed cuts per row. The horizontal History-style per-face charts widen the fixed Intelligent slot to 110 pt in both fixtures (330×72 px at 3×); the 3× frame-set budget remains 1.5 MiB with measured headroom. p95 is the nearest-rank value. Frame-set bytes are the sum of `bytesPerRow × height` over a cut's frames. Template widths are measured once per readout/weight change and reused by every cut frame.

| Scale | Readouts | Cut | Appearance | Frames | Pixels | Median ms/cut | p95 ms/cut | Median ms/frame | Frame-set bytes |
| ---: | ---: | --- | --- | ---: | --- | ---: | ---: | ---: | ---: |
| 1 | 5 | advance | aqua | 15 | 110×24 | 3.40 | 5.48 | 0.227 | 161280 |
| 1 | 5 | advance | darkAqua | 15 | 110×24 | 2.71 | 5.63 | 0.181 | 161280 |
| 1 | 5 | wrap | aqua | 13 | 110×24 | 2.96 | 5.01 | 0.227 | 139776 |
| 1 | 5 | wrap | darkAqua | 13 | 110×24 | 3.69 | 6.76 | 0.284 | 139776 |
| 1 | 9 | advance | aqua | 15 | 110×24 | 4.00 | 9.30 | 0.266 | 161280 |
| 1 | 9 | advance | darkAqua | 15 | 110×24 | 5.07 | 8.36 | 0.338 | 161280 |
| 1 | 9 | wrap | aqua | 13 | 110×24 | 2.38 | 5.04 | 0.183 | 139776 |
| 1 | 9 | wrap | darkAqua | 13 | 110×24 | 3.04 | 6.15 | 0.234 | 139776 |
| 2 | 5 | advance | aqua | 15 | 220×48 | 4.26 | 9.38 | 0.284 | 645120 |
| 2 | 5 | advance | darkAqua | 15 | 220×48 | 12.54 | 13.81 | 0.836 | 645120 |
| 2 | 5 | wrap | aqua | 13 | 220×48 | 5.05 | 7.59 | 0.388 | 559104 |
| 2 | 5 | wrap | darkAqua | 13 | 220×48 | 14.58 | 22.48 | 1.122 | 559104 |
| 2 | 9 | advance | aqua | 15 | 220×48 | 8.26 | 14.39 | 0.551 | 645120 |
| 2 | 9 | advance | darkAqua | 15 | 220×48 | 16.63 | 26.54 | 1.109 | 645120 |
| 2 | 9 | wrap | aqua | 13 | 220×48 | 4.56 | 16.64 | 0.351 | 559104 |
| 2 | 9 | wrap | darkAqua | 13 | 220×48 | 12.22 | 14.23 | 0.940 | 559104 |
| 3 | 5 | advance | aqua | 15 | 330×72 | 6.80 | 11.46 | 0.453 | 1451520 |
| 3 | 5 | advance | darkAqua | 15 | 330×72 | 19.73 | 24.17 | 1.315 | 1451520 |
| 3 | 5 | wrap | aqua | 13 | 330×72 | 8.23 | 14.74 | 0.633 | 1257984 |
| 3 | 5 | wrap | darkAqua | 13 | 330×72 | 23.84 | 27.15 | 1.834 | 1257984 |
| 3 | 9 | advance | aqua | 15 | 330×72 | 10.94 | 16.06 | 0.730 | 1451520 |
| 3 | 9 | advance | darkAqua | 15 | 330×72 | 24.10 | 27.71 | 1.606 | 1451520 |
| 3 | 9 | wrap | aqua | 13 | 330×72 | 7.00 | 8.26 | 0.539 | 1257984 |
| 3 | 9 | wrap | darkAqua | 13 | 330×72 | 16.62 | 19.70 | 1.279 | 1257984 |

### Budgets enforced by tests

- 15 frames for an advance cut and 13 for a wrap.
- Every frame's pixel size is the slot's bounds × scale.
- A frame set is at most 1.5 MiB (1,572,864 bytes) at 3×. Horizontal History-style per-face charts widen advance cuts to 1,451,520 bytes with five or nine readouts (wrap 1,257,984); the earlier 1.75 MiB budget covered the wider right-edge-anchored layout, while 1.5 MiB retains bounded frame memory with headroom for aligned row padding.
- p95 below 50 ms per cut. This is a loose ceiling for catching large regressions, not a performance target.
- Interrupting a cut releases its cover view.

### Not measured

Release-build CPU, wakeups, memory footprint, compositor cost, macOS 14/15, Intel, and a physical 1× display (the 1× rows are offscreen bitmaps).
