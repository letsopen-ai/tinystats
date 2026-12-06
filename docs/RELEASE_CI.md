# Release CI and semantic-release

TinyStats uses [semantic-release](https://semantic-release.gitbook.io/) to own
version calculation, the release commit, the Git tag and the GitHub Release.
Conventional Commit subjects on `main` decide the next version; no one edits
`VERSION` or `Info.plist` for a release.

## Checks on every change

`Release source checks` (`mac-ci-smoke.yml`) runs on GitHub-hosted Ubuntu for
pushes and pull requests. It validates the workflow security policy and records
that native tests are not run there. `Commit messages` (`commit-messages.yml`)
rejects pull-request commits whose subjects do not follow Conventional Commits.
Neither check receives signing credentials.

Run the full `scripts/verify-local.sh` gate on the maintainer Mac before merging
source, test, resource, packaging or validation changes. It is strongly
recommended, but it is no longer a release gate: semantic-release does not read a
local receipt. The hosted release job runs `swift test --build-system native`
before it computes or signs anything.

## Version rules

semantic-release analyzes the commits added since the latest `vX.Y.Z` tag:

- `fix:`, `perf:` and `revert:` → patch; `feat:` → minor;
  `BREAKING CHANGE:` or `feat!:`/`fix!:` → major.
- `refactor:`, `docs:`, `test:`, `build:`, `ci:` and `chore:` do not release on
  their own. Mark a breaking change explicitly in the commit footer.
- A merge with no releasable commits is a successful no-op. The release job
  runs a dry-run plan before the Xcode toolchain and exits after it when no
  release is needed.

The release job advances the marketing version and increments the plist build
number, commits both with `chore(release): <version>`, and tags that release
commit. A tag therefore points at the exact tree that was built; this is why the
repository uses a small local semantic-release plugin instead of
`@semantic-release/git`, which tags the commit before the version bump.

## Hosted production flow

A successful main-push `workflow_run` from `letsopen-ai/tinystats` starts
`Semantic release` in the `production` environment. Its job-level concurrency
serializes releases without cancellation. The job checks out the exact successful
SHA with full history and no persisted credentials, installs pinned Node tooling,
verifies Xcode 27.1, runs the native tests, and then starts
`scripts/runner_semantic_release.py`.

The preflight plan step exits early when a merge has no releasable commits.
GitHub environments are job-scoped, so with required reviewers a no-release push
still waits for approval; the plan avoids the macOS toolchain, native tests and
signing work, not the approval prompt.

The runner is the standard arm64 `xcode-27` image. `DEVELOPER_DIR` pins
`/Applications/Xcode_27.1.app/Contents/Developer`; the toolchain step requires
Xcode 27.1 build 27A9275 and selects the Metal toolchain before signing secrets
are materialized. The job has a 180-minute timeout, a 20-minute toolchain limit,
a 30-minute native-test limit and a 9,000-second semantic-release subprocess
limit. The temporary keychain unlock timeout is 10,800 seconds. Larger runners
are not allowed.

The entry point requires non-root GitHub-hosted Actions execution and an owned,
real `$RUNNER_TEMP`. It restricts that directory to mode 0700 and exclusively
creates `$RUNNER_TEMP/tinystats-signing` (0700), refusing any existing path. Raw
signing secrets are removed from child process environments before
semantic-release runs. The Developer ID `.p12` and App Store Connect
`AuthKey.p8` are mode 0600. A temporary `release-signing.keychain-db` uses a
fresh random password. The job imports the certificate, sets the partition list,
adds the keychain to the user search list, and verifies the identity SHA-1 and
certificate subject OU against `MACOS_CERTIFICATE_FINGERPRINT` and
`APPLE_TEAM_ID` before signing.

`notarytool store-credentials` creates `tinystats-ci` in that temporary keychain
from the App Store Connect API key, key ID and issuer ID. There is no dependency
on a saved profile or login keychain. Python context-manager `finally` blocks
detach/delete the keychain and remove both credential files and staging. An
independent `Clean up signing material` step with `if: always()` repeats cleanup
using the same deterministic path; the ephemeral VM is discarded after the job.

### What the release plugin does

1. `@semantic-release/commit-analyzer`, `release-notes-generator` and `changelog`
   compute the version and update `CHANGELOG.md`.
2. The local prepare plugin runs `scripts/semantic_release_bump.py`, commits
   `VERSION`, `Resources/Info.plist` and `CHANGELOG.md`, and builds from that
   release commit.
3. `scripts/semantic_release_build.py` builds the universal Release app,
   requires Accepted Apple notarization, staples and validates the ticket, and
   verifies Gatekeeper, signature, team, version and both architectures. It writes
   `TinyStats-<version>-macOS-universal.zip`, `release.json` and
   `SHA256SUMS.txt` under ignored `build/`.
4. Only after the signed build succeeds does the plugin push the release commit
   to `main`. semantic-release then creates and pushes `v<version>` on that
   commit.
5. The publish plugin creates a draft GitHub Release, uploads the three assets,
   downloads them again for byte comparison, rechecks that `main` and the tag still
   point at the release commit, and publishes with `--latest`.

A build or notarization failure happens before the push, so `main` is untouched
and a workflow retry starts from the triggering commit. A failure after the tag
or draft is created leaves the tag and draft in place. Do not re-run the failed
workflow: its checkout is the old trigger commit and current `main` is the
release commit. Instead, dispatch **Semantic release → Run workflow** with the
existing `vX.Y.Z` tag. The repair job checks that the tag is exactly current
`main`, rebuilds and signs that tree, reuses the draft release body, and replaces
the unpublished draft with verified bytes. It refuses to touch an already
published release. Delete nothing by hand unless the repair job reports that the
tag is not on `main` or the release is already published.

`VERSION` and `Resources/Info.plist` must agree with the release commit. Do not
hand-edit them: the plugin advances them together and rejects a non-increasing
version. Existing artifacts are never replaced. Tag collisions, incomplete
drafts, notarization rejection, stale `main` or a cancelled release fail closed.
Actions → Semantic release reports the result; a skipped version is not a new
release.

## Public repository safety

Both macOS workflows require `github.event.repository.private == false`, so
merging before publication skips them without allocating paid macOS minutes.
Standard hosted runners are free for public repositories. A private repository
would bill for standard macOS minutes; the public-only guard prevents that cost.
Larger runners remain paid even for public repositories.

After publication, require approval for all outside contributors' fork workflow
runs, including first-time contributors. Approved fork runs use the PR's own
workflow files, so review them carefully. Keep organization runner groups
private-only so this public repository cannot reach persistent runners.

The release plugin pushes the `chore(release)` commit to `main` with the job's
`GITHUB_TOKEN`. Keep the `main` ruleset permissive enough for the GitHub Actions
app to push that commit, or add an explicit ruleset bypass for it. A ruleset that
requires pull requests or status checks for every actor will reject the release
after the signed build. If the repository later needs a stricter ruleset, use a
GitHub App installation token with a documented bypass instead of `github.token`;
update the workflow and this page together.

### Production secrets and approval

Keep these five names unchanged:

- `MACOS_CERTIFICATE_P12_BASE64` and `MACOS_CERTIFICATE_PASSWORD`
- `APPLE_NOTARY_API_KEY_P8`, `APPLE_NOTARY_KEY_ID` and `APPLE_NOTARY_ISSUER_ID`

Create all five in the `production` environment, set `APPLE_TEAM_ID` and
`MACOS_CERTIFICATE_FINGERPRINT` variables, restrict deployment branches to
`main`, and add required reviewers. Environment secrets take precedence over
repository copies of the same name. After verifying a hosted release uses the
environment and approval gate, delete repository-level copies; otherwise another
main-branch workflow could bypass reviewer approval. Repository settings and
secrets remain maintainer-managed.

### Before making the repository public

- [ ] Prepare the five production secrets and identity variables for migration;
  GitHub Free exposes environment secrets/reviewers once this repository is public.
- [ ] Keep org runner groups private-only; remove unused repository-scoped runner
  registrations so fork workflows cannot reach them after publication.
- [ ] Go public, then enable approval for all external contributors' workflow runs.
- [ ] Configure production secrets, required reviewers and the `main` branch policy.
- [ ] Merge this migration only after publication.
- [ ] Run `Hosted release toolchain smoke` from `main`, then watch the first
  semantic-release run and independently verify downloaded assets.
- [ ] Validate the Xcode path, Metal download, notarization from hosted IPs,
  build/runtime on the 3-core M1, and universal build within 14 GB disk.
- [ ] Ensure the first automated release keeps the previous version's assets
  untouched while using a new tag and release.
