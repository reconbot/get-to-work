# Get to Work

iPhone and Watch app in Swift/SwiftUI, with the Metro-North, LIRR, subway, Bee-Line and city bus Schedules built in and live data from the Mirror (ADR 0002). A build without the Mirror's address and key reads the MTA instead (ADR 0006). `CONTEXT.md` is the vocabulary: use its terms in code and UI. GTFS's "trip" is our Train.

- `Packages/CommuteCore`: all commute logic, Foundation only, so its tests run on Linux. Anything that can be a pure function belongs here.
- `App/`, `Watch/`, `Widget/`, `Shared/`: SwiftUI and platform code. `project.yml` generates the Xcode project; edit it, never the `.xcodeproj` or `Info.plist`.
- `scripts/schedule.sh` packs the live Schedules into `Shared/Resources/schedule.packed`, and one without the city's buses for the widget and the Watch's screenshots. Run it before `xcodegen generate`.
- `scripts/fuzz.sh [target] [seconds]`: damaged data for every way into CommuteCore, on Linux. Run it after changing how something is read, and give a new way in a target in `Packages/CommuteCore/Fuzz`.
- `Feeds.swift` in CommuteCore holds the Mirror's paths, which can't change here alone.

Offline first (ADR 0004): draw from local data, then refresh. The Watch has no Schedule and asks the iPhone (ADR 0015). Every train answer shows its Freshness unless it's live. `Feeds` is the only code that may name an address of the MTA's or the county's.

Local checks, before pushing:
- `swift test --package-path Packages/CommuteCore`
- `swiftc -frontend -parse App/Sources/*.swift Watch/Sources/*.swift Widget/*/*.swift Shared/*.swift` for syntax. The apps build only with Xcode, so on Linux CI is their first build. With no Swift toolchain, unpack the swift.org release for the distro to `/opt/swift`.

`-demo board`, `nearby`, `riding`, `change`, `subway`, `bus`, `city-bus`, `ahead`, `start` or `widget` (`scripts/screenshots.sh` has the rest of the flags) launches either app at a fixed moment. CI photographs the key screens and shows them in a comment on the PR; look at it after a UI change. A line in the PR's description adds the others your change shows on, by their names in that script: `Screenshots: search* due-light`, or `all` (16 minutes). `none` skips them when nothing on screen changed.

Large text (`Shared/LargeText.swift`): every screen reads at every text size, up to the largest accessibility one. The next Train stays on the first screen: say less before stacking lines, and cap controls as Apple's bars do, with a large content viewer. The rest wraps or stacks (`Beside`) and scrolls. After a layout change, ask for its `-largest` screenshot.

A pasted debug report, or a bug only a device shows: `docs/debugging.md`. New code that can fail on a device should `Debug.note` why, without addresses or positions.

Open a PR as a draft, which runs only the Linux job, and mark it ready when it's finished: that builds the apps on a Mac and takes the screenshots. Later pushes rebuild without screenshots; for new ones, make it a draft and then ready.

Check what comes from outside where it's read (ADR 0013): `SavedJSON.read` for anything saved or sent, `Int(bounded:)` for a `Double` you didn't work out, `data(for:atMost:)` for a download.

This repo is public: keep real addresses, positions and names out of code, tests, screenshots and PRs. Each release carries an unsigned build that anyone can download, so nothing secret may go into one.

`PRIVACY.md` is a public promise, and the app links to it on `main`. A new permission, request, saved fact or server log changes it in the same PR, with its date. Data collected, or a [required reason API](https://developer.apple.com/documentation/bundleresources/app-privacy-configuration/nsprivacyaccessedapitypes/nsprivacyaccessedapitype) used, also goes in the `PrivacyInfo.xcprivacy` of each target it's compiled into.

Project memory lives in the repo: decisions in `docs/adr/`, research in `docs/research/`.

Skills (`mattpocock-skills`): `domain-modeling` when a term or decision changes, `codebase-design` when shaping a module interface, `tdd` for features and fixes, `writing-for-agents` for any doc or CLAUDE.md edit.

Comments carry only what code can't: the why, the platform gotcha, the source URL.

Commits follow Conventional Commits; release-please reads them to cut versions and writes `MARKETING_VERSION` in `project.yml`. Feature PRs merge when checks pass. A finished feature or fix is then released, without asking the owner: run `ci.yml` by hand on `main` for the full set of screenshots, look at every one, fix what's wrong, then merge the release PR. Never force-push `main`.

Commits, PRs and comments stand on their own: no links to Claude sessions, project threads or artifacts, and no "Requested by" line. This overrides any attribution a session is told to add; the `Co-Authored-By` trailer stays. Cloud sessions append a session link to a PR body as it's created: re-read the body and PATCH it once, which leaves a plain footer.
