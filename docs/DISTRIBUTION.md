# Distribution and release checklist

TinyStats can be built from source with an ad-hoc signature (see the [README](../README.md#install)). The automatic semantic-release pipeline below requires Developer ID signing and Apple notarization; configuration alone does not complete the release-readiness checklist.

## Reproducible build

Run `scripts/build-app.sh --universal`. Each architecture is compiled separately with an explicit macOS 14 deployment target before the slices are combined with `lipo`, so the build does not inherit the host SDK's deployment target. The `.app` contains the executable, `Info.plist`, icon, license and third-party notices; the script verifies the signature before creating `build/TinyStats.zip`. The build fetches no remote runtime components, and no signing credentials are stored in the repository.

By default the signature is ad-hoc for local development. A downloaded ad-hoc build may be blocked by Gatekeeper. Public binary distribution requires Developer ID signing and notarization; do not tell users to disable Gatekeeper.

## Release chrome check

Synthetic screenshot/QA fixtures must never ship in the production app. Before signing or packaging Release output, `scripts/build-app.sh` runs [check-release-chrome.py](../scripts/check-release-chrome.py) with `--sources Sources` and the linked app executable:

- The source check rejects the ASCII markers `UI Fixture`, `synthetic data` and `synthetic-data` (case-insensitive) anywhere under `Sources/`, including comments and `#if DEBUG` blocks.
- The binary check scans every slice of the executable for longer banner strings containing those markers, stored as contiguous UTF-8 or UTF-16LE/BE bytes.

For an app archived some other way, run `python3 scripts/check-release-chrome.py --sources Sources <Archive.app>/Contents/MacOS/TinyStats` from the exact source checkout used to build it. These checks cover known literal fixture labels; other synthetic UI still needs review.

CPU/Memory/Network app grouping retains the existing bounded sampling and persisted choice. Its synthetic light/dark gallery and strict host tests do not complete release readiness: the maintainer’s final-tree `verify-local.sh`, real process-churn measurement and native macOS 14/15/Intel checks remain required. See [Performance](PERFORMANCE.md#process-app-grouping-cost-and-bounds).

## Signed binary release checklist

- [x] Developer ID signing completes unattended and notarization credentials are configured.
- [x] Build with `TINYSTATS_SIGN_IDENTITY="Developer ID Application: …" scripts/build-app.sh --universal`, submit the ZIP with `xcrun notarytool submit build/TinyStats.zip --keychain-profile <profile> --wait`, staple the app (`xcrun stapler staple build/TinyStats.app`), repackage, and confirm with `spctl --assess --type execute -vv build/TinyStats.app`.
- [x] `scripts/verify-local.sh` passes on the final native inputs on the maintainer Mac before merge; the hosted release job also runs `swift test` before signing.
- [ ] Tests and the Release `--diagnose` run pass natively on macOS 14 (arm64), macOS 15 (arm64) and an Intel Mac for the release commit. A universal build compiled on one host is not runtime evidence for other OS versions or architectures; see [Compatibility](COMPATIBILITY.md).
- [ ] Validate the System redesign in light/dark and purple/green/graphite accents, including Overview resize, toolbar actions, sidebar/History navigation, all inset Settings forms, picture styles, Separate/One layout with compact geometry, switches, Save/Apply/Cancel, authorization actions and unavailable hardware. Offscreen render fixtures are supplementary evidence.
- [ ] Spot-check representative hardware: more than one Apple Silicon generation, a laptop with a battery, and a fan-equipped model.
- [ ] Check sleep/wake, external storage hot-plug, network/VPN switching, notched menu bars, Light/Dark appearance (including a light menu bar), launch at login and notification permission denial.
- [ ] Review the known gaps in the [roadmap](ROADMAP.md) and decide which are acceptable for the release.
- [ ] Complete the [repository publication checklist](RELEASE_CI.md#before-making-the-repository-public), including external contributor workflow approvals, production reviewers, signing secret migration and the first hosted release.
- [ ] Reproduce the [performance](PERFORMANCE.md) measurements on representative hardware.
- [ ] Publish checksums and installation instructions with the release; add a Homebrew cask once a stable signed download URL exists.

## Organization release verification — 5 November 2026

[TinyStats 0.36.5 build 68](https://github.com/letsopen-ai/tinystats/releases/tag/v0.36.5)
was built, Developer ID signed, notarized, stapled and published by
[the maintainer release workflow](https://github.com/letsopen-ai/tinystats/actions/runs/41873473716).
Its annotated tag and public manifest identify source
`53bf05506392ff83ea0fd875c38c23035f02acd0`. Tests ran locally: the complete gate passed 714 Swift tests plus Python tests,
strict lint/warnings, universal app/service packaging and diagnostics.

A separate MacBook download of the published ZIP matched its SHA-256
`795c6399b0b16e0eb7cf0052e5249a58cb87b25cd0267f5e888be91497dee9e0`.
The tag source and app version/build matched the manifest; signature verification,
stapler validation and Gatekeeper assessment passed, and both arm64/x86_64 slices
were present. This did not install or launch the downloaded app and does not
complete the other hardware, older-OS, Intel runtime or UX checks above.

## Automatic production releases

Branch pushes and PRs, including fork PRs once the repository is public and the
run is approved, run `Release source checks` on `ubuntu-latest` for workflow
policy. A PR also runs `Commit messages` to require Conventional Commit subjects.
A successful main-push `workflow_run` from `letsopen-ai/tinystats` may start
`Semantic release` on the GitHub-hosted arm64 `xcode-27` image with Xcode 27.1
build 27A9275 pinned. Both macOS workflows require a public repository and skip
while private. Merge the migration only after publication. The release job uses
the `production` environment, job-level concurrency and a 180-minute timeout.
It checks out the exact triggering source, verifies current main, installs pinned
Node tooling, checks the toolchain and runs `swift test` before loading signing
credentials. See [Release CI](RELEASE_CI.md) for the hosted path and security
details.

The exact Xcode build check (27A9275) stops the release if GitHub ships a different 27.1 build; run `Hosted release toolchain smoke` first.

semantic-release computes the next version from the Conventional Commits added
since the last tag: `fix:`, `perf:` and `revert:` are patches, `feat:` is a minor
and a breaking change is a major. `refactor:`, `docs:`, `chore:`, `ci:`, `test:`
and `build:` do not release on their own. Do not hand-edit `VERSION` or
`Resources/Info.plist` for a release; the prepare plugin advances both and
increments the plist build number, commits them as `chore(release): <version>`,
and tags that exact commit. A merge with no releasable commits is a successful
no-op after a fast dry-run plan.

Run `scripts/verify-local.sh` on the final native inputs before merging. It is
strongly recommended and remains the complete local gate, but it is no longer a
receipt-based release gate. The hosted release job runs the native Swift tests
before signing; fork PRs never receive signing credentials.

After publication, create the five signing secrets in the `production`
environment with their existing names, add required reviewers, restrict
deployments to `main`, and confirm the `main` ruleset lets the GitHub Actions app
push the release commit (or add an explicit bypass). Verify a hosted release uses the environment and approval
gate before deleting repository-level secret copies. See
[Release CI](RELEASE_CI.md#production-secrets-and-approval) for names and the ordered
publication checklist.

The job exclusively creates `$RUNNER_TEMP/tinystats-signing` with mode 0700,
imports the Developer ID identity into a temporary keychain with a random
password, checks its fingerprint and certificate subject OU, creates a temporary
notarization profile from the App Store Connect API key, and runs
`scripts/runner_semantic_release.py`. Python finally blocks and an always-run
workflow step remove the keychain and credential files. The build is universal,
requires Accepted Apple notarization, staples and validates the ticket, and
verifies Gatekeeper, signature, team, version and architectures. The ZIP, SHA-256
sums and public manifest are uploaded to a draft GitHub Release and downloaded for
byte comparison before publication. No privileged traffic service is bundled.
A successful workflow or configuration alone does not qualify the migration:
verify a new signed release and independently download its assets. Hosted-only
checks remain open: Xcode 27.1 path, Metal download, notarization from hosted IPs,
3-core M1 runtime and a universal build within 14 GB disk.

The release commit is pushed only after the signed build succeeds, so a build or
notarization failure leaves `main` untouched. A failure after the tag or draft is
created leaves them in place. Dispatch **Semantic release → Run workflow** with
that tag: the repair job requires the tag to equal current `main`, rebuilds and
signs, reuses the draft body, and replaces only the unpublished draft. It never
replaces assets on a published release. Tag collisions, incomplete drafts, notarization
rejection, stale main or a cancelled release fail closed. Job-scoped private
credentials are removed on normal completion or cancellation. Maintainers should
inspect failed attempts and reconcile any remaining private material before
retrying.

Actions → Semantic release reports the result. A skipped version is not a new
release. The physical-device, minimum-OS/Intel runtime and UX checks above
remain separate from this automation.

## Welcome redesign candidate — 0.37.0 (72)

The five-step magnified-menu-bar tour was developed with owned, bounded example fixtures on an Apple M4 / macOS 27.2 host. Light/dark and solid fallback galleries supplement the layout and preference-path tests. This work was not accompanied by a full final-tree local gate: run it before release. Native macOS 14/15, Intel, login approval and notification/location permission flows remain separate runtime checks. No app was installed and no permission was requested by the tour fixtures.

## Menu bar click routing candidate — 0.37.1 (73)

Combined-item routing and one-click dropdown switching have pure calculation and owned-window event/render fixtures that drive the real AppDelegate/PopoverInteraction entry points. Fix 1 covers event-source eligibility, handling-time screen coordinates, close-in-flight reopening and diagnostic close accounting; an environment-only unified-log trace supports manual real-click verification (see [Menu Bar](MENU-BAR.md#maintainer-real-click-trace)). The requested scoped validation (strict Swift format, warning-as-error build, selected MenuBar/Popover/StatusItem/Detail/History/Settings tests and gated light/dark evidence) is separate from the complete release gate. Per the task constraint, `scripts/verify-local.sh`, universal packaging, real-collector diagnostics and Release benchmarking were not run for this candidate. No installed app or real menu bar was touched. Native physical clicks, macOS 14/15 and Intel runtime validation remain open; this candidate was not accompanied by a full final-tree gate.

## Native split candidate — 0.37.2 (74)

The main window and embedded Settings use a flush 132pt sidebar with a single full-height 1pt divider, including the transparent titlebar band. Owned-window ScreenCaptureKit fixtures in light/dark capture the real MainWindow over a synthetic gradient, plus injected solid accessibility fallbacks, with existing authorization only. Scoped validation consists of strict recursive Swift format lint, a warning-as-error build and the requested Sidebar/Glass/SystemStyle/MainWindow/Detail/Preferences/Navigation tests. This candidate was not accompanied by a full final-tree gate. Per the task constraint, `scripts/verify-local.sh`, universal packaging, real-collector diagnostics and Release benchmarking were not run. Physical full-screen transitions, native macOS 14/15 and Intel runtime/appearance validation remain open. No installed app or real menu bar was touched.

## Power visibility & energy profiles candidate — 0.37.3 (75)

Per-source Power visibility and the dropdown Energy Mode section were developed on an Apple M4 Mac mini (no battery) / macOS 27.2 with pure parser/state tests, injected fake readers/appliers and owned light/dark/solid/glass renders. No energy-mode change was executed and no authorization prompt was shown: the privileged `osascript` path is untested on hardware. Laptop source transitions, High Power hardware, macOS 14/15 and Intel `pmset` key layouts, and the real administrator prompt remain open native checks. Scoped validation only (strict Swift format, warning-as-error build, the requested filtered and full `swift test`); `scripts/verify-local.sh`, packaging, diagnostics and benchmarks were not run, and the full final-tree gate was not rerun.

## Immediate dropdown candidate — 0.37.4 (76)

Native popover animation is disabled for show and hide; Separate/One icon-to-icon switches reuse the visible presentation. Scoped validation covers strict Swift format lint, a warning-as-error build and full native Swift tests with owned light/dark evidence. The capture-enabled suite passed 774 Swift Testing and 57 XCTest tests with `--no-parallel`: concurrent galleries exceeded the existing ClockWorker tests’ one-minute limits. Stills establish layout only; configuration and synchronous lifecycle regressions check the animation policy. This candidate was not accompanied by a full final-tree gate. The maintainer must run the final-tree `scripts/verify-local.sh`; packaging, real diagnostics, Release benchmarks and physical status-item/macOS 14/15/Intel checks remain separate.

## Native updater candidate — 0.37.5 (77)

See [Updates](UPDATES.md) for the existing asset contract, default-on daily checks
and preparation, signed-build eligibility, privacy, verification and quit/restart
installation. The workflow is unchanged. Before publishing, validate a real
signed-to-signed upgrade from a temporary writable app location, normal Quit,
explicit restart, failure reopening, bundle ownership/writability, offline
notarization/Gatekeeper behavior and recovery. Verify the original signed bundle
executable's detached `posix_spawn` launch and ready-pipe handshake, including when
the app carries quarantine and launch constraints. A missing ready signal must
keep the app running; corrupt-plan and post-exit failures must recover correctly.
No bare executable copy, quarantine removal or Gatekeeper bypass is implemented. Inspect a
current GitHub asset redirect chain; live verification was unavailable in the
implementation sandbox. Offline fakes and owned-window stills do not establish
those runtime claims or macOS 14/15/Intel compatibility. No release validation
receipt is created for this candidate; the final-tree local gate result belongs
in the implementation notes.

## Regular menu-bar weight candidate — 0.37.6 (78)

Regular is the default of the persisted Settings › Menu Bar › Weight control below Layout. Regular / Medium / Semibold immediately update readout fonts, SF Symbols, clock hands and graphic lines in Separate and One layouts and the live preview; missing/unknown saved values fall back to Regular. Network width reservations follow the selected weight. A clock-tick typography refresh was later limited so unchanged weights do not redraw non-clock items. Owned-view light/dark 2x stills cover all three weights without real status-bar interaction. The full `scripts/verify-local.sh` passed on the final tree: 91 Python tests OK; 844 Swift tests in 5 suites passed (verify2.log). No separate release receipt was created. Local checks prove only their validation host; Release measurements remain separate. Real status-bar captures on native macOS 14/15/Intel and 1x displays remain manual checks, especially thin 7–8pt calendar digits and vertical label legibility.
