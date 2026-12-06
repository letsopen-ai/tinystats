# Release CI: prepared release PRs and signed publication

TinyStats uses a two-stage release, modelled on Teleframe: semantic-release
computes the next version and notes from Conventional Commits, a reviewed PR
updates the version files, and only after that PR merges does the protected
release job sign, tag and publish the exact source.

This keeps the repository's `main` ruleset intact. `main` requires a pull
request and the `source-checks` status; the release bot never pushes directly to
`main`.

## Version rules

semantic-release analyzes commits since the latest `vX.Y.Z` tag:

- `fix:`, `perf:` and `revert:` → patch; `feat:` → minor;
  `BREAKING CHANGE:` or `feat!:`/`fix!:` → major.
- `refactor:`, `docs:`, `test:`, `build:`, `ci:` and `chore:` do not release on
  their own. Mark a breaking change explicitly in the commit footer.

A merge with no releasable commits is a successful no-op.

## Prepare a release

`Prepare release` (`release-prepare.yml`) runs on every main push (and manually).
It has no signing secrets and cannot publish anything:

1. `semantic-release` runs in dry-run mode to calculate the next version and
   release notes.
2. If `VERSION` is already ahead of the latest tag, a prepared release is
   pending; it exits. Otherwise it runs `scripts/semantic_release_bump.py` and
   prepends the generated notes to `CHANGELOG.md`.
3. If any release PR is already open, it exits. Otherwise it commits
   `VERSION`, `Resources/Info.plist` and `CHANGELOG.md` to
   `release/v<version>-<run-id>`, pushes that branch with the job token, opens a
   `chore(release): <version>` PR, and dispatches `Release source checks` on the
   branch. Bot-created PRs do not start workflows, so the explicit dispatch is
   required for the ruleset's `source-checks` context.

Review the generated version, changelog and the branch's source checks, then
merge. The PR is metadata only; it does not sign or publish. The repository's
organization policy must allow GitHub Actions to create pull requests (enabled
on 2026-12-06). If that policy is unavailable, add a fine-grained
`RELEASE_TOKEN` secret with contents, pull-request and actions write access, or
run the preparation commands locally and open the same branch/PR by hand:

```sh
git fetch origin main --tags
npm ci --ignore-scripts
GITHUB_OUTPUT=/tmp/tinystats-release.out node scripts/semantic_release_prepare.mjs
git switch -c release/v<version>
git add VERSION Resources/Info.plist CHANGELOG.md
git commit -m 'chore(release): <version>'
git push origin release/v<version>
gh pr create --base main --title 'chore(release): <version>' --body-file build/release-notes.md
```

The workflow uses `RELEASE_TOKEN` when present and otherwise the job-scoped
`github.token`.

If another releasable commit lands while the release PR is open, the next
`Prepare release` run closes the stale PR and opens a refreshed one with complete
notes. If the stale PR was already merged, the release job's coverage check stops
publication; run **Prepare release** manually from `main` after correcting the
prepared version. Preparation must include every releasable commit; the release
job rejects a prepared changelog that does not mention each releasable commit
hash.

## Publish the prepared release

A successful main-push `workflow_run` from `letsopen-ai/tinystats` starts
`Semantic release` in the `production` environment. Its job-level concurrency
serializes releases without cancellation. The job checks out the exact
successful SHA with full history and no persisted credentials.

`scripts/release_plan.py` first checks that `VERSION` is greater than the latest
tag, that `v<version>` does not already exist, and that every releasable commit
since the latest tag is represented in the prepared changelog. A failed plan
skips the macOS toolchain, tests and signing; because GitHub environments are
job-scoped, required reviewers may still be prompted for a no-op main push.

The runner is the standard arm64 `xcode-27` image with Xcode 27.1 build
27A9275 pinned. The toolchain step selects the Metal toolchain before signing
credentials are materialized. The job has a 180-minute timeout, a 20-minute
toolchain limit and a 30-minute native-test limit. Larger runners are not
allowed.

`scripts/runner_release.py` rechecks the triggering commit and current `main`,
loads the prepared version/build, and materializes signing credentials:

- `$RUNNER_TEMP/tinystats-signing` (0700) is exclusively created and never
  reused. The `.p12` and `AuthKey.p8` are mode 0600, imported into a temporary
  keychain with a fresh random password, and deleted after the keychain profile
  is stored. Python `finally` blocks and an always-run workflow step remove the
  keychain and staging.
- The Developer ID identity SHA-1 and certificate subject OU are checked against
  `MACOS_CERTIFICATE_FINGERPRINT` and `APPLE_TEAM_ID` before signing.
- The app is built universal, Developer ID signed, notarized, stapled and
  verified for Gatekeeper, signature, team, version and both architectures.
  The uploaded ZIP is extracted and checked again with the same rules.
- Only after the signed build succeeds does the runner create and push
  `v<version>` on the exact prepared source commit, then create a draft GitHub
  Release with `TinyStats-<version>-macOS-universal.zip`, `release.json` and
  `SHA256SUMS.txt`. It downloads the assets again, compares bytes, rechecks the
  tag and `main`, and publishes with `--latest`.

A build or notarization failure happens before the tag and leaves `main`
unchanged. A failure after the tag or draft leaves them in place. Do not re-run
the failed workflow; dispatch **Semantic release → Run workflow** with that
`vX.Y.Z` tag. The repair job checks the tag is the newest release on current
`main`, verifies the tag commit's source checks, rebuilds and signs the tag
tree, and replaces only the unpublished draft. It never replaces assets on a
published release.

## Pull request checks

`Release source checks` (`mac-ci-smoke.yml`) runs on Ubuntu for pushes and PRs,
including the manually dispatched release-branch check. It validates the
workflow security policy. `Commit messages` checks Conventional Commit subjects
on normal PRs. Neither receives signing credentials.

Run `scripts/verify-local.sh` on the maintainer Mac before merging source, test,
resource, packaging or validation changes. It is the complete local gate. The
release job also runs `swift test --build-system native` from the prepared
source before signing.

## Public repository safety

Both macOS workflows require `github.event.repository.private == false`, so
merging before publication skips them without allocating paid macOS minutes.
Standard hosted runners are free for public repositories. Larger runners remain
paid; keep organization runner groups private-only so this public repository
cannot reach persistent runners.

After publication, require approval for all outside contributors' fork workflow
runs, including first-time contributors. Approved fork runs use the PR's own
workflow files, so review them carefully.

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

The `main` ruleset must continue to require a pull request and the
`source-checks` status. Keep tag creation allowed for the release workflow; if a
tag protection rule is added, allow the GitHub Actions app or provide an
explicit, documented bypass.

### Before the first automated release

- [ ] Keep the `main` ruleset's PR and `source-checks` requirements.
- [ ] Prepare the five production secrets and identity variables.
- [ ] Go public, then enable approval for external contributors' workflow runs.
- [ ] Run `Hosted release toolchain smoke` from `main`.
- [ ] Merge one feature/fix to trigger `Prepare release`, review and merge the
  release PR, then watch the signed publication and independently verify the
  downloaded assets.
- [ ] Validate Xcode 27.1, Metal download, notarization from hosted IPs,
  3-core M1 runtime and the universal build within 14 GB disk.
