# Dev workflow

## Where to run checks: GitHub first

The repo is public, so GitHub runners (Linux and macOS) are free. Do not burn local time on what CI already does.

- **Already in a GitHub workflow** (Core tests, coverage floor, `RpplTests`, UI tests, `xcodebuild` build, pre-commit): push and let CI run it. Run locally only to debug a failure CI reported.
- **Automatable but not covered yet** (a manual check you would repeat): turn it into a test (Core Swift Testing or a UI test) and/or a workflow, and commit that with the change. Do not leave it as a local ritual.
- **Local only**: what needs a physical device or account (HealthKit, Watch Connectivity, real sensors) and the fast commit hooks.

## Install (once)

Preferred (Homebrew):

```bash
brew install pre-commit swiftlint codespell
pre-commit install
```

If Homebrew is not writable, user-local install also works:

```bash
python3 -m pip install --user pre-commit codespell
# Ensure ~/Library/Python/*/bin is on PATH
export PATH="$HOME/Library/Python/3.9/bin:$PATH"

# SwiftLint: brew, or portable binary into tools/bin/swiftlint
pre-commit install
```

`pre-commit install` installs the git `pre-commit` hook. There is no pre-push hook; if you installed one earlier, remove it with `rm .git/hooks/pre-push` (in a worktree: the clone's `$(git rev-parse --git-common-dir)/hooks/pre-push`).

## What runs on commit

Fast checks only — commit is blocked if any fail:

1. Basic file hygiene (trailing whitespace, YAML/JSON, merge conflict markers)
2. **codespell**
3. **Format `.xcstrings`** like Xcode (`scripts/format-xcstrings.py` — space before `:`, multi-line empty objects). Stops whole-catalog phantom diffs when Xcode rewrites a catalog after an agent/script edit.
4. **SwiftLint** (`--strict`, config in `.swiftlint.yml`)

Manual catalog format (all catalogs, or specific paths):

```bash
python3 scripts/format-xcstrings.py --all
python3 scripts/format-xcstrings.py --check --all
python3 scripts/format-xcstrings.py Rppl/Localizable.xcstrings
```

## Local gate (optional)

Nothing runs on push: [macOS CI](#macos-ci) already runs Core tests with the coverage floor, `RpplTests`, UI tests and `xcodebuild` on every PR. To mirror it locally (e.g. to debug a CI failure), **xcode-gate** (`scripts/git-hooks/xcode-gate.sh`, via `make gate` / `make check`):

1. **`swift test` in `RpplCore` with the coverage floor** (`scripts/check-core-coverage.py`, see [Coverage floor](#coverage-floor)) — skipped if Core sources/tests/`Package.swift`, the coverage baseline and the local Swift/Xcode toolchain match the last successful run (content fingerprint of tracked files, not a time TTL). Dirty working-tree edits count, so `make gate` does not skip stale.
2. **`xcodebuild build`** for `Rppl` (iOS Simulator; embeds Watch) — skipped if app/Watch/project/Core *sources* match the last successful build. Changing only `RpplCore/Tests` does not rebuild the apps.
3. **`xcodebuild analyze` is not part of push.** It is slow and mostly overlaps `build`. Use `make check` (or `XCODE_GATE_ANALYZE=1`) when you want it.

Stamps live in `.git/rppl-xcode-gate/` (shared across worktrees of the same clone). Toolchain (`xcodebuild -version` / `swift --version`) is part of the key, so an Xcode upgrade rebuilds.

Manual gates:

```bash
make gate          # cache + no analyze
make check         # full: ignore cache, tests + build + analyze
make test-core     # RpplCore swift test only
make coverage      # Core tests + coverage floor (what the gate runs)
# commit-stage hooks on everything:
pre-commit run --all-files
```

Force a rebuild without analyze: `XCODE_GATE_NO_CACHE=1 make gate`.

## Coverage floor

`RpplCore` coverage may not go down. [`RpplCore/coverage-baseline.json`](../RpplCore/coverage-baseline.json) records the numbers and [`scripts/check-core-coverage.py`](../scripts/check-core-coverage.py) enforces them. It runs `swift test --enable-code-coverage` and measures `RpplCore/Sources/RpplCore` only, so well-covered tests cannot inflate the figure.

| Rule | Fails when |
|------|------------|
| Total | line or function coverage is more than `tolerance` (0.2 points) below the baseline |
| Critical files | a file in the baseline's `critical` list (session store, transfer, import, motion frames, detection, ...) gains more than `criticalMissedLinesAllowed` (2) uncovered lines |

The baseline only ratchets up. After improving coverage, run `make coverage-update` and commit the new file. Lowering a value needs `python3 scripts/check-core-coverage.py --update --allow-lower` and a reason in the PR. New code in a critical file needs tests in the same PR.

It runs in the [macOS CI](#macos-ci) Tests job, and locally via `make coverage` / `make gate`. Do not merge red. Coverage shows what code runs, not what is asserted: keep tests that fail when the behavior breaks (flip the fix back and watch the test go red).

## Escape hatches (emergency only)

- Skip all hooks: `git commit --no-verify` (do not use as normal workflow)

## GitHub Actions

### Lint (Linux)

Workflow: [`.github/workflows/lint.yml`](../.github/workflows/lint.yml).

On every PR targeting `main`, a GitHub-hosted `ubuntu-24.04` runner runs:

1. **pre-commit** — same **commit-stage** hooks (hygiene, codespell, SwiftLint, legal sync).

RpplCore `swift test` runs in its own workflow, see [Core tests (Linux)](#core-tests-linux).

`xcodebuild` runs in the separate [macOS CI](#macos-ci) workflow.

### macOS CI

`.github/workflows/macos-ci.yml` (free macOS runners while the repo is public) on every PR to `main` and push to `main`: **Build** (`xcodebuild build-for-testing` of the `Rppl` and `RpplWatch` schemes, iOS + embedded Watch + widgets + test runners, no signing; the job is still called `Build app (dry run)` because the ruleset requires that name) uploads `Build/Products` as the `test-products` artifact (a tarball, so the executable bits in the `.app` bundles survive), and every other job runs `xcodebuild test-without-building` against it (`scripts/ci/unpack_test_products.sh` unpacks it and prints the `.xctestrun`), so the app compiles once per run; a broken build fails in a few minutes and the test jobs never start. **Smoke** (app unit tests on an iOS Simulator) and **Tests** (release script tests, Core `swift test` with the coverage floor) follow. Compiler warnings and errors become PR annotations via `.github/xcode-problem-matcher.json` (GitHub shows at most 10 per step); full logs are `tests-log` / `build-log` artifacts. Every UI job runs one throwaway test before the suite: the first app launch on a fresh simulator can take over a minute and used to time out the first test (#579). **UI tests** (`RpplUITests`: tabs, logbook list/detail, add, swipe-delete, parks search, season charts hidden at 3 and shown at 18 sessions) run as a third job (its screenshots go into the run's one `screenshots` artifact, see below) on an iPhone Simulator against a seeded mock logbook: launch argument `-rpplUITest` (Debug builds only) makes `Rppl/App/UITestFixtures.swift` wipe the phone store, seed one tracked (the bundled Watch session, relabelled as a Project 7 wakeboard day) and three manual sessions and freeze `AppClock` at Sat 15 Aug 2026 12:30 (`-rpplUITestSessions N` swaps that for the tracked session plus N-1 generated ones, every other one a rebased copy of the Watch session and the rest manual, 0 = empty logbook; `-rpplUITestNow <epoch>` freezes another moment, e.g. winter for closed parks; `-rpplUITestParkVisits` seeds the Parks screenshot visit counts, and the Parks scenarios default to Sat 5 Sep 14:00 so every listed park is open). Park favourites and the satellite map style are set through their UserDefaults keys as launch arguments (`-rppl.favoriteParkIDs "(id, id)"`, `-rppl.mapUsesSatellite YES`). `RpplScreenshotTests` has one scenario per screen set: logbook with 0, 3 and 18 sessions, tracked and manual session detail, parks open, closed, favourites, map, satellite and park detail. `release-screenshots.yml` runs `RpplScreenshotTests` on release publish (or manually with a tag) and adds the PNGs to the release assets and description. The Watch has its own target, `RpplWatchUITests` (scheme `RpplWatch`, a fourth job on an Apple Watch Simulator; its screenshots come from the `watch-devices` cells): `-rpplUITest` (Debug only) makes `RpplWatch/App/UITestFixtures.swift` wipe the Watch store, seed three tracked Project 7 wakeboard sessions (the bundled example, dates rebased, new session ids) and freeze `AppClock`; `-rpplUITestSummary` also shows the end-of-session summary. `RpplWatchScreenshotTests` covers the start page, sync page, logbook list, session detail and end summary; live recording and HealthKit are not tested. Release screenshots run it too and upload the PNGs with a `watch-` prefix (`iphone-` for the phone). iPhone Duo has three release shots (`RpplDuoScreenshotTests`: folded session list, unfolded session detail, unfolded parks), attached as `duo-*`: a 17 Pro Max stands in, portrait for folded and landscape for unfolded, until the Duo simulator is on the runners. The class skips itself unless `RPPL_DUO_SHOTS` is set (`TEST_RUNNER_RPPL_DUO_SHOTS=1`), so the UI jobs do not run it. **Screenshots** (one `screenshots` artifact and one PR comment per run, made by `Merge layout screenshots`): `iphone/` (the UI tests job), `watch/series11/` and `watch/ultra3/` (the `watch-devices` cells, `RpplWatchScreenshotTests` only, on the products of the one build), `layouts/<ipad|promax>-<default|ax5>/` (the `layouts` cells) and `duo/` (the iPhone Duo stand-in: `RpplDuoScreenshotTests` runs in the `promax-default` layouts cell, a 17 Pro Max folded and unfolded). Landscape shots use `attachScreenshot`, not `app.screenshot()`. `ui-matrix.yml` is only a placeholder for the `Changed paths (UI matrix)` and `Merge UI screenshots` checks until the ruleset stops requiring them. Devices are resolved by name (`scripts/ci/pick_simulator.py`, creates the simulator if the image lacks it). Watch runs go through `scripts/ci/run_watch_ui_tests.sh`: a Watch app launch can hang or fail outright, so a failed run reboots the simulator and runs the suite once more (a warning is annotated and the first log is kept as `<log>.attempt1`); only a full green run passes. Release builds stay in Xcode Cloud. If the runners become paid, drop this workflow; nothing else depends on it.

**UI tests at the largest text size** (`ui-tests-text` in `macos-ci.yml`, cells `se-ax5` on an iPhone SE 3rd gen and `promax-ax5` on a 17 Pro Max, `simctl ui content_size` at `accessibility-extra-extra-extra-large`): the whole `RpplUITests` suite again, on the products of the one build; no screenshots, those come from `layouts`. The Parks tests pick sort and filters through `XCUIApplication+Parks.swift`, which uses the "Sort" and "Filters" bar menus that replace the segments and pills at accessibility sizes.

**Layouts** (the `layouts` matrix in `macos-ci.yml`, PRs touching app/UI code, also manual): `RpplLayoutScreenshotTests` on an iPad Pro 13-inch and an iPhone 17 Pro Max, portrait and landscape, at the default and the largest accessibility text size. It stands in for iPhone Duo (wide and resizing windows) until the Duo simulator is on the runners. The test skips itself unless `RPPL_LAYOUT_SHOTS` is set (`TEST_RUNNER_RPPL_LAYOUT_SHOTS=1`), so the other UI jobs do not run it. Output: one `layout-screenshots` artifact, `<device>-<text>/layout-<screen>-<orientation>.png`, linked in a PR comment.

- Uses `fetch-depth: 0` so `--from-ref` can see base and head SHAs.
- Caches `~/.cache/pre-commit` and the SwiftLint Linux binary.
- Runs `pre-commit run --from-ref <base> --to-ref <head>` so hooks only see PR-changed files.
- SwiftLint install is a **step-level** skip when the PR has no matching paths. The job always reports a status, so you can mark **`Pre-commit (lint)`** as a required check without skipped-job merge blocks.
- Hooks with no matching files are skipped by pre-commit (exit 0).

To enforce: GitHub → Settings → Branches → Branch protection (or ruleset) for `main` → require every status check below. Rule: a check that runs and fails blocks the merge, a check that is skipped does not. This works because no PR workflow has a `paths:` filter: each one always starts and a `changes` job decides which jobs run; a job skipped by `if` reports success, so a required check never stays pending. Require the `changes` jobs too, since a failed `changes` job makes its dependents skip.

| Workflow | Required checks |
|---|---|
| Lint | `Pre-commit (lint)` |
| Core tests (Linux) | `Detect code changes`, `RpplCore tests (Linux)`, `Core test summary` |
| Validate parks | `Validate park data` |
| macOS CI | `Changed paths (macOS CI)`, `Build app (dry run)`, `Smoke (app unit tests)`, `Core and release script tests (macOS)`, `UI tests (iPhone Simulator)`, `UI tests (Apple Watch Simulator)`, `Merge layout screenshots` (fails if any layout cell failed) |
| UI test matrix | `Changed paths (UI matrix)`, `Merge UI screenshots` (placeholders, always green) |
| Marketing assets preview | `Changed paths (marketing)`, `Render App Store assets` |
| Release: preflight | `Changed paths (release scripts)`, `Release script tests` |
| Website deploy | `Changed paths (website)`, `Build website` |

Do not require `Analyze (…)` (CodeQL), the release-only and dependabot jobs, or `release notes` / the `Required screenshots`, `Extra screenshots` and `App Store marketing assets` jobs: they do not run on PRs.

### Cancel on merge

`.github/workflows/cancel-on-merge.yml` cancels a merged PR's still-running CI (the merge gets its own runs on main). It keeps the runs going for "scary" PRs: label `full-ci`, base `release/**`, or changes to `Rppl.xcodeproj/`, `Rppl/Info.plist`, `ci_scripts/`, `scripts/ci/`, release/macOS CI workflows. Pushes to main are never cancelled.

### Core tests (Linux)

Workflow: [`.github/workflows/core-tests.yml`](../.github/workflows/core-tests.yml).

On every PR targeting `main`, on every push to `main` (a merge that breaks `main` shows red before you tag a release) and on manual dispatch, a GitHub-hosted `ubuntu-24.04` runner runs `cd RpplCore && swift test` inside the official Swift image `swift:6.2-noble`, pulled from AWS's public mirror (`public.ecr.aws/docker/library/swift`) because Docker Hub rate-limits the shared GitHub runner IPs, as the non-root runner user (the store tests inject failures with `chmod 000`, which root ignores). The toolchain comes with the image; there is no separate Swift install step. Required-check friendly: no `paths:` filter, so it always reports a status. Check name: **`RpplCore tests (Linux)`**.

A second job, **`Test summary`**, runs after the tests (also when they fail) and feeds the raw `swift test` log to [`scripts/ci/summarize_swift_test.py`](../scripts/ci/summarize_swift_test.py). It writes the result to the job summary and keeps **one sticky comment** on same-repo PRs, updated on every push: the number of tests, and when any fail, a table of the failed tests with file:line and the issue text (or the compiler errors when the build fails). The test job itself stays read-only; only the report job has `pull-requests: write`. Do not make `Test summary` a required check: it is best-effort. Tests for the script: `python3 -m unittest discover -s scripts/ci -p 'test_*.py'`.

Reproduce locally without a Linux machine (needs Docker; drop `--user` only if you accept the permission tests failing):

```bash
docker run --rm --user "$(id -u):$(id -g)" -e HOME=/tmp -v "$PWD":/work -w /work/RpplCore swift:6.2-noble swift test
```

What this does **not** cover: the coverage floor (`make coverage`; Linux coverage numbers differ from Xcode's), the Apple-only code paths below, `xcodebuild`, and the iOS / watchOS targets.

**Keeping Core buildable on Linux.** Core must compile with `swift build` on Linux. Where an Apple-only API is unavoidable it sits behind `#if canImport(...)`, and the Apple build path stays the real implementation:

| Apple API | Linux handling |
|-----------|----------------|
| `Compression` (`COMPRESSION_ZLIB`) | `Platform/RawDeflate.swift`: same raw DEFLATE via system zlib (`CZlib` system library target, Linux only; needs `zlib1g-dev`) |
| `OSLog` | `Platform/LoggerShim.swift`: no-op `Logger` |
| `String(localized:bundle:)` | `Platform/LocalizationShim.swift`: returns the English key |
| `FormatStyle` / `MeasurementFormatter` (`DistanceFormat`, `EnergyFormat`, `TemperatureFormat`) | compiled out on Linux, and so are their tests |
| `ActivityKit`, `AppIntents` (`LiveSessionActivity.swift`) | compiled out except on iOS, the file only holds the shared Live Activity types |
| App Group `containerURL` | `nil` on Linux |
| `URLSession` | `import FoundationNetworking` |

Tests that need those Apple-only paths run only in Xcode / macOS CI.

### Validate parks (Linux)

Workflow: [`.github/workflows/parks-validate.yml`](../.github/workflows/parks-validate.yml).

Spam/junk filter for changes to `RpplCore/Sources/RpplCore/Resources/Parks/*.yaml`. Only runs when park data, the schema, the validator or formatter script, or the yamllint config change. Steps:

1. **YAML lint** — `yamllint --config-file .yamllint.yml RpplCore/Sources/RpplCore/Resources/Parks/` (relaxed house-style config: long lines and no `---` document start are normal for hand-authored park files).
2. **Schema + sanity validation** — `python3 scripts/validate_parks.py` against [`schema/park.schema.json`](../schema/park.schema.json) (hand-kept in sync with `ParkModels.swift` / `ParkOpening.swift`), plus sanity checks: duplicate `id`, out-of-range or `(0, 0)` coordinates, a cable with fewer than 2 points, obvious placeholder/TODO text. It also enforces the house rules in [Parks.md](Parks.md#keeping-a-park-file-tidy): native block-style YAML (JSON-like `{ }` / `[ ]` fail; `python3 scripts/format_parks.py <file>` converts a file in place, `--check` only reports), no em/en dashes or dash-like hyphens in copy, no dead data (`author: Rppl`, `numbered` without slots, `hours_unknown`, month-name rule labels), one price per name and one link per kind, a variant of every free `per` / `note` for each of the park's `languages`, and short comments without URLs. Past opening dates are accepted.

This does not replace human review of park data (sourcing, accuracy) — see the `park-data-collection` skill and its no-guessing/domain-restricted rules.

Fixtures + smoke test: `scripts/parks-tests/` (`bash scripts/parks-tests/smoke_test.sh` asserts each fixture passes/fails as expected and that `format_parks.py` turns `fixtures/flow-style.yaml` into `expected/flow-style.yaml` — run it after touching the schema, the validator or the formatter).

### Opening hours watch

Workflow: [`.github/workflows/opening-hours-watch.yml`](../.github/workflows/opening-hours-watch.yml), Mondays 06:00 UTC and on manual dispatch. `scripts/hours_watch.py` fetches every park's `opening.source_url` (per-park markers in `ops/hours-watch/markers.yaml`) and writes a report to the run summary: markers triggered, page changed without a marker, unreachable. The scan never fails the run for a changed or unreachable park.

For each park whose marker fired, `scripts/ci/hours_watch_issues.py` opens one issue titled `parks: check opening hours of <park-id>` with the label `hours-watch` (created when missing; the job has `issues: write`). If an open issue exists it adds a comment only when the set of fired markers changed, otherwise it does nothing. Issues are never closed automatically: close one after refreshing the park (see the `park-data-collection` skill). Page-changed and unreachable parks get no issue, they would be noise. A failure to write an issue fails the run.

Dry run without a token: `python3 scripts/hours_watch.py --only <park-id> --results r.json`, then `python3 scripts/ci/hours_watch_issues.py r.json --dry-run`. Tests: `scripts/ci/test_hours_watch_issues.py`.

### Marketing assets (Linux)

Workflows: [`.github/workflows/marketing-render.yml`](../.github/workflows/marketing-render.yml) (PRs touching `marketing/`) and the `marketing` job in [`release-screenshots.yml`](../.github/workflows/release-screenshots.yml) (every release or manual). Both install the pinned Playwright Chromium, run `node --test` and `scripts/ci/check_marketing_assets.py` (exact sizes, no alpha) and upload the PNGs; the release job also zips them and attaches the zip to the release. A manual run reuses the screenshot assets already on the release unless `regenerate_screenshots` is ticked. Details, config and local use: [Marketing.md](Marketing.md).

## Xcode Cloud

Xcode Cloud only builds **releases**: publishing a GitHub release creates a tag, the **Release: push release branch** GitHub workflow pushes `release/X.Y.Z` to the tagged commit, and the **Release** workflow archives that branch and sends it to TestFlight internal (one Build Group per version). Merges to `main` and PRs build nothing there; tests run on GitHub ([Lint](#lint-linux), [Core tests](#core-tests-linux), also after each merge), in the local push gate, and once more on the tagged commit before a release archive. Setup, the release steps and promotion to external TestFlight / the App Store (manual, in App Store Connect): [Release.md](Release.md).

The older **Nightly TestFlight** and **PR / Core tests** workflows are retired (they spent the free compute hours). Nightly is gone and `Test - PR` is deactivated in App Store Connect; keep it that way (or delete it).

[`ci_scripts/ci_post_clone.sh`](../ci_scripts/ci_post_clone.sh) runs after clone in every Xcode Cloud build. It requires a `release/X.Y.Z` branch (`CI_BRANCH`) or `CI_TAG`, so any other start fails immediately instead of archiving. Otherwise it runs [`scripts/ci/prepare_release.py`](../scripts/ci/prepare_release.py) and then the release script tests and `swift test` for `RpplCore`, so a failing test stops the build before the archive ([Release.md](Release.md#what-the-build-does)).

Dry-run the failure path locally (no tag, exit 1) or a tag against a throwaway worktree (see [Release.md](Release.md#what-the-build-does)):

```bash
CI_PRIMARY_REPOSITORY_PATH=$PWD bash ci_scripts/ci_post_clone.sh; echo "exit=$?"
```

### RpplCore scheme

Xcode's auto-generated `RpplCore` scheme only builds the library, so `xcodebuild test` fails with "There are no test bundles available to test". The shared scheme in `RpplCore/.swiftpm/xcode/xcshareddata/xcschemes/RpplCore.xcscheme` (whitelisted in `.gitignore`) adds `RpplCoreTests` to its Test action. Run Core tests through xcodebuild locally:

```bash
cd RpplCore && xcodebuild test -scheme RpplCore -destination 'platform=iOS Simulator,name=iPhone 17 Pro'
```

## Notes

- Commit stays light (hygiene + spell + lint). First push after app/Core source changes still pays for `xcodebuild`; later pushes with the same inputs skip it. Core-test-only pushes skip the app build.
- SwiftLint starts lenient; tighten `.swiftlint.yml` over time.
- Unit tests live primarily in `RpplCore` (`swift test`). Keep app targets thin wrappers around Core logic.

## Device pair: one Cmd+R (Watch + iPhone)

WatchConnectivity only pairs apps when IDs match Apple’s rule:

| Role | Bundle ID (dev) |
|------|-----------------|
| iPhone | `nl.dcsbl.rppl` |
| Watch | `nl.dcsbl.rppl.watchkitapp` |
| Companion key | Watch `WKCompanionAppBundleIdentifier` = iPhone ID |

**Preferred (install both, debug Watch):**

1. Scheme **RpplWatch**.
2. Destination = **iPhone 16 Pro + Ultra 3** (paired destination, not Watch alone).
3. Cmd+R — Xcode installs/launches companion iPhone app + Watch app; debugger attaches to Watch.
4. Leave iPhone app open (or reopen from Home Screen). Both should show Connected / green when reachable.

**Phone-first (install both, debug iPhone):**

1. Scheme **Rppl** → destination = physical iPhone → Cmd+R (Embed Watch Content installs Watch app).
2. On Watch: open **Rppl** (or Cmd+R **RpplWatch** after first install).
3. Optional second debugger: **Debug → Attach to Process** → other app (Xcode usually stops the prior debug session if you Cmd+R the other scheme).

**If iPhone still says “Watch app missing”:**

1. Delete **Rppl** from iPhone **and** Watch (old wrong Watch ID / non-embedded install won’t upgrade in place).
2. Prefer scheme **Rppl** → physical iPhone → Cmd+R once (must install iPhone `.app` that contains `Watch/RpplWatch.app`).
3. Then scheme **RpplWatch** → paired destination → Cmd+R (or open Watch app manually).
4. iPhone **Watch** app → My Watch → Rppl → **Show App on Apple Watch** = on.
5. Confirm Ultra is the active paired Watch for that iPhone.

## Dev variant: clean install next to the real one

The real install (`nl.dcsbl.rppl`) holds real sessions. To test first-run onboarding, permissions, or an empty logbook without touching it, build the **Dev** configuration: a second app (same name "Rppl", orange icon) with its own bundle ids, App Group, and iCloud container. Both live on the same iPhone and Watch.

| | Prod | Dev |
|---|------|-----|
| iPhone | `nl.dcsbl.rppl` | `nl.dcsbl.rppl.dev` |
| Watch | `nl.dcsbl.rppl.watchkitapp` | `nl.dcsbl.rppl.dev.watchkitapp` |
| App Group | `group.nl.dcsbl.rppl` | `group.nl.dcsbl.rppl.dev` |
| iCloud container | `iCloud.nl.dcsbl.rppl` | `iCloud.nl.dcsbl.rppl.dev` |

How it is wired: the `Dev` build configuration (copy of Debug, compile flag `RPPL_DEV`) sets `RPPL_APP_GROUP_ID` and `RPPL_ICLOUD_CONTAINER` at project level. Entitlements and `Info.plist` read those settings; `AppConstants.appGroupID` / `iCloudContainerIdentifier` read the Info.plist keys `RpplAppGroupID` / `RpplICloudContainerID` and fall back to prod when absent. The Watch Debug tab (detection simulation, screen size) and debug discard are compiled to show only under `RPPL_DEV`. Plist keys do not take build settings, so the Dev iCloud folder name lives in `Rppl/Info-Dev.plist` (Dev uses it instead of `Rppl/Info.plist`); release builds declare only the prod container.

**One-time setup** (Apple Developer portal, or let Xcode automatic signing create it on the first Dev build):

1. App IDs `nl.dcsbl.rppl.dev` and `nl.dcsbl.rppl.dev.watchkitapp`, App Group `group.nl.dcsbl.rppl.dev`, iCloud container `iCloud.nl.dcsbl.rppl.dev`.
2. Capabilities as prod: HealthKit, WeatherKit, iCloud Documents. The Watch App ID also needs the shallow depth and pressure entitlement; check that it is granted for the new ID first, it is the likeliest blocker.

**Use**

1. Scheme **RpplWatch Dev** (or **Rppl Dev**), paired iPhone + Watch destination, Cmd+R. Same flow as [Device pair](#device-pair-one-cmdr-watch--iphone).
2. Fresh onboarding: delete the orange-icon Rppl from iPhone and Watch, reinstall. Prefs and permissions start empty.
3. Empty logbook too: Dev iCloud data survives a reinstall. Clear it in Settings → Apple Account → iCloud → Manage Storage → Rppl Dev (the Dev iCloud folder name), or delete the folder in Files → iCloud Drive → Rppl Dev.
4. Log real sessions only with the prod app.

**Limits**

- Apple Health is shared: Dev workouts show up next to real ones in Health and Fitness. Delete them there. Health permission prompts are per app and still appear fresh.
- Dev is a local Xcode install only. The Release workflow (tag → Xcode Cloud → TestFlight) builds prod and never the Dev configuration.
- The Dev iCloud container cannot see prod sessions. To test the import picker, copy a session folder into Files → Rppl Dev → Sessions.
- Unsent Watch sessions are lost when you delete the Watch app (see hard constraint 2); use the Dev app for throwaway data only.
