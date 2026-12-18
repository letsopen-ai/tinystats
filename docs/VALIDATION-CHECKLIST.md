# Cross-host validation checklist

A per-release checklist for maintainers. It lists what to run; it records no results. Copy the tables into the release PR or issue and fill them in there, leaving this file blank. An empty row means not checked.

## Before you start

- Use a clean checkout of the release commit and run each command natively on the host in question. See [Compatibility](COMPATIBILITY.md#running-the-checks-on-another-host) for the toolchain requirement. If the host cannot run that toolchain, write that in the Result column; a run of a build made elsewhere is a separate, narrower result.
- Logs go to `build/ci`. Do not commit them, and remove usernames, paths, serial numbers and locations from anything you share.
- Release `--diagnose` means running the Release app's executable after a build: `build/TinyStats.app/Contents/MacOS/TinyStats --diagnose`.
- The manual checks need a Release build in the real menu bar with the [Intelligent layout](MENU-BAR.md#intelligent-layout) selected. Write "N/A" with the reason when a host cannot exercise a check.

## What the manual Intelligent checks cover

| Check | What to look for |
| --- | --- |
| 1× dot/text crispness | Dots, glyph and text are sharp and unclipped at 1× scale. |
| Cut smoothness | Advance and wrap cuts play without stutter, blank frames or doubled drawing. |
| Reduce Motion live toggle | Toggled while running: cuts become instant redraws, and animate again when turned off. |
| Increase Contrast live toggle | Toggled while running: state colours and dots follow the setting in light and dark menu bars. |
| VoiceOver summary | The item speaks the current readout, its value, its position and any elevated readouts (highest first). Clicking opens the displayed module; scrolling to normal readouts works during anomalies. |
| Hover and popover freeze | Rotation pauses under the pointer and while the dropdown is open; scrolling switches previous/next and resets the dwell, then resumes. |
| Sleep/wake mid-cut | The item returns with a complete resting readout, with no stuck overlay. |
| Display scale change mid-cut | After a scale change or a move between displays, the item redraws sharply at the new scale. |
| Constrained/notched menu bar | The item keeps a fixed width; note how it behaves when space runs out. |
| Battery low / absent | On battery at 20% or below the battery fill/band reflects the real low level; no battery shows the plug/AC state; unavailable shows — inside the body. |

## arm64, macOS 14

| Item | Result | Host | Build | Date |
| --- | --- | --- | --- | --- |
| `scripts/verify-local.sh` | | | | |
| `scripts/ci-macos.sh arm64 14 native` | | | | |
| Release `--diagnose` | | | | |
| 1× dot/text crispness | | | | |
| Cut smoothness | | | | |
| Reduce Motion live toggle | | | | |
| Increase Contrast live toggle | | | | |
| VoiceOver summary | | | | |
| Hover and popover freeze | | | | |
| Sleep/wake mid-cut | | | | |
| Display scale change mid-cut | | | | |
| Constrained/notched menu bar | | | | |
| Battery low / absent | | | | |

## arm64, macOS 15

| Item | Result | Host | Build | Date |
| --- | --- | --- | --- | --- |
| `scripts/verify-local.sh` | | | | |
| `scripts/ci-macos.sh arm64 15 native` | | | | |
| Release `--diagnose` | | | | |
| 1× dot/text crispness | | | | |
| Cut smoothness | | | | |
| Reduce Motion live toggle | | | | |
| Increase Contrast live toggle | | | | |
| VoiceOver summary | | | | |
| Hover and popover freeze | | | | |
| Sleep/wake mid-cut | | | | |
| Display scale change mid-cut | | | | |
| Constrained/notched menu bar | | | | |
| Battery low / absent | | | | |

## arm64, current macOS

The command below reads the major version from the host.

| Item | Result | Host | Build | Date |
| --- | --- | --- | --- | --- |
| `scripts/verify-local.sh` | | | | |
| `scripts/ci-macos.sh arm64 "$(sw_vers -productVersion \| cut -d. -f1)" native` | | | | |
| Release `--diagnose` | | | | |
| 1× dot/text crispness | | | | |
| Cut smoothness | | | | |
| Reduce Motion live toggle | | | | |
| Increase Contrast live toggle | | | | |
| VoiceOver summary | | | | |
| Hover and popover freeze | | | | |
| Sleep/wake mid-cut | | | | |
| Display scale change mid-cut | | | | |
| Constrained/notched menu bar | | | | |
| Battery low / absent | | | | |

## Intel, macOS 15

| Item | Result | Host | Build | Date |
| --- | --- | --- | --- | --- |
| `scripts/verify-local.sh` | | | | |
| `scripts/ci-macos.sh x86_64 15 native` | | | | |
| Release `--diagnose` | | | | |
| 1× dot/text crispness | | | | |
| Cut smoothness | | | | |
| Reduce Motion live toggle | | | | |
| Increase Contrast live toggle | | | | |
| VoiceOver summary | | | | |
| Hover and popover freeze | | | | |
| Sleep/wake mid-cut | | | | |
| Display scale change mid-cut | | | | |
| Constrained/notched menu bar | | | | |
| Battery low / absent | | | | |

## 1× external display

Connect a 1× display to a supported Mac and note the Mac in the Host column.

| Item | Result | Host | Build | Date |
| --- | --- | --- | --- | --- |
| `scripts/verify-local.sh` | | | | |
| `scripts/ci-macos.sh "$(uname -m)" "$(sw_vers -productVersion \| cut -d. -f1)" native` | | | | |
| Release `--diagnose` | | | | |
| 1× dot/text crispness | | | | |
| Cut smoothness | | | | |
| Reduce Motion live toggle | | | | |
| Increase Contrast live toggle | | | | |
| VoiceOver summary | | | | |
| Hover and popover freeze | | | | |
| Sleep/wake mid-cut | | | | |
| Display scale change mid-cut | | | | |
| Constrained/notched menu bar | | | | |
| Battery low / absent | | | | |

## Battery laptop

| Item | Result | Host | Build | Date |
| --- | --- | --- | --- | --- |
| `scripts/verify-local.sh` | | | | |
| `scripts/ci-macos.sh "$(uname -m)" "$(sw_vers -productVersion \| cut -d. -f1)" native` | | | | |
| Release `--diagnose` | | | | |
| 1× dot/text crispness | | | | |
| Cut smoothness | | | | |
| Reduce Motion live toggle | | | | |
| Increase Contrast live toggle | | | | |
| VoiceOver summary | | | | |
| Hover and popover freeze | | | | |
| Sleep/wake mid-cut | | | | |
| Display scale change mid-cut | | | | |
| Constrained/notched menu bar | | | | |
| Battery low / absent | | | | |
