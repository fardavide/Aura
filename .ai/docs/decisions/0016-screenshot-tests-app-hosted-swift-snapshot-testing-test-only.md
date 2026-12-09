# Screenshot tests: app-hosted, `swift-snapshot-testing` (test-only)
SwiftUI screenshot tests for the Timeline screen live in the **app-hosted `AuraTests` target**, not
the `AuraKit` package. Reason (verified, not assumed): only an app-hosted target gives the tests a
real host window, so the full screen lays out and the Liquid-Glass scrubber renders via the key
window. The hostless package test targets render the screen **blank** and never show glass, and they
don't even run on the simulator (they're macOS-host-only via `swift test`). Trade-offs accepted:
(1) a deliberate exception to "all tests in the SPM package" — the UI snapshot tests sit in the app
project; (2) `swift-snapshot-testing` is the **one** external dependency, added to the Xcode project's
`AuraTests` target only (not `Package.swift`), and is **test-only** — it never links into the app, so
shipped code stays dependency-free. Determinism is pinned: a fixed instant, GMT calendar/time zone,
and POSIX locale; every screen is captured in **both light and dark** (theme is a first-class app
feature), with a small perceptual tolerance because glass material is not pixel-identical across
OS/Xcode versions. Two production tweaks were made to support this and are
genuine improvements: the histogram reads the calendar from the SwiftUI environment (was a hidden
`Calendar.current` global), and the screen view-model's self-load is now idempotent so a re-appearance
keeps loaded content instead of flashing the spinner (which also lets the snapshot capture the settled
state). The matrix is **iPhone + iPad (portrait + landscape) × light + dark on the simulator**; reference PNGs
are committed beside the tests. **macOS is intentionally excluded** (verified, not assumed): the macOS
snapshot strategy renders via AppKit's offscreen `cacheDisplay`, which can't capture Liquid Glass,
materials, or `ContentUnavailableView` and ignores the forced dark appearance — it produces
light-mode/blank images, so a faithful macOS baseline isn't achievable here. (It would also have needed
the app sandbox disabled for the test host to write references.) Don't retry macOS snapshots without a
fundamentally different renderer. Known iOS limit: camera tiles can't show live video in a snapshot, so
they render the `unavailable` placeholder.

Coverage was later extended beyond Timeline to the **Cameras grid, Events list, and Settings** screens
(loaded/empty/failed; first-run/saved/error for Settings), through the same matrix runner (renamed
`assertScreenSnapshot` — reference file names derive from the call-site test, so the rename didn't
invalidate baselines). Recording surfaced two things. (1) The grid/list self-load flashed a full-screen spinner on every
re-appearance: `.task { load() }` reset state to `.loading` before fetching, so the first baselines
captured the spinner — and real tab switches flashed it too. The fix is a **refresh-in-place `load()`**
(chosen over Timeline's skip-if-loaded `loadIfNeeded()`, so content also stays fresh): only the very
first load shows the spinner (the initial state), a re-appearance re-fetches behind the current
content, and a failed refresh keeps the last good content instead of a full-screen error — both
behaviors unit-tested in the package.
(2) The reference PNGs must be **excluded from the test bundle**: the synchronized `AuraTests` group
copies every file as a flattened resource, and suites that reuse the same given/when/then test names
produce identically-named PNGs → "Multiple commands produce". The fix is `explicitFolders` +
`membershipExceptions` for `__Snapshots__` on the synchronized group — a folder path in
`membershipExceptions` alone does nothing; the folder must first be an explicit folder reference to be
excludable as one node. Nothing is lost: `swift-snapshot-testing` reads references from the source tree
via `#filePath`, never from the bundle.

One more capture limit (verified with a layer-rendering probe, not assumed): **`SecureField` content
never renders through `drawHierarchyInKeyWindow`** — iOS excludes `isSecureTextEntry` fields from
window/screenshot capture for privacy, and that's the capture path the suite needs for Liquid Glass.
The saved-Settings baseline therefore shows a blank password field on purpose (plain layer rendering
shows the bullets, but can't render glass).
