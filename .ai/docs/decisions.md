# Decisions

Key choices and why (ADR-style, newest last). Several were settled with the user during design —
**check here before re-litigating.**

## Multiplatform (iOS + macOS), not iOS-only
The scaffold is a Multiplatform target and the user wants the native macOS build kept. Don't
re-narrow `SUPPORTED_PLATFORMS`. iOS-only APIs go behind a platform wrapper.

## One local package, feature-vertical, lean targets
`AuraKit` holds many small targets organised `<Feature>/<Layer>` + `Common/*`. Chosen over a
single app target (boundaries by discipline only) and over per-feature micro-packages (more
ceremony). Feature-vertical so the app scales as features grow rather than one giant Domain.

## Strict dependency rule — Frigate is an implementation detail
No Domain may depend on Frigate/networking; enforced by SwiftPM target dependencies, not
discipline. The concrete repo is named for its source (`FrigateCamerasRepository`).

## DI: constructor injection + composition root (no service locator)
Collaborators are passed via initializers; a hand-written composition root wires them. A
`Provider`/registry was considered (the user's other apps use one) but rejected for the core app
to keep dependencies explicit and compiler-checked. Tests bypass the root entirely.

## Errors: Swift 6 typed throws
Repository/use-case boundaries use `async throws(<Feature>Error)` — idiomatic, and the error type
is part of the signature. Each feature owns its domain error; the Data layer maps
transport/decoding failures into it (no HTTP/Frigate vocabulary in the Domain).

## Testing: Swift Testing, given/when/then, handwritten fakes
`@Test` with `given … when … then …` backtick names mirroring the body markers. Handwritten fakes
over mocking frameworks; test data via small local helpers.

## Naming: no consecutive uppercase
Our identifiers use single-capital segments (`Dto`, `Url`, `Http`, `Id`). Apple's own types
(`URL`, `URLSession`, `HTTPURLResponse`, `JSONDecoder`) keep their spelling.

## Settings & connection config
Minimal Settings (connection + theme). Non-secret config → `UserDefaults`, password → Keychain.
The Domain has a pure `ConnectionSettings`; the composition root maps it to the infra
`ServerConfig` (slight duplication accepted to keep the Domain infra-free).

## Authed grid images via a Domain protocol
Grid tiles load `latest.jpg` with auth. The loader is a Domain protocol implemented in Data, so
Presentation never imports Frigate infra and the auth header still reaches images.

## Agent config layout
Behavioral rules → `.claude/skills` (flat, plain names). Commands → `.claude/commands`. Narrative
findings/decisions/status → `.ai/docs/` (tool-agnostic). No `.ai` symlink scheme for skills.

## Live stream via the Frigate-proxied go2rtc path
The live view plays go2rtc HLS through Frigate's `…/api/go2rtc/api/stream.m3u8?src=` route, reusing
the configured base URL + auth (no separate go2rtc port to expose over Tailscale). It's an
undocumented proxy route (verified in 0.16/0.17); the alternative is exposing go2rtc :1984 directly.
The URL builder is isolated in `CommonFrigate` so switching is a one-liner. The player sits behind a
cross-platform wrapper (AVPlayerViewController iOS / AVPlayerView macOS); auth reaches the
`AVURLAsset` via `AVURLAssetHTTPHeaderFieldsKey`. First stream name is used; a picker comes later.

## One shared tab toolbar
Every tab's header is the same shared design component: title, optional subtitle, the tab's own
accessories, then the Settings gear — with one side inset. Screens supply only text and
accessories; they can't restyle the gear or change the inset. Before this, the header bar was
shared but each screen hand-built its own gear and could override the inset, and the tabs drifted
(Cameras' gear ended up smaller and 4pt off). Cameras now shows its title in iPhone landscape like
the other tabs, with its summary chips below it as in portrait, rather than swapping the title for
the chips. Where a layout hides the header (the Timeline's landscape scrubber rail), the same shared
gear appears on its own.

## Events: navigation + camera reuse
The app is a **TabView** (Cameras | Events); Settings opens from a gear in each tab. `EventsDomain`
reuses `CameraName` from `CamerasDomain` (a pure domain→domain dependency) rather than a raw String
or a duplicated type — keeps strong typing without introducing a shared kernel. Event clips play via
SwiftUI's built-in `VideoPlayer` (no PiP needed for a recorded clip), so Events doesn't depend on the
live-player wrapper. Known duplication to revisit: the authed-GET + status→error mapping now repeats
across the Cameras and Events repositories — extract a `FrigateApiClient` (rule of three).

## CommonPlayer: shared cross-platform video/image wrapper
The cross-platform player wrapper (`AVPlayerViewController` iOS / `AVPlayerView` macOS) + the
`platformImage(Data)->Image` helper moved out of `CamerasPresentation` into a shared `CommonPlayer`
target when the Timeline tiles needed the same bridge. Chosen over duplicating the `#if os` player
(a third `PlatformImage` copy was about to appear). `CommonPlayer` holds `VideoPlayerView` (live,
autoplay + PiP), `ScrubbingPlayerView` (externally-owned player, no PiP/controls, for scrub tiles),
`makeAuthedPlayer`, `platformImage`, and the pinch-zoom gesture container with its clamped zoom/pan
math (see the live-view digital-zoom decision). It's infra-free — `VideoPlayerView` takes
`url + headers`, not a domain type. Cameras/Events/Timeline presentation all depend on it.

## Timeline: synced multi-cam preview-scrub grid (v0.1.4)
A new `Timeline` feature vertical mirroring Frigate's Review "Motion" view. **One shared scrub clock**
(`ScrubClock`, a `Date`) is written by the day-timeline drag and read by every tile. Tiles seek
**locally** through a low-res `preview.mp4` (Frigate's preview system; `+faststart` so AVPlayer
range-seeks) — zero network per scrub once buffered. The rate-limit is a per-tile **in-flight
coalescing guard** (`PreviewTileController` behind a `PreviewScrubber` seam so the latest-wins logic
is unit-tested without AVFoundation), **not** a debounce timer — matching Frigate's client. Day
overlays (review markers, motion strip, gaps) come from `/api/review`, `/api/review/activity/motion`,
`/api/recordings/unavailable`, fetched concurrently. Endpoints + scrub rules are mapped in the
`frigate-rest` skill. **Deferred to 0.1.5**: tap → single-cam full-res VOD HLS scrubber (needs an
on-device AVPlayer-vs-hls.js spike first; bound windows to ~1h for the nginx-vod segment cap).

### Live-hour tiles: nearest `.webp` preview frame, not a frozen clip (v0.2.2)
Frigate assembles one `preview.mp4` **per completed hour**; the in-progress hour has **no mp4 yet**,
only cached `.webp` preview frames (`/api/preview/{camera}/start/{s}/end/{e}/frames`). The tile
originally loaded clips only, so at the live edge `clip(for:)` found no covering clip and fell back
to the **latest completed clip clamped to its end** — every tile froze on the last frame of the
previous hour (e.g. stuck at ~21:00 when it's 21:45), while the histogram (from `/api/review*`, on
the 30s auto-refresh) stayed current. The already-built-but-unwired frame path is now wired into
`PreviewTileViewModel`: `prepare` also fetches the range's frames (best-effort — a frame-fetch
failure degrades to the old frozen-clip fallback, not a tile error, since the clips already loaded),
and the scrub resolution is **clip-covers-instant → else nearest frame at or before the instant →
else the latest-clip freeze**. A `.frame(Image)` display case renders the decoded webp (immutable,
`URLCache`-friendly). The nearest-frame pick is a pure `[PreviewFrame].mostRecent(atOrBefore:)`
(unit-tested); the image load reuses the existing `PreviewImageLoading` seam, injected into the tile
VM directly (same pattern as the Cameras grid's `CameraImageLoading`, not a use-case wrapper). Frames
were fetched **once per tile on appear** (tiles keyed off `span.start` and didn't reload on the
auto-refresh, by the live-edge-refresh decision), so continuous live-follow without interaction stayed
a follow-up. (The "a scrub picks up newer frames" assumption here was wrong — a scrub only picks among
already-loaded frames — and it surfaced as a real bug; closed in 0.3.3, see the catch-up decision below.)

### Live-edge auto-refresh, not pull-to-refresh
The span was fixed at screen init, so new footage never appeared without an app restart. A periodic
**quiet refresh** (every 30s, owned by the view's `.task`) re-fetches the day overlays against a span
whose **end is extended to the present** while the **start stays fixed** — so the histogram grows at
the live edge and tiles (keyed on `span.start`) don't reload/flash. The `now` source is injected as a
closure (`@MainActor () -> Date`) so the span advance is deterministic in tests and snapshots. A tick
only fires when it won't disturb the user (`shouldRefreshNow`): never mid-scrub, and over loaded
content **only when parked at the live edge** (within a generous window) — historical footage doesn't
change, so refreshing it is moot and would risk yanking a user inspecting the past. Over a failed
screen it keeps retrying, so a dropped connection self-recovers. `ScrubClock.isScrubbing` — previously
only set in tests — is now driven by the histogram's `onScrollPhaseChange`, making the mid-scrub guard
real. Chose this over `.refreshable` (used by Cameras/Events) because the timeline is a scrub surface,
not a list, and "track live" wants no gesture.

### Timeline catches up on return; tiles live-follow the span (0.3.3)
Reported bug: reopening the app showed the pre-suspension live edge (a "last time" hours old) until a
background tick landed, and the camera tiles stayed frozen at that old instant even after the
histogram refreshed. Three gaps, three fixes — all pinned by view-model tests:
- **The refresh loop only checked after its first sleep**, so a re-entered screen sat stale for up to
  a full interval. It now checks immediately on entry, then sleeps. A scene-active task in the view
  does the same when the app returns from the background (the appearance task doesn't re-fire on
  foregrounding), behind the same should-refresh gate — so it never disturbs a scrub or history
  browsing. That scene task also runs on plain appearance (SwiftUI `.task(id:)` semantics), racing
  the loop's immediate check — so **refresh is single-flight**: concurrent calls coalesce into one
  fetch, which also rules out out-of-order span writes.
- **A refresh never moved the playhead.** After a long suspension the span jumped to the present while
  the playhead stayed hours back: the readout kept the old time, and the live-edge gate then classified
  the user as browsing history, suppressing every further tick. A refresh now moves a playhead that was
  **parked at the old live edge** (within ~a second — sub-second load drift only) to the new one,
  judged **entirely at landing** against the pre-refresh span end. Deliberately much tighter than the
  600s refresh gate, and deliberately at landing: the first draft reused the gate window and a
  pre-await capture, which adversarial review showed would teleport a user re-watching 3–9-minute-old
  footage on every tick, and yank a drag that began *and settled* while the fetch was in flight. An
  active drag at landing always suppresses the follow. (The histogram converges via its own trailing
  re-anchor on content growth — the followed case is precisely the parked-at-the-anchor-edge one; the
  scrubber's scroll→clock binding stays one-way.)
- **Tiles loaded their preview material once** and a span extension never reached them. Tiles now
  re-key their load off the whole span, and a repeated prepare over already-loaded content is an
  **in-place refresh**: clips + frames are refetched, but the active clip/frame is kept, so the playing
  player is not rebuilt (re-fetched clips are value-equal, so the seek path reuses it) and nothing
  flashes. When the load lands it re-applies the **newest requested instant**, not the one captured at
  its start — a scrub arriving mid-refetch wins, instead of the landing snapping every tile back to a
  stale position with no heal path. A transient refetch failure keeps the last good material (frames
  too — pinned by a mutation-killing test) — unlike the first load, which surfaces the error tile; a
  *cancelled* first load (the view re-keyed, tile left the screen) leaves the placeholder rather than
  flashing an error; and a failed tile retries from scratch on the next extension, so tiles
  self-recover with the screen.

Known, accepted exposure: the two view-layer trigger lines — the tile task keyed off the whole span
and the scene-active refresh task — have no automated coverage (package tests can't exercise SwiftUI
task re-keying, and snapshots render one static instant); the view-model behavior they invoke is
fully tested, and the comments at both sites are the guard.

### Timeline tiles stuck on the spinner: the live-edge refresh cancelled the first load (0.3.7)
Reported: on iPhone the timeline "couldn't load" — the camera tiles sat on their loading spinner and
never showed footage. Root cause was the 0.3.3 change above: the tile's load task was re-keyed off the
**whole span** (`.task(id: range)`), and the 30s live-edge auto-refresh advances `span.end` every
tick. Each tick re-keyed the task, so SwiftUI **cancelled the in-flight first load** and restarted it;
the cancel path deliberately leaves the tile on `.loading` (a torn-down fetch is not an error), and
the restart then raced the next tick. A tile whose clip/frame fetch didn't beat the refresh interval —
a slow server, many cameras, a wide preview list — was cancelled just before it resolved, every time,
and spun forever. (Before 0.3.3 the load was keyed off the fixed `span.start` and ran to completion;
the regression was the switch to the mutable whole range.)

Fix: split the tile's two concerns onto **two triggers with different keys**. The first load stays on
`.task(id: range.start)` — `span.start` is fixed for the screen's life, so extending the live edge
(which moves only `span.end`) can no longer cancel it. Following the live edge moves to
`.task(id: range.end)` calling a new `followLiveEdge`, which does nothing while the first load is still
on the spinner (so it can neither race nor duplicate it) and otherwise defers to `prepare` to refresh
material in place or retry a failed tile — preserving every 0.3.3 behavior (live-follow, failed
self-recovery, last-good on a transient failure, latest-instant-wins). Accepted cost: a re-appearance
of an already-loaded tile now runs one redundant in-place refetch (both triggers fire on appear); it's
idempotent (value-equal clips reuse the player) and strictly better than a stranded spinner. This
supersedes the "tile task keyed off the whole span" detail in the 0.3.3 note directly above.

Because `followLiveEdge` reads `.loading` as "first load in flight", the first load must always resolve
to a **non-`.loading`** display or the guard would strand it. Adversarial review found the one path that
didn't: a live-hour first load whose `.webp` frame image fails (clips + frame-list already succeeded)
left the tile on `.loading` — `show` only assigned `.frame` on a successful decode. It now resolves a
failed first-load frame to the `.unavailable` placeholder, so the next extension retries it via
`refreshInPlace` instead of the tile spinning forever whenever the playhead is parked 1–600s behind the
edge (a loaded tile still keeps its last good frame on a transient failure — no flash).

Also hardened the fetch itself: timeline reads now carry a request timeout (`timelineRequestTimeout`,
15s) so a server that accepts a connection but never responds can't hang a load indefinitely — the
best-effort `try?` only catches *errors*, never a silent stall, so the day-timeline overlays (which
gate the whole screen) and a tile's clip/frame list (which gates its spinner) could otherwise block
forever. On a trip an overlay degrades to empty and a tile fails and retries on the next extension.
`followLiveEdge`'s contract is unit-tested (skips while the first load is in flight — including the
held-in-flight regression scenario — refreshes a loaded tile, retries a failed one); the two view
trigger lines themselves stay uncovered for the reason above (package tests can't exercise SwiftUI
task re-keying), so the comments at both sites are the guard.

### Timeline screen stuck on the full-screen spinner: unpinned view model (0.3.9)
Reported: the timeline still "stays loading forever" after the 0.3.7 tile fix. Root cause was
**screen-level**, not tile-level: RootView builds each tab's view model inline in its body, so every
RootView body re-evaluation mints a fresh `TimelineScreenViewModel` born `.loading` — and since the
tab-icon bounce (0.3.2), every tab switch guarantees two body passes (`selectedTab` write, then the
`onChange` bounce-counter bump). `TimelineScreenView` held the model as a plain `let`, so a body pass
landing after the appearance `.task`s started swapped the *displayed* model for a never-loaded one
while `loadIfNeeded`/`autoRefresh` kept driving the discarded instance (an un-keyed `.task` rebinds
only on an appearance, not on a view-value change). The stranded `.loading` model is absorbing: the
periodic tick never reaches it — the un-keyed autoRefresh task keeps ticking against the discarded,
invisibly-`.ready` instance — and the scene-activation catch-up, the one task that *does* rebind
(keyed off `scenePhase`), is gated off exactly in the stuck state because `shouldRefreshNow`
returns false for `.loading`; only an app relaunch recovered. Adversarial verification reproduced it in a minimal
harness: on **macOS** the task/onChange ordering strands the screen on every visit including the
first; on iOS the passes usually coalesce before the task starts, degrading to a spinner-flash +
full refetch per revisit (silently defeating `loadIfNeeded`'s purpose). Cameras and Events were
immune all along — they pin their view model with `@State(initialValue:)`.

Fix: pin the view model in `@State` in `TimelineScreenView`, exactly like the sibling tabs — the
first instance survives for the view's identity lifetime, so the displayed and task-driven model are
always the same object; a connection change still rebuilds it through RootView's `.id`. **The rule
is general: a view that receives an `@Observable` view model and runs `.task` work against it must
pin it in `@State`** (recorded in the swift-style skill). Deliberately *not* changed:
`shouldRefreshNow` still excludes `.loading` (with the pin, `loadIfNeeded` is again the guaranteed
exit, and letting refresh race the initial load would double-fetch), and RootView still mints
throwaway models per body pass (the sibling tabs accept the same cost; caching in the composition
root would add lifecycle concerns for no user-visible gain). Also hardened for parity with 0.3.7:
the cameras `/api/config` read — which gates the Timeline's first paint ahead of the timeline
fetches — now carries the same 15s request timeout (pinned by a repository test), so an
accepting-but-unresponsive server fails into `.failed` (which auto-refresh retries) instead of
holding the spinner for URLSession's 60s default per attempt.

Known, accepted exposures (verified real but rare, not this bug): `URLRequest.timeoutInterval` is an
*idle* timer, so a proxy dribbling ≥1 byte per window evades both this and the 0.3.7 timeouts
(bounding wall-clock needs a session-level `timeoutIntervalForResource`); and `/api/review` is
queried over the full 7-day span with no `limit`, so first paint pays for an unbounded review payload
on event-dense deployments. **Both closed in 0.3.11 (below).**

## Screenshot tests: app-hosted, `swift-snapshot-testing` (test-only)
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

## Test doubles: one shared `TestDoubles` target, every double a `FakeXxx`
All handwritten doubles live in a single **`TestDoubles` package target** (`Tests/TestDoubles`, one
public fake per file), exported as a **test-only library product** — linked by every package test
target and by the app-hosted `AuraTests`, and deliberately not part of the `AuraKit` product, so it
never reaches the app (same rule as `swift-snapshot-testing`). This replaced a zoo of per-file private
doubles (`Stub…`, `No…`, `Empty…`, `Counting…`, `Recording…`, three copies of `FakeHttpClient`): one
configurable `FakeXxx` per protocol — constructor-configured, with invocation tracking only where a
test asserts on it (`fetchCount`, `queriedRanges`, `lastRequest`) — replaces all its variants. One
shared target was chosen over per-feature fixtures modules (the Gradle `testFixtures` shape) because
the fakes are tiny and a solo project doesn't need five more targets. Exception: a fake for an
**internal** protocol (`FakePreviewScrubber` for the Timeline scrubber) stays private in the owning
test target — the shared target can't see the protocol.

## CI: GitHub Actions, jobs split by determinism
The proposed toolchain migration runs CI on **GitHub-hosted `xcode-27`** (Apple Silicon).
Each job selects Xcode 27.0 build 27A266a explicitly and fails if it is missing or mismatched.
The image default and newest installed Xcode are not accepted substitutes. The existing
Xcode 26.6 gate remains on main until the migration is reviewed and lands.
The workflow is **four jobs split by how deterministic each check is**, so a fragile check can't mask a
solid one and the failing signal is precise:
- **Unit tests** — the package suite via `swift test` on the macOS host. Fast, simulator-free, the
  documented local path. The `Aura` scheme deliberately does **not** list the package's test targets as
  testables, so the package tests are driven through SwiftPM, not the app scheme.
- **Build (×2)** — `xcodebuild build` for `generic/platform=iOS Simulator` and `…/macOS`. Multiplatform
  must compile both ways; these also cover the iOS-only `#if os(iOS)` slice that the host-only unit run
  can't. Separate runners sidestep the per-user process limit that back-to-back local builds hit. Built
  **unsigned** (`CODE_SIGNING_ALLOWED=NO`) — a compile-check needs no signed binary and the runner has no
  signing identity, which the native macOS build otherwise demands ("Mac Development" cert).
- **Snapshot tests** — the app-hosted iOS screenshot suite, isolated in its own gating job on a concrete
  simulator. Kept apart because its rendering is environment-sensitive (the committed PNGs were recorded
  locally; glass/font rasterization can drift past the perceptual tolerance on a different runtime). It
  **gates** by choice; on failure a small **HTML diff report** is uploaded as an artifact (see the
  snapshot-artifact decision below), and the fix is to inspect the diff and re-record baselines locally
  — never record on CI.

This required **sharing the `Aura` scheme** (`xcshareddata/xcschemes/Aura.xcscheme`, committed): it
previously lived only in gitignored `xcuserdata/`, so a fresh CI checkout couldn't resolve `-scheme Aura`.

## Timeline: vertical scrubber on iPhone landscape (compact height)
On iPhone landscape the bottom-floating glass scrubber ate the scarce vertical height and squeezed
the camera grid. There, and only there, the screen splits side-by-side and **hides the nav bar** to
reclaim the title-bar height (the Timeline tab has no toolbar items): a single-column scroll of camera
tiles — each sized to the column's 16:9 height so one fills and the next peeks — on the left, and a
**full-height vertical glass card** (~160pt wide) on the right. The trigger is the real
`verticalSizeClass == .compact`, read directly in `TimelineScreenView` under `#if os(iOS)` (a derived
`EnvironmentValues` accessor was rejected — a computed env property doesn't reliably re-invalidate on
rotation). Compact height means iPhone landscape in practice: iPad reports a regular height in every
orientation and multitasking mode (Split View / Stage Manager make only the *width* compact) and macOS
has no size class, so iPhone portrait, iPad, and macOS all keep the bottom card unchanged.

`ScrollableTimelineView` gained an `axis` parameter so one view serves both orientations, and the
vertical card is kept **visually identical to the horizontal one**: a centered blue-line playhead (no
thumb), the same severity-colored histogram, and the same `Day/Hour/Week` zoom at the **same scale**
(an earlier denser vertical scale smeared the bars into a block). The one deliberate difference is
direction — vertical reads top→bottom as **now→past**, so scrolling **up** moves into the past, with
the live edge under the centered playhead. Motion bars grow rightward from a left-edge time-label
gutter; gaps become hatched horizontal bands.

Two layout gotchas, both verified **on-device** (the snapshot didn't reproduce them): (1) `maxHeight:
.infinity` does not survive `glassEffect` — the glass hugs its content and the histogram collapses — so
the card is sized with a **definite frame measured by a GeometryReader**; (2) the split is driven by
**one outer GeometryReader** with explicit child sizes, because a flexible GeometryReader *sibling* in
the `HStack` collapses both panes.

The `.horizontal` path is byte-identical, so only the **iPhone-landscape** snapshot baselines change —
re-record them locally before merging to `main` (the snapshot CI job gates). The iPhone-landscape
snapshot config also **zeroes the safe area**, because the stock `iPhone13(.landscape)` config applies
portrait-style notch/indicator insets that crush the usable height to a sliver — so the baseline now
matches the on-device height.

## Live view: digital pinch-zoom via a gesture container over the platform players
Pinch-to-zoom + pan on the live camera detail is a SwiftUI **gesture container in `CommonPlayer`
wrapped around the untouched platform players** — not a custom `AVPlayerLayer` host (which would
forfeit `AVPlayerViewController`'s free PiP) and not per-platform recognizers. One platform-neutral
implementation covers touch pinch (iOS) and trackpad magnify (macOS). The zoom/pan geometry is a
**pure, clamped value type** — anchor-preserving magnify (1x–10x), pan bounded so the content edges
never pull inside the viewport, double-tap toggling 1x↔2x at the tap point — unit-tested in the
package (`CommonPlayerTests`, the target's first test suite); the gesture wiring stays thin and
untested. All gestures attach as `simultaneousGesture` so the player's own tap-to-toggle-controls
and PiP are never blocked, and because a pinch fires the magnify and drag gestures **together**,
both cumulative values compose against one shared gesture-start baseline (not last-writer-wins,
which jitters). Drag is inert at 1x so navigation swipe-back keeps working; a size change (rotation)
re-clamps the offset through the same math. Fallback if SwiftUI gestures ever fail to reach through
a hosted player view: recognizers in the platform wrappers' coordinators feeding the same math —
not needed so far.

On iOS one thing *did* have to be neutralized: `AVPlayerViewController` installs its **own** pinch
(video aspect fit↔fill) and double-tap zoom recognizers on private descendant views, which raced the
container's gestures — the built-in pinch gave a second, **center-anchored** zoom that desynced the
clamped pan and made the right pinch hard to land (the v0.2.3 anchor fix was downstream of, and
invisible under, this). There's no public API to disable it, so the iOS wrapper walks
`AVPlayerViewController.view`'s subtree and disables every `UIPinchGestureRecognizer` and two-tap
`UITapGestureRecognizer`, re-asserting in `updateUIViewController` since AVKit adds them lazily;
single-tap controls and the PiP button stay live. macOS's `AVPlayerView` has no such on-glass gesture,
so it's iOS-only (v0.2.4, verified on device — this hosted-recognizer conflict can't surface in the
package or snapshot tests).

## No XCUITest target — removed the template `AuraUITests`
The `AuraUITests` target (untouched Xcode-template boilerplate: `testExample`,
`testLaunchPerformance`, `testLaunch` — no real assertions) was deleted from the project and the
shared scheme. On Xcode Cloud's **macOS** test action all three failed with *"Failed to activate
application … (current state: Running Background)"* — a documented headless-runner limitation
(XCUITest must bring the app frontmost, and the runner has no foreground GUI session; Apple
Developer Forums threads 695583 / 721005 / 748570), not an app bug. The tests added no coverage
worth keeping: launch-crash detection already comes free from the app-hosted `AuraTests` suite
(its 6 tests can only run if the `Aura` host app launches, on both platforms), and screen
rendering is covered by the snapshot suite. Skipping via `XCTSkip` on macOS was rejected — it
would keep dead XCTest code (the project tests with Swift Testing) for zero remaining value.
If real UI-flow tests are ever wanted, add a fresh target then; don't expect XCUITest activation
to work on hosted macOS runners.

## Camera ordering: a Settings preference, observed reactively (decided, pre-implementation)
User-defined camera order must apply to every camera list (grid, Timeline, future consumers). It is
a **Settings preference**: `[CameraName]` stored on the one `SettingsRepository` (UserDefaults,
per-device like theme). A per-preference `CameraOrderRepository` was rejected — **repositories are
per entity/aggregate, never per function/preference**. Since `SettingsDomain` now needs `CameraName`,
the cross-feature camera entities move to a pure **`CamerasEntities`** target (zero dependencies,
owned by the Cameras vertical: `CameraName`, `CameraStreamSource`) that other features import —
superseding the Events-era "pure domain→domain dependency, no shared kernel" pattern. Entity modules
are **per-feature** (`<Feature>Entities`), never one global `Entities` kernel — ownership stays with
the feature. This also breaks the dependency cycle the old pattern would create
(`SettingsDomain → CamerasDomain` for the type while `CamerasDomain → SettingsDomain` for observing
the preference). Propagation is **reactive, not
manual**: the repository exposes the order as a stream (current value first, then changes);
`ObserveCameras` in `CamerasDomain` composes `GetCameras` with it and emits the sorted list, so
ViewModels just `for await` — no re-apply-on-appear. Sort merge rules: saved names first in saved
order; unknown (new) cameras appended keeping the alphabetical fallback; stale names ignored by the
sort. Editor saves preserve entries for cameras not currently listed (e.g. server-disabled) after
the visible ones — so a disabled camera keeps its slot at the cost of truly-removed names lingering
harmlessly in UserDefaults. Implementation notes: the editor is a Settings sub-screen (`List` +
`.onMove`, **save-on-move** — every drag persists immediately and live screens re-sort behind the
sheet); its row is hidden until a connection exists. ViewModel `load()` still returns after the
first emission (the `.refreshable` spinner contract) and hands the stream to a VM-owned observation
task cancelled in `isolated deinit`; the Timeline keeps a stream-maintained latest-cameras value so
an order change landing during the timeline fetch isn't lost. The snapshot fixtures pass an empty
saved order, so the committed Timeline baselines are unchanged. Implementation notes: the editor is a Settings sub-screen (`List` +
`.onMove`, **save-on-move** — every drag persists immediately and live screens re-sort behind the
sheet); its row is hidden until a connection exists. ViewModel `load()` still returns after the
first emission (the `.refreshable` spinner contract) and hands the stream to a VM-owned observation
task cancelled in `isolated deinit`; the Timeline keeps a stream-maintained latest-cameras value so
an order change landing during the timeline fetch isn't lost. The snapshot fixtures pass an empty
saved order, so the committed Timeline baselines are unchanged.

## Settings is a menu; server config is a sub-screen; theme saves on change
Once Settings held more than the connection form (camera order, appearance), the main screen became
a menu: a **Server** row pushing the connection form (its own Save button — validation errors live
there — popping back on success), the Camera Order row, and the inline theme picker. The theme now
**saves on change** (no Save step on the menu); **Done** closes the Settings sheet and reloads the
theme and connection. The editor uses the standard toolbar confirmation for **Save**. On first
run the menu offers Server setup, and **Save** starts the connection as soon as validation and
saving succeed. The app then opens Cameras with the saved settings. Validation errors stay in
the editor.

The editor always shows the local and remote address fields and accepts either address on its own.
Both fields can take a host or an HTTP(S) URL. A bare host keeps the setup default of HTTP on port
5000. A full URL uses its explicit port or the scheme's default. Live streaming and authentication
are editable sections below the addresses in the same scrolling form. A single saved address is
used directly. A two-address setup prefers local and falls back to remote. Existing installations
keep their saved keys.

Saving an edit immediately refreshes the Server row. The menu can show the saved address before
it has an active connection. A route badge requires an active connection that matches the saved
configuration.

On a fresh install, the first local request may fail while iOS is still showing the Local Network
permission alert. The session for reads of the server configuration waits for connectivity, with a
30-second limit on the request including the wait. Granting access within that window lets the camera
load continue. The route-selection probe keeps its short deadline so a separate remote address can
still take over quickly. [Apple's Local Network guidance](https://developer.apple.com/documentation/technotes/tn3179-understanding-local-network-privacy)

## CI topology: snapshot gate on GitHub Actions only; Xcode Cloud tests via a package scheme; main is PR-gated
Xcode Cloud's test action cannot run the screenshot suite: its tests execute on simulator VMs that
**don't have the source checkout**, and the reference PNGs are deliberately excluded from the test
bundle (see the screenshot-tests decision) — the snapshot library resolves references via
`#filePath` into the build VM's checkout path, so every test fails with *"No reference was found on
disk"* no matter how fresh the baselines are (verified 2026-07: same commit green on GitHub Actions
and locally, red on Xcode Cloud). The **snapshot gate therefore lives on GitHub Actions only**;
don't point Xcode Cloud at the app scheme's tests again without first bundling the references.

Second verified limitation: `xcodebuild` **silently drops Swift package test targets when testing
through the app project's container** — via `.xctestplan` references (either container-path base)
and via a package-owned scheme invoked from the repo root, all ending in *"There are no test
bundles available to test"*. Package tests resolve only in the package's own context. Hence the
shared scheme **`AuraKitTests`** (committed under `AuraKit/.swiftpm/.../xcschemes/`, all package
test targets, build entry on the library product so destinations resolve):
`cd AuraKit && xcodebuild test -scheme AuraKitTests -destination …` — verified green on the iOS
simulator. **Verified 2026-07-07: Xcode Cloud hits the same limitation** — with the workflow's test
actions pointed at the package scheme, both platforms fail with "1 error, 0 test failures" before
any test executes (it resolves the scheme through the app container). Outcome: **Xcode Cloud runs
no test actions** (archive-only workflow); don't re-add one for the package scheme. The scheme
remains useful locally — it's the only way to run the package suites through `xcodebuild` on a
simulator.

`main` is protected by a GitHub ruleset: changes land via pull request with the four GitHub Actions
checks required; direct pushes are blocked. This supersedes the old commit-directly-to-main flow.

## macOS App Store packaging: category key in the shared Info.plist; mac icon slots must be filled
The first macOS delivery (0.2.0 build 9) was rejected by App Store Connect with **ITMS-90242**
(missing `LSApplicationCategoryType`) and **ITMS-90236** (no ICNS app icon). Two packaging rules
follow. The shared Info.plist carries `LSApplicationCategoryType`
(`public.app-category.utilities` — keep it in sync with the App Store Connect primary category;
iOS ignores the key). And **every mac slot of the app-icon set must reference an image**: with the
mac slots empty, the asset compiler emits *no* macOS icon at all — no ICNS and no icon entries in
the compiled catalog (verified by compiling the pre-fix catalog) — which is exactly that rejection.
Verified toolchain behavior (Xcode 26, identical for Debug/Release and with the archive-time
include-all-icons flag): the generated ICNS is deliberately minimal (16pt and 128pt families only)
while the complete set — including the 512pt@2x the rejection names — lands in the compiled asset
catalog; that pairing is the canonical output of every Xcode 26 Mac build, so store validation
accepts it. The mac slot images are `sips` downscales of the 1024px source — regenerate them
whenever the icon artwork changes.

## Snapshot failure artifact: an HTML diff report, not the raw `.xcresult`
A red snapshot job used to upload the whole `TestResults.xcresult` — ~60 MB of hundreds of opaque
files, useless to eyeball. Instead the CI now uploads a small **self-contained HTML report** showing
only the screens that didn't match: expected (baseline) vs actual (this run) side by side, plus an
in-browser **difference blend** (`mix-blend-mode: difference` over black, so only changed pixels light
up) with an amplify toggle. It reads without Xcode, and across the whole matrix a reviewer sees at a
glance which device/orientation/scheme drifted. Mechanism: `swift-snapshot-testing` writes the
freshly-rendered image on a mismatch to `$SNAPSHOT_ARTIFACTS/<Suite>/<name>.png` — by default a
per-run temp dir **inside the simulator's data container** (effectively unreachable). `SnapshotSupport`
pins `SNAPSHOT_ARTIFACTS` to `AuraTests/__SnapshotFailures__/` (derived from the test's `#filePath`, so
it's correct on any machine, and only if the caller hasn't already set it), which mirrors the
`__Snapshots__/<Suite>/<name>.png` baseline layout **at the same relative path** — so pairing
expected↔actual is a path swap, no `.xcresult` parsing and no attachment-name guessing. A dependency-free
`.github/scripts/snapshot-report.py` builds the report from those two folders; the failures folder is
gitignored. This is also a local DX win: a failing run now leaves a tidy folder of exactly what rendered,
beside the baselines. It handles a brand-new snapshot (no baseline) and the no-mismatch case (build/crash,
not a pixel diff) gracefully. The `.xcresult` is no longer uploaded; deep-log debugging falls back to the
job log or re-running locally.

## macOS Settings: grouped Forms + an explicitly sized sheet
On iOS a `Form` defaults to the inset-grouped look; on macOS it defaults to the *columnar* style
(right-aligned labels in a narrow column, no grouped cards, tight spacing) — which read as unpolished
on the native Mac build. The Settings menu and its Server sub-screen therefore pin `.grouped`
explicitly; iOS is unaffected (grouped is already its default, so the snapshot baselines don't move).
Separately, a macOS sheet sizes to its root content's ideal size and does **not** grow when the inner
navigation stack pushes a detail, so the drill-in camera-reorder list rendered with no room and its
cameras didn't show. The Settings sheet now reserves a minimum frame on macOS so pushed details have
space. Neither gap is caught by the suite — macOS snapshots are intentionally excluded (see above), so
the Mac layout is verified by hand.

## Cameras grid v2 restyle: activity badges, live/offline count, size-class layout
The Cameras screen was restyled to the "v2" design concept (`Cameras.dc.html`): dark 16:9 media
tiles with a LIVE marker, the camera name over a bottom scrim, an **activity badge** (alert = red,
detection = amber), an **offline** treatment, and a **live·offline count** pill in the header. The
existing live-video detail (`AVPlayer` + PiP + zoom) is kept — the design's detail overlay (with
"Talk" two-way audio) is a larger separate feature and its live view is already more capable. The
summary card (RIGHT NOW / TODAY / RECORDING) and Outdoor/Indoor group chips are **deferred**: they
need `camera_groups` (in `/api/config`) and `/api/stats`, neither in the verified `/frigate-rest`
map — confirm on-server first. **IR** and the Ken-Burns drift from the mock are dropped: no verified
per-camera IR signal, and the design's own principle is "calm, tiles never move."

- **Tile activity comes from `/api/review`, not `/api/events`.** Review items carry `severity`
  (`alert`/`detection`) directly and `data.objects` for the label; the Cameras feature reads a recent
  review window and keeps the **in-progress** items (`end_time == null`). Kept local to the Cameras
  vertical (its own `ReviewItemDto`), consistent with the feature-vertical rule; a shared Frigate
  review client is a separate roadmap item.
- **Layout by size class**, mirroring Timeline: `verticalSizeClass == .compact` (iPhone landscape) →
  3-up grid; else `horizontalSizeClass == .compact` (iPhone portrait) → 1-column full-width list;
  else (iPad / macOS) → width-adaptive grid. Deterministic per snapshot config.
- **The view model owns preview loading, not the tile.** An earlier pass had each tile self-load its
  still via `.task` and write the offline result back into the `@Observable` view model that the grid
  header reads — that feedback churned the AttributeGraph during the offscreen snapshot render. The
  view model now loads all previews in `load()` (concurrently, so one offline camera can't block the
  rest behind a timeout) and tiles are pure functions of settled state. This also makes the offline
  treatment and the header count deterministic without depending on an async `.task` settling.
- **Concurrent loading requires concurrency-safe fakes.** Loading previews in a `withTaskGroup`
  surfaced a data race in `FakeCameraImageLoader` — an unsynchronized `Array.append` on its recorded
  list corrupted the heap (a `SIGSEGV`/malloc abort that read as a SwiftUI crash). The fake now guards
  its recorded list with a lock. The production loader is a stateless struct, already safe.

## Cameras grid v2 completion: summary card, group chips, 2 s refresh (0.3.1)
The deferred v2 follow-ups (above) shipped after verifying the two blocking endpoints against Frigate
**v0.17.2 source** (the `/frigate-rest` "never guess" fallback) and recording them into the skill +
`frigate-integration.md`. The card has three columns: **RIGHT NOW** (reuses the existing `/api/review`
activity — the most significant current item, alert over detection then recency; tap navigates to that
camera), **TODAY** (`/api/events?after=<start-of-day>`, counted + broken down client-side), and
**RECORDING** (`/api/stats` disk free + `record` retention). Filter **chips** come from `camera_groups`.

- **Kept local to the Cameras vertical.** Each new read has its own Cameras-local DTO + repository +
  use case (`GetCameraGroups`, `GetTodayEventCounts`, `GetRecordingStorage`) — no dependency on the
  Events feature, matching the existing `ReviewItemDto` precedent and the feature-vertical rule.
- **Verified-contract corrections the source bought us.** (1) `camera_groups.<name>.cameras` is
  `Union[str, list[str]]` — the web UI writes a **comma-joined string**, so the DTO decodes both an
  array and a bare string. `birdseye` is stripped (not a real camera). (2) Frigate 0.17 has **no**
  `record.retain.days`; "days kept" is the **max** of `continuous`/`motion`/`alerts.retain`/
  `detections.retain` `.days`. (3) `/api/stats` storage is **MiB** floats keyed by mount path; we read
  the fixed `/media/frigate/recordings` volume, every key optional.
- **Summary is load-time; only stills + activity are on the 2 s loop.** Groups/today/storage refresh on
  load + pull-to-refresh, not the (now 2 s) still-refresh timer — RIGHT NOW still feels live because it
  derives from the activity that *is* on the loop. Every summary piece is **best-effort**: a failed
  fetch just blanks its slot, never failing the grid.
- **Known cost:** the groups read and the storage read each re-fetch the heavy `/api/config` that the
  camera-list read already pulls (≤3 config GETs per screen appearance, load-time only). Consolidating
  the per-screen config reads behind a shared, request-coalescing `FrigateApiClient` is the standing
  roadmap refactor — deliberately not done here to keep the vertical boundaries clean.
- **Byte counts read the SwiftUI environment locale**, not the process locale — `.byteCount` via
  `Foundation` otherwise formats with `Locale.current` (this machine's), which rendered "1,4 TB" and
  would diverge from CI. Reading `@Environment(\.locale)` localizes with the app *and* renders
  deterministically under the snapshot harness's pinned locale. New snapshot state: **summary** (chips +
  populated card + a selected group).

## Animated tab icons: symbol bounce on the system tab bar (0.3.2)
The root tab icons animate with an SF Symbol **bounce** when their tab is selected, on the
**system** tab bar — a custom tab bar (the only way to *guarantee* arbitrary label animation) was
rejected: it would forfeit the free Liquid Glass bar and each platform's own tab presentation
("don't fight the system"). This rode along with migrating the root `TabView` from the pre-iOS-18
`tabItem` (deprecated in the 26 SDKs) to the selection-value `Tab` API with a typed tab enum,
which is worth keeping regardless of the animation. The bounce is keyed on a **per-tab counter**
bumped on selection change, so only the newly selected icon animates — keying on
`selection == tab` also fires on the deselected icon (a discrete symbol effect triggers on *any*
change of its value). **Verified**: `Tab(value:content:label:)` exists (Apple docs); nothing
animates automatically and legacy `tabItem` strips label modifiers (community consensus through
the iOS 18 cycle). **Not yet verified — check on device**: whether the iOS 26 / macOS 26 system
bars honor a symbol effect inside a custom `Tab` label (historically system bars rendered tab
labels themselves and dropped modifiers; packages offering "custom Liquid Glass tab bars" exist
precisely because of this). Failure mode is benign — icons stay static, no regression. If the
effect is stripped and the animation matters, the fallback is a custom bar, a deliberate
trade-off to re-decide then.

## Timeline: macOS/iPad video-wall grid + continuous scrubber zoom (0.3.4)
The Mac timeline read as broken: `GridItem(.adaptive(minimum: 220))` kept tiles at thumbnail size
on a big window (three cameras huddled in a corner of a 27" display), and the only zoom was the
cycling Day/Hour/Week pill — no pinch, and a preset switch kept the raw scroll offset, so the
playhead re-read it as a different time and jumped. Three changes, shared by iPad + macOS
(regular width):

- **Best-fit wall layout.** On regular widths the grid is sized by a pure best-fit (unit-tested):
  try every column count, tile width = min(width limit, height limit × 16/9), keep the largest;
  the wall centers in the space above the scrubber card. If even the best fit drops below the old
  220pt minimum (many cameras / small window) it falls back to minimum-width columns and scrolls,
  so nothing regresses. Compact width (iPhone portrait) keeps the old adaptive column byte-for-byte;
  iPhone landscape keeps the side-by-side split.
- **Continuous zoom, anchored at the playhead.** The scrubber density is a continuous
  points-per-hour clamped to the week…hour preset extremes; `MagnifyGesture` (trackpad pinch on
  macOS, two fingers on iOS) scales it, and the pill shows/cycles the log-space-nearest preset.
  Every zoom change recomputes the current instant's offset through the same pure offset↔instant
  scale the scroll mapping uses and re-anchors via `ScrollPosition.scrollTo` — also fixing the
  pre-existing preset-switch jump. The `ScrollPosition` binding starts idle, so
  `defaultScrollAnchor` still governs the initial live-edge position.
- **Tiles own their 16:9 canvas.** `aspectRatio(.fit)` over non-resizable content (spinner,
  no-footage symbol) collapsed the whole tile to a thin bar — visible in every committed
  ready-state baseline, and on-device whenever a camera has nothing to show. The canvas is now an
  always-flexible black color with the content overlaid, so a placeholder keeps its slot. All
  Timeline ready-state baselines (iPhone + iPad) were re-recorded for this.

## Live view: bare-layer video host + custom controls — reverses "gesture container over the platform players" (0.3.5)
The gesture-container-over-`AVPlayerViewController` approach above had a structural flaw that the
zoom rework surfaced: `scaleEffect` on the hosted player scales the **whole** view — video *and*
AVKit's transport controls — because they're one view hierarchy, so pinching magnified the play
button, volume, and scrubber along with the picture. And the built-in aspect-fit↔fill pinch could
never be *reliably* neutralized: the subtree-walk that disabled `UIPinchGestureRecognizer`/two-tap
recognizers raced AVKit's lazy, asynchronous (re)installation, so the stray center-anchored zoom
still surfaced intermittently. Both are the same root cause — AVKit bundles video + controls +
gestures — so both are fixed by **not hosting the live video in AVKit's player at all**.

The live video is now a **bare `AVPlayerLayer`** host (`LivePlayerView`, `layerClass` on iOS /
`makeBackingLayer` on macOS) that renders *only* the picture — no chrome, no built-in gestures.
That layer is the sole thing inside `ZoomableContainer`, so the zoom scales only the video; the
transport controls (`LiveControlBar` — play/pause, mute, PiP, a LIVE badge, Liquid-Glass capsules)
are an overlay **outside** the container and never scale. With no AVKit chrome there is no
aspect-fill pinch to race, so the subtree-walk suppression is **gone**. `LivePlayerModel`
(`@Observable`) owns the `AVPlayer`, drives PiP via **`AVPictureInPictureController(playerLayer:)`**
(auto-start-on-background on iOS via `canStartPictureInPictureAutomaticallyFromInline`; a manual
button gated on `isPictureInPicturePossible`), and keeps the audio-session interruption recovery
(rebuild a fresh live item at the live edge). This **reverses** the earlier "not a custom
`AVPlayerLayer` host (which would forfeit free PiP)" call: PiP is now app-owned, which costs a small
amount of glue but is the only way to separate video from controls. One cross-platform host serves
iPhone/iPad + macOS, so the controls-scaling bug is fixed on the Mac too (`AVPlayerView`'s inline
controls used to scale as well).

Two lifecycle subtleties, both caught by an adversarial review before shipping: (1) playback and the
interruption observer start from the view's `onAppear` (`start()`), not `init`, and the `AVPlayer`
is **lazy** — otherwise the throwaway `LivePlayerModel` instances SwiftUI builds and discards on
every `LiveVideoView` re-init (the grid's 2 s refresh loop re-renders the pushed detail) would each
open and abandon an authed stream. (2) A floating PiP window must outlive the view that started it;
since the model is the only strong owner of the controller + player, a file-private
`PictureInPictureRetainer` holds the model while its session is active (added on
`didStartPictureInPicture`, removed on stop/fail) so navigating away doesn't kill PiP.
**On-device verification still owed** (like the prior hosted-recognizer work, this can't surface in
the package or snapshot tests): confirm PiP survives a manual start followed by leaving the screen,
and that auto-PiP-on-background still hands back cleanly. The pure `ZoomTransform` math and its
`CommonPlayerTests` are unchanged; the new host is thin platform glue and stays untested by the same
rule as the old wrapper.

## Every Frigate read bounded (15s) through one shared FrigateApiClient (0.3.10)
The 0.3.7/0.3.9 hardening bounded the Timeline reads and the cameras config read; the other five
Cameras data types (groups, storage, activity, today-events, stills) and the whole Events data layer
still rode URLSession's 60s default. First, each remaining read gained the same 15s timeout via TDD —
one `lastRequest.timeoutInterval` test per repository/loader against the shared `FakeHttpClient`.
Then the thrice-duplicated authed-GET ladder (Basic auth + timeout + status→error mapping) was
extracted into **`FrigateApiClient` in `CommonFrigate`** — the standing status.md refactor, done as
the refactor step of those cycles. Shape decisions:

- The client throws a **transport-vocabulary `FrigateApiError`** (unreachable / notAuthorized /
  serverUnavailable / unknown); each feature's Data layer maps it into its own domain error with an
  exhaustive-switch initializer at the boundary (shared internal mapper in `CamerasData` — six
  consumers; file-private in the single Events/Timeline consumer files). Domains keep owning their
  errors; Frigate vocabulary still never crosses the Data boundary. Best-effort media loaders just
  `try?` the client, which collapses their hand-rolled status checks.
- Repository/loader **init signatures are unchanged** (`config:httpClient:` — each builds its client
  internally), so the composition root and every existing test stood still; the per-repo timeout,
  auth-header, and status-mapping tests keep pinning the behavior through the public APIs.
- `CommonFrigate` gained the **`CommonNetwork` dependency edge** the architecture docs had always
  drawn (`Data → CommonFrigate → CommonNetwork`) but the manifest never needed until now.
  `TimelineHttp.swift` dissolved into the client and its two consumers.
- The timeout is an **idle** timeout (resets whenever bytes arrive), so it also guards the media
  loads (stills, thumbnails, clip downloads) without capping a large clip on a slow link.
- Deliberately **not** the request-coalescing client from the 0.3.1 known-cost note — the ≤3
  `/api/config` GETs per grid appearance remain; that consolidation stays on the roadmap, and the
  client is now the natural seam to add it behind.

## Closing the two 0.3.9 exposures: capped review + wall-clock timeout (0.3.11)
The 0.3.9 note logged two verified-but-rare exposures as candidates for a later pass; this is that
pass. Neither is a live bug — both are hardening against pathological deployments/connections.

- **`/api/review` now carries a required `limit`.** The builder (`FrigateReviewUrl.review`) took no
  `limit`, so first paint's day-timeline markers fetched *every* review item in the 7-day span — an
  unbounded payload on an event-dense server, gating the screen behind it. `limit` is now a
  **required** parameter (no init default — a new call site must choose one), so the omission can't
  recur silently: the day timeline caps at 1000 markers, the Cameras activity read at 100. Frigate
  orders review items **severity asc then start_time desc**, so truncation drops the *oldest
  detections* first — every alert and the newest activity survive, and overall density still reads
  through the motion strip. Pinned by a repository test that routes the review body only to the
  capped URL (an uncapped query falls through to a marker-less body — avoids racing the three
  concurrent overlay fetches for one `lastRequest`) and an exact-URL activity test.
- **`UrlSessionHttpClient` now bounds wall-clock transfer time.** The 0.3.7/0.3.9/0.3.10 timeouts
  are all `URLRequest.timeoutInterval`, an **idle** timer — a proxy dribbling ≥1 byte per window
  resets it forever and holds a gating load open. The client now builds its own `URLSession` from a
  `.default` configuration with **`timeoutIntervalForResource = 600s`**, a whole-transfer ceiling the
  idle timer can't evade. 600s is deliberately generous: it must never abort the largest legitimate
  transfer on this session — a full event `clip.mp4` downloaded for playback over a slow remote link
  — while still ending a genuine stall. (Scrub/live playback rides AVFoundation's own sessions, not
  this one, so the cap doesn't touch HLS/VOD.) The injectable `session:` init param was dropped —
  only the composition root constructs the client, and an injected `.shared` would have silently
  bypassed the bound; `session` is now `internal` so a `CommonNetworkTests` test can pin the
  configured resource timeout.

## One shared, self-refreshing `/api/config` read (0.3.12)
This closes the standing "consolidate the per-screen `/api/config` reads behind request coalescing"
follow-up (0.3.1 known cost, re-noted in 0.3.10) — but **not** with request coalescing, which would
have collapsed nothing: the grid issues its three config reads **sequentially** (the camera list
gates first paint, then the summary's groups and retention), so they never overlap and there is no
concurrent duplicate to de-dupe. What they need is a shared *value*.

A `FrigateConfigProvider` actor (in `CamerasData`, since all three readers are Cameras-owned) holds
the one config body and hands out slices of it. It serves the raw `Data`, not a parsed model, so each
reader keeps decoding its own DTO (`ConfigDto` / `GroupsConfigDto` / `RecordConfigDto`) and the
feature-vertical DTO ownership is untouched. A grid load now costs **one** `/api/config` GET instead
of three — pinned by a test that drives the three readers in load order and counts config requests.

Shape decisions, several of them forced by adversarial reasoning about failure paths:
- **Reactive, not a short-lived cache.** The provider re-reads every 2 minutes and *pushes* to
  subscribers, so `camera_groups` and the retention figures follow a server-side change while the
  grid is open — previously load-time only. The cadence is tied to subscription lifetime (one loop
  serves every observer; it starts on the first and is cancelled with the last), so a closed screen
  stops polling. Chosen over the simpler read-through cache because it fits the existing
  "preferences are observed, not polled" rule and removes staleness rather than merely bounding it.
- **The camera list deliberately does *not* take the cached copy.** It calls a `reloadConfig()` that
  always hits the server, because it is the read behind pull-to-refresh and must reflect the server
  as of now. This costs nothing: the reload broadcasts, so the summary observers refresh off it, and
  it still coalesces with any fetch in flight — a screen load stays at one request either way.
- **The config stream carries `Result`, not just successes.** The first draft emitted only successful
  bodies so subscribers would "keep the last good value" on a trip. That is a deadlock: a view model
  awaiting its first value on an unreachable server would wait forever. Failures are emitted, and
  each repository decides what one means — **the first failure resolves to an empty slot** (no chips
  / no storage figures, exactly the old best-effort behavior, so the screen is never gated on a
  broken read), while **a later failure emits nothing at all**, leaving what is on screen in place
  instead of blanking it mid-session. Both halves are pinned by tests, the "later failure" one by
  asserting the *next* value is a third read's data rather than an empty emission.
- **Groups and storage became `Observe…` use cases**, with the repository protocols streaming;
  storage streams an `Optional` because a blank card slot is a real state. `CamerasRepository` /
  `GetCameras` / `ObserveCameras` are untouched — the camera list stays one-shot, since the list
  effectively never changes at runtime and leaving that well-tested path alone kept the blast radius
  small. `GetTodayEventCounts` stays one-shot too (it reads `/api/events`, not the config).
- The view model still **awaits the first emission** of each observation before `load()` returns, so
  a settled load still means a settled screen — what the snapshot suite and the pull-to-refresh
  spinner both depend on. Its two observation tasks are cancelled in the existing `isolated deinit`,
  and each clears itself when its stream ends so a later `load()` re-subscribes.

Accepted cost, unchanged from before: `RootView` still mints a throwaway view model — and now a
throwaway provider — per body pass. A provider does no work until something subscribes, so an
unused one is inert.

## Full-resolution recordings playback: wall-clock ↔ player-time mapping (v0.3.13)
Tapping a Timeline tile now pushes a single-camera player over the recorded stream
(`/vod/{camera}/start/{s}/end/{e}/master.m3u8`), closing the "deferred to 0.1.5" item above. The
grid keeps its low-res preview scrubbing — that is what Frigate's own web client does, and a wall of
full-res HLS streams is not viable on a phone; full resolution lives on the pushed screen.

Three decisions carry the feature:

- **Player time is not wall-clock time, and the gap between them is computed, not guessed.** The
  server welds a window's recordings into one continuous stream with the gaps removed (verified
  against the v0.17.2 VOD handler: one `sequences` entry, `discontinuity` off). So a seek to
  "14:32:10" has to be converted by summing the footage before it. `RecordingTimeline` (pure,
  Domain) owns that in both directions and replicates the server's own clip rules — trim each
  segment's **reported duration** by the window overhang, then drop what falls under 100 ms or
  reaches 600 s (`MAX_SEGMENT_DURATION`). It follows the reported `duration`, never
  `end - start`: the server builds each clip from the duration, and the two differ in practice.
  Both mappings are **total** — an instant inside a gap resolves to the gap's trailing edge, since
  that is genuinely where playback resumes — with `hasFootage(at:)` as the separate question the UI
  asks so it can say "no footage" instead of silently showing a different moment.
- **One clock hour per window, and the hour is also the window's *identity*.** `MAX_PLAYLIST_SECONDS`
  is 7200, so a whole day in one playlist is out; Frigate's client chunks by the hour and this does
  the same. Crucially `RecordingWindow.containing` takes **no clock** — it returns the whole hour,
  never one clamped to the present. The first draft clamped the end to `now`, which made the
  in-progress hour a *different window every second*: an adversarial review caught that every skip
  then refetched and rebuilt the player, and that reaching the end of the stream reloaded the same
  hour and **rewound to the top of it**, forever. The unit tests all passed because they froze the
  clock — the regressions now drive a clock the test winds forward, and the live edge is recognised
  by "the next hour hasn't happened yet" rather than by the window looking different.
- **Skipping moves in stream time, not wall-clock time.** Ten seconds back means ten seconds of
  footage back, so a skip steps over a gap instead of stalling at its near edge — mapping a
  wall-clock target that lands inside a gap resolves *forward*, which made backward skips out of a
  gap a no-op. Running off either end of the window continues into the neighbouring hour.
- **Transport drives `rate`, not `play()`/`pause()`.** Resuming at 4× would otherwise briefly run at
  1× before the rate reapplied. Play intent is read when a load *lands*, not captured when it is
  issued, so a pause taken while a window was fetching isn't undone; loads carry a generation stamp
  so a slow one that lands after a newer seek is dropped rather than yanking the playhead back.

Unverifiable here, and the one real risk: **AVPlayer against Frigate's VOD HLS is still unproven.**
Frigate's client sets `USE_NATIVE_HLS = false` on every platform and always uses hls.js, so nothing
upstream exercises the native path. Everything above is source-accurate and unit-tested, but whether
`AVURLAsset` loads the playlist, seeks exactly within it, and honours a pre-roll seek needs a check
against the running server. Two smaller unknowns ride along: HLS **segment** sub-requests may not
carry `AVURLAssetHTTPHeaderFieldsKey` (moot on the unauthenticated port 5000 default, not moot
behind a Basic-auth proxy), and the server snaps a head-trimmed clip back to the preceding keyframe
and adds the gained milliseconds to its duration — a blind spot the client cannot see and Frigate's
own client shares, bounded by one GOP and reset at each window.

Snapshot-tested the way the live player already is: recorded video can't render offscreen, so the
transport is split into a `RecordingControlState` value + a bar that is a pure function of it, and
the layout is captured over a black placeholder with no `AVPlayer` built. Three states (playing,
paused at 8×, an hour with no footage) across the device + light/dark matrix.

## Timeline transport + full-resolution tiles — reverses "the grid keeps its previews" (0.4.0)
The scrubber card gained the transport the design has always carried (`Timeline.dc.html`, Option A:
skip ±10s, play/pause, the 1–8× ladder), and pressing play now swaps **every** tile from the low-res
scrub material to that camera's own recording. This **reverses** the 0.3.13 decision above, which
kept full resolution on the pushed single-camera screen because "a wall of full-res HLS streams is
not viable on a phone". That reasoning was written against an unbounded camera count; the user chose
the literal behaviour with the cost understood (`.ai/plan/no-ticket_timeline-transport-fullres/`,
Option 1 of three — the alternatives were a single focused tile, or a cap on how many tiles stream).

Four decisions carry it:

- **Playback is a clock, not a player.** `TimelineTransport` advances the one shared `ScrubClock`
  that the histogram, the readout and every tile already follow; nothing about it streams anything.
  The grid therefore stays synchronised **by construction** rather than by keeping N players in step
  with one another — the alternative (a designated master player others chase) would have made the
  readout disagree with the picture whenever the master stalled. Tiles are followers: each corrects
  its own stream when it drifts more than a second from the clock, and swaps hours when the playhead
  leaves the one it is streaming. Drift between tiles is real and accepted; drift between the clock
  and what the card *says* is not possible.
- **Playing scrolls the histogram; it does not move the playhead.** The playhead is fixed at the
  centre by design, so "the clock advanced" and "the track slid past" are the same event. While
  playing, the clock leads and the scroll follows it, and the scroll→clock direction is switched
  off — reading the time back out of an offset we just wrote fed rounding error into the playhead.
  The user taking hold of the scrubber pauses playback (on the gesture-driven scroll phases only:
  `.animating` is our own re-anchor and must not pause itself).
- **Gaps are stepped over, the live edge stops playback, and play from the edge rewinds a minute.**
  Sitting inside a gap would show every tile the same frozen frame for as long as it lasts, which
  reads as a hung player, so `TimelinePlayhead` (pure) jumps to the far side — ascending order, so
  adjacent gaps clear in one pass. Nothing is recorded past the live edge, so playback stops there;
  pressing play while parked on it backs up a minute rather than stopping again on the first tick,
  which also closes the "Play does nothing at the live edge" follow-up left open in 0.3.13.
- **An hour with no footage is not a tile failure.** A tile whose hour holds nothing playable — or
  whose read failed — falls back to its preview material and records that hour as abandoned, so the
  follow doesn't refetch it on every one of the ~10 ticks a second; it rejoins full resolution at the
  next hour that has footage. Playback carries on around it either way. The tile keeps `isPlaying`
  separately from "is streaming" for exactly this reason.

`RecordingWindow`/`RecordingTimeline`/`GetCameraRecordings` are reused unchanged from 0.3.13 — the
tile is a second consumer of the same wall-clock↔player-time machinery, so the hour-window rules and
the gap mapping have one implementation, not two.

The 0.3.13 risk carries over **multiplied**: AVPlayer against Frigate's VOD HLS is still unproven on
a real server, and this now opens N of those streams at once rather than one. Two things to watch on
the running instance: total bitrate at the real camera count, and whether 4×/8× produces smooth
playback at all (nginx-vod-module is not known to publish I-frame-only playlists, so a high `rate`
may degrade to stepping). The transport clock is correct regardless of what the streams manage.

Snapshot coverage adds a **playing** state (transport showing pause at 4×) to the timeline suite.
It is deterministic because `now` is injected and frozen: `run()` measures real elapsed time, which
is zero against a frozen clock, so the tick loop can't advance the playhead mid-capture.

## Timeline detail: one camera on its own time axis (0.5.0)
`Timeline Detail.dc.html` (Claude Design) applies to the screen a tile push opens — one camera, one
time axis, playhead fixed at the centre. The user scoped this to the **core screen**: the mock's
activity list, its Hour-zoom preview filmstrip and its Save-frame / Clip-export actions are
deliberately out, and so is the `IR` badge (Frigate exposes no day/night flag; the mock fakes it with
a CSS filter) and the discrete `1× / 2× / 4×` digital-zoom chip (the live view's `ZoomableContainer`
gesture already covers that capability).

- **Timeline reads are scoped by a `TimelineScope` enum, not an optional camera.** `allCameras` (the
  tab) and `camera(name)` (the detail) are both named states, so no caller has to interpret a `nil`.
  The Data layer maps the scope to a `cameras=` query on all three review endpoints and **omits the
  param entirely** for all-cameras — `cameras=all` is only documented for `/api/events`, and omission
  is the shape already proven in production.
- **The detail track is centre-anchored (`TimelineViewport`), not scroll-offset (`TimelineScale`).**
  The tab's track lives in a `ScrollView`, so its geometry is a function of a scroll offset. This one
  has to drive an `AVPlayer` seek from a drag, which a scroll offset models badly — so the viewport is
  a pure function of the playhead instant, the density and the measured length, and the drag is
  *anchored* (instant at gesture start + total translation) rather than summing deltas. Both types
  stay; they answer different questions.
- **Scrubbing seeks within the loaded hour and defers the window swap to the release.** A drag that
  leaves the hour would otherwise fetch a playlist per drag frame. In-hour seeks are tolerant (±0.5s,
  cheap); the settle on release is exact. The readout follows the finger throughout.
- **The readout keeps the instant asked for, even inside a gap.** The stream welds gaps away, so
  reading the position back off the player would collapse a gap-side instant onto the footage that
  actually resumes there and quietly report the wrong time. The periodic time observer therefore
  updates the readout **only while playing** — paused, the playhead belongs to whoever positioned it.
- **The day-overview bar is derived, not fetched.** `DayOverview` rolls the already-loaded motion
  buckets into 24 hourly means (mean, not peak — a peak saturates on one burst). Frigate's own
  `/api/{camera}/recordings/summary` would be a second round trip per day step for the same picture.
  The bar's mean and the track's bars share one measured axis length so the outlined window is honest.
- **Motion bars are drawn at the resolution of the data.** Bucket width comes from the buckets
  themselves (the server picks the scale from the span — ~5 min over a 7-day span), not from a
  constant. The mock's fine-grained bars are generated data; pretending to that resolution would be a
  false claim about the footage.
- **Three arrangements, chosen by size class exactly as `TimelineScreenView` already does.** Compact
  height → the mock's full-bleed footage plus a 168pt vertical rail; compact width → the panel floats
  over the bottom on glass; regular width (iPad, macOS) → the mock's hero with the panel spread wide
  beneath it. The phone-upright case departs from the mock, which puts the panel *below* a fixed-height
  hero with the activity list under it: without that list the layout would leave a third of the screen
  empty, so the panel floats instead — the app's established language (the Timeline tab, the live view).
- **The hero chrome renders against a forced dark color scheme.** The hero is a dark surface whatever
  the app's appearance — the footage is, and so is the black it falls back to — so resolving
  `primary`/`secondary`/`thinMaterial` against dark is what keeps the badges and the no-footage state
  legible in a light-mode app.

`RecordingControlBar` / `RecordingControlState` / `RecordingPlayerLayout` are superseded by
`RecordingTransportBar` / `RecordingDetailState` + `RecordingDetailActions` / `RecordingDetailLayout`.
The screenshot suite grew from 3 states to 5 and covers all three arrangements through the existing
device matrix; baselines were re-recorded locally and inspected.

## Screenshot tolerance: widen the per-pixel threshold, keep the area budget (0.5.0)
The recording-player suite went red on CI while passing locally. Chasing it produced two wrong
answers before the right one, both worth recording so the next person doesn't repeat them.

**Wrong answer 1 — "the renders differ".** They don't, much. The CI captures match the committed
baselines to 9 pixels out of 2.96M (iPhone portrait) and 11 of 8.96M (iPad landscape), worst channel
delta 1/255. Note the baselines are **16-bit Display P3**: `sips`, BMP conversion and every other
8-bit tool silently truncate them and will report a pair as identical when it isn't. Decode at 16
bits or don't bother.

**Wrong answer 2 — "so drop the perceptual comparator".** `perceptualPrecision < 1` does route
`compare` through Core Image with colour management disabled, and the library's own source warns that
virtualized hardware without a GPU "falls back to a CPU-based OpenGL ES renderer that silently fails
when a Metal command is issued" — every GitHub-hosted runner. But switching to the byte branch
(`perceptualPrecision = 1`) fails **locally**: re-rendering an iPad frame redraws ~26% of it — the
whole Liquid-Glass panel — by 1–15/255, while the text and shapes drawn *on* the glass stay stable.
Glass is genuinely not deterministic, which is exactly why the perceptual tolerance was there.

**The fix** is to spend the tolerance on the right axis. `perceptualPrecision` sets the per-pixel ΔE
threshold ((1 - value) × 100); `precision` is the fraction of pixels allowed to exceed it. The glass
drift is a per-pixel problem, so the threshold moves — 0.95 → **0.87**, i.e. ΔE 5 → 13, clearing both
the local drift and the ~10.1 worst pixel the GPU-less runner scored. The area budget `precision`
stays at **0.98**: that is the real gate, and a moved control, a wrong colour or dropped text exceeds
ΔE 13 across far more than 2% of a frame. No baselines were re-recorded.

The cost, stated plainly: a regression that shifts colour by less than ΔE 13 without moving anything
is now invisible. Glass forces that trade — the alternative is a gate whose verdict depends on
whether the machine running it has a GPU.

## Timeline overlays: day-sized sequential windows + live-edge delta refresh (0.5.1)
Field report: opening the Timeline took the user's Frigate server down for a while — the web UI
"offline", the Home Assistant entity Unavailable — and playback on the new detail screen never got
a chance to start. The cause is server-side but the client was pulling the trigger: Frigate 0.17's
`/api/recordings/unavailable` handler is an `async def` that scans the window's recording rows once
per bucket **on the API's event loop** (`no_recordings`, `frigate/api/media.py`, verified v0.17.2 —
details in `frigate-integration.md`). Our 7-day × ~2000-bucket query froze the entire API for tens
of seconds per call on a modest machine; the tab re-issued it every 30s at the live edge, and 0.5.0
added the detail screen doing the same **ungated**, every 30s, even while browsing history. The
client's own 15s timeout makes it worse, not better: uvicorn grinds each abandoned request to
completion while the next tick queues another.

The fix keeps the feature and re-shapes the traffic:

- **Overlay reads are windowed to at most a day and issued sequentially, newest first**
  (`OverlayWindow.windows`; the `GetDayTimeline` use case now returns an `AsyncStream` of
  `DayTimelineSlice`s). Cost of the quadratic endpoint drops roughly linearly with the window
  count, each event-loop hold shrinks from tens of seconds to sub-second, and the server breathes
  between windows — HA polls keep answering. The walk **stops at the first failed window** (the
  repository throws only when *all three* endpoints fail — one failing endpoint still degrades to
  empty, per the 0.1.4 best-effort rule) so an unreachable server isn't asked for six more days.
  Coverage is tracked as a suffix (`overlaysLoadedBack`) and the next refresh resumes the walk.
- **The strip's resolution is pinned from the full span** (`OverlayWindow.bucketDuration`, floored
  to whole seconds) and passed through the repository per window — per-window derivation would
  have made a day-window read come back at 60s buckets, 5× the rows *and* mixed bar widths.
- **A periodic refresh re-reads only `[previous end − one bucket − 60s, now]`** and merges it in
  place (`DayTimeline.replacing`): slices replace exactly their window — markers by overlap (an
  in-progress marker reaches the present, so any live-edge window supersedes it; `/api/review`'s
  overlap-with-NULL-end clause guarantees the fresh copy is in the response), motion buckets by
  half-open containment, gaps clipped at the seam and re-welded when two windows each hold half.
  Slice content is clipped to its window first — overlap queries answer generously, and the canned
  fakes answer every window identically; without the clip both would duplicate.
- **The detail screen's refresh is now gated at the live edge** exactly like the tab's (browsing
  history re-reads nothing), and **the tab paints its grid before the overlays** — `.ready` with
  empty overlays right after the cameras land, slices streaming in behind — so a server with only
  its activity endpoints down no longer blanks the screen (the repository had always promised
  that; the view model finally honors it). A timeline-fetch failure can no longer fail the screen,
  only a camera failure can — the `.failed`-on-timeline-throw path was unreachable in production
  and is gone.

Deliberately unchanged: the 30s cadence (each tick is now ~200s of data instead of 7 days), the
7-day span, and the `/api/review` per-window `limit` (1000). Known, accepted exposures: motion rows
straddling a window seam belong to neither window's query (`start_time > after AND end_time <
before`), so a seam bucket can read one segment low — invisible at 5-minute buckets; and overlay
history loaded at open is not re-read while the screen stays up, so a server-side review deletion
only disappears on the next screen entry. Fixing the endpoint upstream (bisect + threadpool) is
worth filing with Frigate; until then this access pattern is the contract — recorded in
`/frigate-rest`.

## Timeline detail: top-slot zoomable video, resume-after-scrub, sticky Live, fling, one track language (0.5.2)
A user-reported batch against the 0.5.0 detail screen and the tab scrubber. Ten items; the preview
**thumbnail filmstrip stays deferred** (its own follow-up — thumbnails need `AVAssetImageGenerator`
over the authed preview clips plus a cache, too much rider for this change), and the mock's
Save-frame / Clip-export remain out of scope per the 0.5.0 decision.

- **The video gets a *slot*, laid out — not floated over.** On the phone the footage was centred in
  a full-bleed surface with the glass panel overlaid, so the panel covered its lower half. The
  arrangements are now real stacks: portrait a `VStack` (video slot on top, panel below), landscape
  an `HStack` (slot beside the rail) — the resting picture **cannot** be covered by construction,
  and no `@State` height measurement is involved (a measured panel height settles a pass later,
  which the snapshot suite can't tolerate — the `RecordingScrubTrack` lesson).
- **The detail video zooms like the live view, and overflows its slot on purpose.**
  `ZoomableContainer` (the live view's pinch/pan/double-tap container) now takes an explicit
  `clipsContent`; the phone slots pass `false`, so zoomed footage spills out of the slot and slides
  **under the glass panel** — by design, the panel refracts it — while the iPad hero keeps clipping
  to its rounded frame (nothing overlaps it there). The hero chrome and the panel sit outside the
  container and never scale (the 0.3.5 rule, applied here).
- **The screenshot suite can now *see* the layout contract.** A `cameraAreaHighlights` environment
  flag makes `RecordingDetailLayout` outline the **surface** (orange — everything zoomed footage
  may cover, drawn above the panel since the surface legitimately runs under it) and the **initial
  camera slot** (green — what the controls must never cover). One `detail-areas` snapshot state
  records both, so a panel creeping over the slot turns up in a baseline diff instead of on a phone.
- **Interacting with a timeline resumes the playback it paused.** Both surfaces paused on grab and
  never resumed. `TimelineTransport` gained `beginInteraction`/`endInteraction` (the scroll phases
  report begins repeatedly — the play state is captured only on the first; `pause()` stays for the
  deliberate tile-push stop) and the detail VM does the same for `beginScrub`/`endScrub`, including
  across a caught fling. An explicit play/pause taken mid-drag clears the pending resume — newest
  intent wins. The day-overview bar's drag was a raw exact-`seek` per frame; it now runs the same
  begin/scrub/end trio (cheap tolerant seeks while dragging, exact settle, resume after).
- **"Live" is an intent the view model owns, not a ≤1s instant comparison.** The chip went red on
  `goLive` and grey a second later: the periodic time observer reports the player's true position,
  which parks seconds behind the wall clock (segments land late), and the old
  `span.end − instant ≤ 1s` read that drift as history. `followsLiveEdge` is now set by deliberate
  moves that land on the edge (goLive, a drag clamped to the span end, opening a tile at the edge)
  and cleared only by deliberate moves away — the observer's drift never touches it; the state's
  `isLive` is stored, not computed. `goLive` also **settles half a second inside the newest clip**
  (readout, footage check and shown frame agree — parked *at* `span.end` the half-open footage
  check reads "no footage" for the very frame on screen).
- **Playing out the live hour refetches it once — revising 0.3.13's "no second fetch".** Playback
  catching up with the newest footage now refetches the *same* window: new footage carries playback
  straight on (a de-facto live follow, ~segment latency, chip red); none stops it at the edge. The
  0.3.13 regression this guarded against — reload + rewind to the top of the hour, forever — stays
  pinned: the refetch seeks to the caught-up instant (no rewind) and a no-growth result stops
  playback (no loop), with a value-equal refetch skipping the player rebuild entirely so the
  picture doesn't blank. Pressing play while parked at the edge self-heals the same way: the player
  fires end-of-stream, the refetch finds what recorded meanwhile, playback continues.
- **A thrown track glides.** `ScrubFling` (pure, unit-tested) restates UIScrollView's `.normal`
  deceleration on a per-second base; the detail track's drag release runs it on a 16ms loop through
  the existing anchored-scrub path and settles with `endScrub` — so the window swap and the resume
  behavior fall out unchanged. A new grab cancels the glide but keeps the scrub open (resume intent
  survives); the span's edges stop a glide dead. The tab's scrubber already had ScrollView inertia.
- **One track language everywhere (`TimelineTrackStyle`).** The tab's histogram drew severity as
  bar *color* at a fixed 3pt width; the detail track drew green motion + a marker lane; the day bar
  drew alert ticks only. All three now share the detail's vocabulary: green motion bars at the
  **resolution of the data** (hairline-separated), review markers as red/orange **pills in their
  own lane**, `TimelineHatch` for no-footage (the tab hand-rolled an identical hatch — now the
  shared one), and the day bar ticks all severities. Each surface keeps its own axis conventions;
  it is the vocabulary that is unified, not the geometry. Rewriting the tab's gap bands also fixed
  the **vertical** axis drawing them 1pt tall (inverted coordinates — the vertical axis maps later
  instants to smaller offsets).
- **The stacked panel matches the mock.** The clock gained small trailing seconds (the tab's
  landscape readout shape; AM/PM dropped rather than trailing *after* the seconds), and the
  portrait transport is the mock's single row — cluster leading, speed + Live trailing, **small
  controls** (at regular size the row's minimum width overran the phone and silently pushed the
  whole layout past the screen edges — the first bug the new `detail-areas` highlight baseline
  caught), with a `ViewThatFits` two-row fallback for narrow split-view windows and large Dynamic
  Type.

An adversarial review pass (four dimension reviewers, two refuters per finding) reshaped several
of the above before landing, and the guards it forced are part of the contract:
- `advanceToNextWindow`'s post-refetch state writes are gated on **whether the load actually
  applied** (`load` now answers it) — a scrub or skip taken during the in-flight catch-up is newer
  intent, and the superseded refetch must neither re-mark the playhead live nor pause what the
  user resumed.
- `endScrub` is **scrub-generation guarded**: the settle can suspend on an hour fetch, and a new
  grab taken meanwhile owns the playhead — the older settle yields, and the resume intent
  survives to the settle that is actually last. `beginScrub` also invalidates in-flight window
  loads over loaded content (the drag owns the playhead; a landing load must not yank it) —
  deliberately not during the very first load, which must keep its right to resolve the spinner.
- The **glide is owned by the panel**, not the track: every playhead-moving verb runs through a
  coordinated actions wrapper that settles a running glide first (two drivers would fight over
  the playhead frame by frame), `beginScrub` cancels without settling so a caught glide's session
  carries its resume intent into the new grab, and the panel's `onDisappear` settles an abandoned
  glide. Both draggable strips also settle on **gesture cancellation** (a `@GestureState` reset is
  the only signal SwiftUI gives when `onEnded` never comes) so playback can't strand paused.
- `goLive`'s settle runs only over a `.ready` display — after a failed live-hour fetch the
  timeline still describes the old hour, and settling against it would teleport the readout.
- The tab histogram's **vertical gap bands really were still 1pt** in the first cut (the
  pre-existing `max(start + 1, …)` clamp ran before the reordering, collapsing it) — the band is
  now ordered before the minimum is enforced, which is the fix the earlier bullet describes.

## Timeline detail: the Hour-zoom preview filmstrip (0.5.3)
The mock's last deferred piece (out of scope in 0.5.0, explicitly spun off in 0.5.2): at Hour zoom
the scrub track fills with preview stills, one per slot of footage. Day/week zoom stay stills-free
— a cell there would be sub-cell-width noise, and each zoom flip would re-render every slot.

- **Slots live on a fixed ten-minute epoch grid** (`FilmstripSlots`, the `RecordingWindow`
  pattern): a slot keeps its identity — and its cached thumbnail — while the viewport slides
  around it, so scrubbing never re-renders a still. The grid is clipped to the span at both ends;
  at Hour density (480 pt/h) a slot is an 80pt cell.
- **Two materials, resolved per slot** (`RecordingFilmstripStore`): a completed hour renders
  through `AVAssetImageGenerator` over that hour's **authed** low-res `preview.mp4`
  (`makeAuthedAsset`, extracted from `makeAuthedPlayerItem`; ±30s tolerant seeks — the preview is
  ~1fps and a slot stands for ten minutes, so the nearest keyframe is indistinguishable and far
  cheaper). The live hour (no mp4 assembled yet) shows the nearest still preview frame **at or
  before** the slot — the same `mostRecent(atOrBefore:)` the tiles use, and the filter is also
  what keeps a historical gap slot from borrowing a *current*-hour still: every listed frame is
  newer than such a slot, so none qualifies.
- **Cached per (material, slot), regenerated only on material change.** The cache key is what the
  thumbnail was rendered from, so the one legitimate churn — the live hour completing into a clip
  — regenerates exactly those slots, and nothing else ever does. A failed render stays unresolved
  (retried by a later batch) rather than caching the failure.
- **Material is fetched once per span**, not per batch: scrubbing slides the slots inside a frozen
  span, so the clip/frame lists re-read only when the live edge extends it (the 30s overlay
  refresh cadence) — no fetch-per-drag-frame. A failed clips read keeps the last good material and
  leaves the span unmarked so the next update retries; frames stay best-effort on top (the tile's
  rule). The cache is bounded (144 slots ≈ a day); overflow evicts the slots farthest from the
  batch just requested.
- **The strip draws behind the track's canvas** so motion, markers, hatching and the pre-span wash
  stay legible over the stills, and the generation seam (`FilmstripThumbnailGenerating`) is
  internal — its fake lives in the owning test target, per the internal-seam rule. Cells are
  hairline-separated (the motion-bar separator), aspect-filled, on both axes via the now-shared
  `TrackGeometry`.
- **Snapshots capture the placeholder cells.** Network images can't render in a snapshot, so the
  store degrades to stable `.fill.tertiary` cells whenever material is missing — the new
  `detail-hour` baseline records that state across the matrix, and the six existing detail
  baselines are untouched because the strip is pixel-inert outside Hour zoom.
- The store rides `RecordingPlayerViewModel` (constructor-injected, built in the composition root
  with the Frigate preview provider + image loader), so thumbnails survive zoom flips and
  arrangement changes; the update trigger is a `.task` keyed on (slots, span) — a playhead tick
  that merely slides the cells re-requests nothing.

## Timelines open at Hour zoom; the live stream links to its camera's timeline (0.5.4)
Two small user-called improvements, one of them with an architectural edge worth recording.

- **Hour is the default density on both timelines.** The tab's scrubber opened at Day while the
  per-camera detail already opened at Hour (unchanged since 0.5.0) — so the two surfaces disagreed,
  and the tab's live edge, which is what a screen entry is about, arrived a few points wide. The
  tab's initial density is now the Hour preset; the pill and the pinch still reach Day and Week,
  and nothing else about the scale changes. This moves every Timeline-tab snapshot baseline (the
  histogram is drawn at 480 pt/h instead of 120), so those references must be re-recorded locally.
- **The live stream carries a Timeline button, and the Cameras vertical still does not depend on
  the Timeline one.** The destination is `RecordingPlayerView` — a Timeline screen — reached from a
  Cameras screen, which a direct `CamerasPresentation → TimelinePresentation` edge would buy at the
  cost of the first feature-to-feature *presentation* dependency in the package. Instead the grid
  takes the destination as an injected `@ViewBuilder` (`CameraGridView` is generic over it) and the
  composition root supplies it, exactly as it already supplies view-model factories: the link is
  wired where every other cross-feature wiring lives, and neither vertical learns about the other.
  The detail toolbar opens the destination on the camera stack. The button is also available for
  cameras without a live stream. The destination reads the current instant as the push resolves
  and opens at the live edge.
- **The toolbar stops inline playback before pushing the timeline.** The timeline can start its
  player while the outgoing camera view is still visible during the transition. The toolbar releases
  the camera's media item first. Returning to the camera starts a fresh item at the live edge.
  Picture in Picture retains the stream while it owns playback.

### The snapshot gate did not catch the Hour default — the area budget has a small-chrome blind spot
Recorded because it falsifies a claim the previous entry made in good faith. The 0.5.0 tolerance note
says `precision` (the **area** budget, 0.98) "is the real gate … a moved control, a wrong colour or
dropped text blows past ΔE 13 over far more than 2% of the frame". This change is a counterexample:
switching the tab's default density relabels the zoom pill (**Day → Hour**, the pill resizing with
the word) and redraws the histogram bars at 4× density, and **all four Timeline states passed on CI
against references that still depict "Day"**. 2% of an iPhone frame is ~59k pixels; the pill is ~11k
and the bars, being thin strips over a mostly-empty track, add roughly as much — about 1% together,
comfortably inside the budget.

The tolerance is **not** being changed here: tightening `precision` is what the glass drift already
spends `perceptualPrecision` on, and trading one for the other needs a local measurement pass, not a
guess. What changes is the rule of use — a green snapshot run means *nothing moved across a large
area*, not *the screen is unchanged*, so **baselines are re-recorded whenever a change alters what a
screen depicts, green run or not**. A stale reference is worse than a red one: it silently becomes
what every later diff is measured against, and the same budget then hides drift stacked on top of an
image that was already wrong. The Timeline-tab references are in exactly that state until they are
re-recorded locally against the Hour default.

## A live stream is rebuilt on return from the background, not resumed (0.5.5)
Reported bug: coming back to the app with a camera's live view open left a frozen picture that no
control could revive — only leaving for Cameras and reopening the stream worked.

Two independent causes, one repair. The system stops feeding a backgrounded video layer, so playback
is stopped by the time the user returns and nothing re-starts it: `onAppear` (which owns `start()`)
does not re-fire for a view that never disappeared. And even when it is re-started, `play()` has
nothing to show — a live HLS window rolls off in seconds, so the item the player is holding is stale
or outright failed after any stint away. That is the same shape as the audio-session interruption
handled since 0.2.x, and it takes the same repair: **swap in a fresh item, which starts at the live
edge**, rather than un-pausing the old one. `LiveVideoView` forwards `scenePhase` to the model, which
latches on `.background` and rebuilds on the next `.active`.

Three refinements the naive "rebuild on `.active`" misses:

- **Losing focus is not backgrounding.** A banner on iOS or another app's window on macOS only makes
  the scene `.inactive`, and playback survives it — rebuilding there would reload the stream every
  time the user glances at another Mac window. Only a real `.background` arms the latch, so the
  `.background → .inactive → .active` return still fires exactly once.
- **The rebuild waits for the picture to be ours.** Picture-in-Picture kept playing while the app was
  away and still owns the video when the scene goes `.active`; a stream the user paused should stay
  paused. Both cases only *mark* the item stale, and the rebuild happens where playback is handed
  back (PiP stopping) or resumed (the play button) — which also fixes pressing play after a
  background, previously a second way to get a picture that never comes. The PiP branch recovers
  *before* releasing the session retainer, which may be dropping the last reference to the model.
  Ordering between the scene phase and the PiP delegate callbacks is not guaranteed, and this shape
  is correct either way round.
- **A model that never started is left alone.** Lifecycle recovery is gated on `didStart` so it
  cannot build the lazy `AVPlayer` behind `start()`'s back — the 0.3.5 invariant that keeps the
  throwaway `LivePlayerModel` instances SwiftUI discards from opening authed streams.

The five paths are unit-tested against a real `AVPlayer` in `CommonPlayerTests` by asserting item
*identity* across the transitions (rebuilt vs. kept) — no server, no simulator, and nothing that
depends on a frame actually decoding. What that cannot cover is the failure itself: only a device
suspends the layer and rolls the live window off, so the on-device check is recorded in `status.md`.

## A user-chosen app icon; the system stores the choice (0.5.6)

The shipped icon is a lit ring — a halo, for the name — replacing a stock camera glyph on a blue
gradient. Six alternates ride along, all treatments of the same ring rather than different marks,
so switching between them still leaves the same app on the Home Screen.

Four decisions worth keeping:

- **The system is the source of truth for which icon is showing.** There is no preference mirrored
  into `UserDefaults` beside it. The platform already remembers the choice across launches and
  reinstalls, and a second copy could only ever drift from it — so the switcher reads through, and
  the settings repository is untouched by this feature. This is the one preference in the app that
  is *not* stored by us until the seasonal icon change below.
- **The dark appearance keeps the hue.** An early idea was to put the amber variant in the dark
  slot. That slot is not a second icon: it fires on the system appearance setting, which has
  nothing to do with the app, so a hue change there reads as a different app every time the phone
  goes dark. It also only pays off in one appearance of four — tinted and clear are derived from
  luminance and discard colour entirely. The dark artwork is therefore the same ring re-lit for a
  dark ground, and the amber ships as an alternate the user picks deliberately.
- **Where the platform cannot swap icons, the row is absent, not disabled.** The capability is a
  property on the switcher, and the composition root turns it into an optional view-model factory —
  the same shape already used to hide Camera Order before a server is configured. macOS therefore
  loses the row without a single `#if os` in feature code.
- **Alternates live in the asset catalog**, declared through `ASSETCATALOG_COMPILER_ALTERNATE_APPICON_NAMES`
  with `INCLUDE_ALL_APPICON_ASSETS`, which generates the `CFBundleAlternateIcons` entries at build
  time — no loose PNGs at the bundle root and no hand-written plist. Both settings are scoped to the
  iOS SDKs, because the alternates are iOS-only and an unscoped setting makes every macOS build warn
  that it cannot find them.

Verified end-to-end in the simulator rather than by inspection: the picker switches the icon and the
Home Screen follows. That run also settled an open question — **iOS still shows its own "You have
changed the icon" alert**, and there is no supported way to suppress it, so the picker is written as
a deliberate choice rather than a toggle.

Icon artwork is generated from SVG rather than hand-drawn per size: full-bleed square and opaque
(the system applies the mask; baking the squircle would double it), with the small macOS sizes drawn
from a simplified body — the echo rings turn to mush below 32pt — instead of downsampled.

### Seasonal icons temporarily take precedence over the chosen icon

The picker saves the user's chosen icon and the Seasonal Icons switch in per-device Settings.
On the first refresh after an upgrade, the displayed icon becomes the saved choice before any
automatic change. iOS remains the source for the currently displayed icon.

Seasonal Icons is enabled by default. The calendar uses Gregorian dates and the device's time zone.
Christmas is active from December 1 through January 7 inclusive. The app checks when it becomes
active and when the local calendar day changes while it is open. Outside that window or with the
switch off, the Home Screen displays the saved choice. A choice made during the season is saved for
later, and Christmas can also be chosen manually year-round. iOS shows its icon change alert when
the displayed icon changes. The icon picker is available on iPhone and iPad.

## Timeline tab: Aurora restyle keeps the scrolling strip and adds a hero tile (0.6.0)

The tab is restyled, not redesigned: it keeps its scrolling 7-day strip (fixed centre playhead,
pinch zoom, pause-on-grab, auto-refresh) rather than the mock's fixed 24h well, so several things
the mock draws do not exist here and are omitted rather than faked — the `00:00…24:00` axis label
row, the day/night mood pill (no data source), and the dashed "now" line (the span always ends at
`now()`, so the line would sit on the track's own trailing edge, half-clipped, marking a boundary
the edge already marks).

Five decisions worth keeping:

- **The hero tile exists on compact width only**, driven by a `ReviewMarker` that now carries a
  `camera` and a tracked-object `label` (both required, no defaults). It is the camera with the
  most-recently-started active alert, falling back to the first camera — so a hero position always
  exists, it just isn't always caused by an alert. The hero and the grid live in **one** `ForEach`
  behind a custom `HeroGridLayout`, so a hero swap is a reorder, not a re-parent: `Camera.id`
  preserves identity across the flip, and a tile's player/`.task`s never rebuild because of it.
- **The hero follows the playhead at 1Hz**, and only from `load()`/`refresh()`/that loop — never
  from `scrub(to:)`, which fires once per scroll offset (up to 60–120Hz during a drag or fling).
  Recomputing the hero at that rate would republish `@Observable` state and re-lay-out the grid
  mid-fling; a one-second latency on an alert boundary is imperceptible.
- **iPad takes a fixed 3-column grid (no hero); macOS keeps `TimelineGridLayout.bestFit`** (0.3.4
  stands) — a third size-class property, `usesFixedColumnGrid`, carries the split. It is a
  *platform* discriminator as much as a size-class one (iOS regular width vs. macOS, which reports
  regular width too but has no room for a 28pt title in its title bar), so it also gates the
  screen's large toolbar title away from the Mac title bar. It is the file's third `#if os(iOS)`
  site, beside the two existing size-class properties.
- **The Timeline tab's inline sheet is grabber-less**, amending decision #5's "grabber on all three
  sheets": this card is not dismissable by drag, so drawing the grabber would advertise a drag that
  does nothing — the dead-control rule extends to affordances, not just whole controls. The
  presented Settings sheet is unaffected and keeps its drag indicator.
- **Not every token the plan asked for landed in CommonDesign.** `AuroraTextStyle.titleCompact` /
  `.screenTitleCompact`, `AuroraNumeralStyle.tileClock`, `AuroraBadgeSize.compactWord` and a flat
  (non-`glassEffect`) `auroraChip` variant were requested but not added; every call site takes the
  plan's own documented fallback instead (`.headline`, `.screenTitle`, `.rowSummary`, `.compact`,
  and the flat capsule spelled inline from `.auroraChipFill`/`.auroraChipBorder`) and says so at the
  point of use, so nothing was blocked and nothing silently drifted from the mock's intent.

## Aurora restyle: Settings is a flush aurora sheet with row summaries (0.6.0)

The Settings sheet drops the 0.5.0 floating-card idiom for a full-width sheet flush to the bottom,
rounded only on top (r30) with the system grabber and the gradient rim, presented on the
`CommonDesign` sheet colour — the same colour the screen paints behind its own form, so the
presented chrome and the content agree; the darker backdrop colour is the mock's page *behind* the
sheet and has no place in the app. The menu is still a grouped `Form` (macOS keeps `.grouped` and
the reserved sheet frame) themed with flat catalog tokens, never a second glass layer — which is
why the theme control uses the recessed-well container rather than the glass one. Three rows gained
summaries so the menu answers before it is tapped: Server shows `host:port` (or 'Not configured' on
first run), Camera Order shows the live camera count (omitted, not dashed, until it arrives or when
the read fails — the pushed screen owns the error), App Icon shows the current icon's artwork and
name read through the system switcher (no mirrored preference). That count costs a real
`/api/config` read when the menu appears, and the pushed order screen costs another: the camera list
deliberately never serves the cached config (0.3.12), and the provider coalesces only reads already
in flight — accepted, because a stale count on the screen that reorders cameras is worse than a
request. The Theme picker is the `CommonDesign` segmented control because a system segmented
`Picker` cannot take the gradient selection; it still saves on change, and the sheet now reloads the
root on *every* dismissal (Done or swipe) so a chosen theme always applies. Done is disabled with a
stated reason on first run, when there is nothing yet to dismiss to. Navigation-bar titles are
Urbanist via a principal toolbar item, so the sheet head matches the rows under it. The tab bar
stays the untouched system bar: its active colour, the Done/Save/Retry buttons and every link are
tinted by the now-filled `AccentColor` (pink pair), which is also where the spec's `#C9B8FF` link
colour was collapsed — one accent, not two; on macOS that accent only shows when the user's system
accent is Multicolour, which is the platform's rule, not ours. Server's Save moved from the toolbar
to a bottom safe-area inset as the gradient action button, the one place the full gradient is
allowed on this screen, and the one placement that survives a keyboard in compact height.

## Aurora restyle: the Cameras wall gets a hero (0.6.0)

The Cameras tab root drops the summary card and the live-count pill for a chip row (activity,
today's tally, storage, and — only when non-zero — an offline count) plus the existing group-chip
row, over a custom `CameraWallLayout` that gives the wall a hero tile. The hero is the visible
camera with the most recently started **alert**, never a mere detection — `CameraGridViewModel`
exposes it separately from `rightNow` (which does promote a detection when it's the only activity),
precisely so the 2s activity-refresh loop cannot reorder the wall for ordinary motion; the swap
animates (`.smooth(duration: 0.35)`) rather than snapping. The hero is a property of the *layout
style*, not the view model alone: `CameraWallLayout.Style.hasHero` is what tells the view whether to
iterate the hero-led `wallCameras` or the plain `visibleCameras`, and which tile (if any) draws with
`.hero` styling — so the compact-height (iPhone landscape) 3-up wall has neither hero styling nor
hero ordering, and nothing moves there for lack of a hero to earn the move. `heroCamera`,
`wallCameras`, `rightNow` and `offlineCount` are all narrowed to `visibleCameras`, the group-filtered
list: the header chips now describe exactly the cameras the wall shows, so a group with no visible
camera renders neither a stale activity chip nor an offline count for a camera the filter just hid.
Every tile — hero and non-hero — lives in **one** `ForEach` behind the one custom `Layout`, because
SwiftUI identity is structural: splitting the hero into a second container would re-parent a tile on
every swap and rebuild its decoded-image `@State`. `liveCount` is removed; `offlineCount` and
`isOffline(_:)` already carry every bit of state the live-count pill conveyed.

The wall's assigned tile size also controls the preview crop. A fill-scaled image belongs in an
overlay on the tile's flexible background. When it participates in measuring the tile, its aspect
ratio can expand the tile past its assigned frame and cover its neighbors on the wide wall.

## Aurora restyle: Timeline detail is a flush sheet on a full-bleed video slot (0.6.0)

The recording player overturns the 0.5.0 "floating card" for this screen: the sheet is flush to its
edge (bottom on iPhone/iPad portrait, trailing for the landscape rail) via the same `auroraSheet`
every other panel now uses, and the video slot is full-bleed with no rim — mock L107 draws none here,
unlike the Live screen's framed card, so this screen's frame stays absent rather than forcing one
recipe onto both. The landscape rail gains the Live control it previously omitted (a state the user
could not leave is a dead-control violation regardless of how rare the layout is). Four controls that
used to swallow a press — the two marker-jump buttons and the two day-step chevrons — are now visibly
disabled at the ends of their range rather than silently doing nothing. `TimelineTrackStyle` and
`TimelineHatch` (owned by the Timeline-tab slice, landed first) are consumed as-is: their paint now
delegates to `CommonDesign`'s `AuroraTrack`, so this screen's day histogram and scrub track share
motion-intensity colouring and the gradient playhead with the tab's strip for free. The zoom picker
is `AuroraSegmentedControl` with the full brand gradient (`.diagonal`) on its selected segment, not
the quieter `.badge` gradient other segmented controls use — this control is the screen's own primary
action, not a peer of the transport row.

## Aurora restyle: Events severity comes from a local `/api/review` join (0.6.0)

`/api/events` carries no severity, so an alert is no longer guessed from a label heuristic: a
Events-local read of `/api/review` for the loaded window is joined to the event list by id — an
event is an **alert** when an alert-severity review item lists it in `data.detections`, otherwise a
**detection** (`EventSeverity`, a new required field on `Event`, no default — every call site updates
or the compiler catches it). This is Frigate's own classification, not Aura's approximation, and it
is what the ALERT tag, the gradient thumbnail ring, and the "Latest Alert" hero card actually mean;
the hero reads "Latest Event" on a day with no alert rather than lying about severity it doesn't have.
The subtitle's "Today · N events" count is honestly scoped to the loaded window (no `after=` filter,
`limit: 100`) rather than a second authoritative read — the Cameras tab already owns that number.

## Aurora restyle: Live gets a framed video card, one arrangement rule for both size classes (0.6.0)

The live stream sits in a 16:9 card with the gradient frame and a soft violet glow, the LIVE pill
moved inside the card (top-left) rather than floating above it, and the transport controls become a
floating glass pill below the card instead of an overlay on the video. `LiveVideoArrangement` (`.card`
/ `.fill`) is the one pure rule behind both regular-height (framed card, pill below) and compact-height
/ landscape (full-bleed video, controls overlay) layouts — derived once from `verticalSizeClass` and
unit-tested independently of the view, rather than two `#if` branches drifting apart inside
`LiveVideoLayout`. The bare-`AVPlayerLayer` / `ZoomableContainer` contract is unchanged: the video
stays the container's only child, the zoom transform never touches the frame or the controls.

## One zoom-chrome curve (`AuroraZoomChrome`) drives every player's border + glass fade (0.6.1)

Live and Timeline detail each zoom their video independently, but the chrome around the picture now
follows one shared rule instead of two screens drifting apart: at rest the gradient border is fully
opaque and the ambient glass bleed is off; as a pinch begins the glass fades in while the border stays
put; past a fixed midpoint the border and the glass fade **together** down to zero, reading as the
picture filling the screen with no card left to frame it. `AuroraZoomChrome` is a pure `Sendable`
struct (`init(scale:fillScale:)`, `fillScale` defaulting to 3) computing `borderOpacity`/`glassOpacity`
from the live `ZoomTransform.scale` via two `smoothstep` ramps — unit-tested directly
(`AuroraZoomChromeTests`) rather than only through a screenshot, since the pinch-zoomed state isn't
reachable in the offscreen snapshot harness (no gesture recognizer to drive).

`fillScale` is a single tuned constant, not a per-arrangement computation of the exact zoom level at
which a given card's edges reach its own canvas — Live's card, and Timeline detail's stacked/rail/split
slots, are all different sizes against different canvases; threading exact fill geometry through every
one of them buys a distinction nobody would perceive pixel-for-pixel over one well-chosen threshold.

Two things had to change for the curve to actually render everywhere it's used:
- `auroraFrame(cornerRadius:lineWidth:borderOpacity:)` gained the `borderOpacity` parameter (default
  1, so still-image call sites are unaffected) — it fades only the rim; the clip and padding stay put
  so the picture never jumps size as the border dissolves.
- `AuroraZoomBleed` takes `opacity` as an explicit external parameter (previously computed internally
  from the transform) so one `AuroraZoomChrome` value drives both the frame and the bleed in lockstep.
  It **must** be added as `.background` *after* `.auroraFrame` in the view chain, never before —
  `auroraFrame` clips everything composed before it to its own rounded rect, so a bleed added earlier
  gets silently clipped down to the card's own bounds and never shows past its edge. This was exactly
  why the ambient bleed only ever appeared on Timeline detail (which drew no frame/clip at all) and
  never on Live (whose `.auroraFrame` call sat after the bleed's `.background`) before this fix.

Timeline detail's video slot gains a border for the first time here, reversing the 0.6.0 decision above
("Timeline detail is a flush sheet on a full-bleed video slot") — full consistency with Live's framed
card won out over that screen's original full-bleed-only treatment. It reuses Live's card constants
exactly (22pt corner radius, 1.5pt rim) so the two screens' resting video reads identically.

## The zoomed picture grows unbound past its own frame, instead of staying boxed inside it (0.6.2)

0.6.1 above shipped a frame that faded its border and an ambient bleed together, but never changed
what the *picture itself* was allowed to do: `ZoomableContainer` was always given an explicit,
fixed-size frame (the rest-state card's own dimensions), so a pinch only ever scaled the picture
*inside* that fixed box, clipped hard at its edge — "fills the screen" was never literally true, no
matter how far you zoomed, and an ambient blurred copy behind the box (`AuroraZoomBleed`, now
deleted) grew unclipped in its place, which from the user's side read as "the picture goes behind
glass" rather than as the picture itself getting bigger. Reported directly from a TestFlight build,
clarified over two rounds after an initial wrong fix (scaling `auroraFrame`'s own clip radius, which
still only affected the frame, not the picture's growth) — the working description: "I want the box
to stay where it is, visually... the image and the box [are] unbound. The image is inside the box,
but while zooming the image grows (with blur effect), and the box fades. When the image reaches the
full screen, the box should be completely faded... The box (border) should not grow in size."

Fixed by giving `ZoomableContainer` **no explicit frame of its own** in `LiveVideoLayout` — it now
expands to the full live canvas (the enclosing `ZStack`'s `.frame(maxWidth: .infinity, maxHeight:
.infinity)` already provides that), and clips only at that outer boundary. `video` inside it is
still sized to the card's rest dimensions, so at scale 1 it reads exactly as before; scaled up by a
pinch, the same picture now grows past where the frame sits, eventually filling the whole canvas.
The frame itself (`AuroraZoomFrame`, replacing `auroraFrame` on this codepath) is a plain,
non-clipping overlay sized once to the card's rest dimensions — it never resizes, only fades
(`AuroraZoomChrome.borderOpacity`), exactly matching "the box should not grow in size." The border
effect's own timing was already correct and unchanged; what changed is what it's layered over.

`AuroraZoomChrome.glassOpacity` became `imageBlurRadius: CGFloat` (same hump-shaped curve, same
timing) — a constant screen-space `.blur()` applied to the picture *after* it's scaled, not a
separate ghost layer's opacity. This directly implements "the image grows (with blur effect)... the
more you zoom, the more the image un-blurs" — the picture blurs as it starts growing past the frame,
then sharpens back up as it approaches filling the canvas, ending fully sharp with zero blur and zero
border. Verified with a throwaway diagnostic at realistic phone-screen dimensions and the real
`maxBlurRadius` (24pt) before touching production code, given two prior wrong guesses on this exact
feature in the same session.

Timeline detail's slot keeps its existing size (the caller's `.aspectRatio(16/9, contentMode: .fit)`)
as **both** the rest-state card and the outer growth boundary, since zoomed footage must still never
spill into the timeline panel beside it (an existing, unrelated constraint) — there is no separate,
larger canvas to grow into there, only the same border-fade-and-blur-then-sharpen treatment as Live.

At rest (scale 1, `borderOpacity` 1, `imageBlurRadius` 0) every code path is unchanged from 0.6.1, so
the full screenshot suite passed with zero baseline changes — confirmed before this was wired in.

A side effect worth knowing about: since `ZoomableContainer` on Live now spans the full canvas from
the start (not just the small card), its pinch/pan gesture recognizers — attached to that same view
— are recognized across the whole canvas too, not just within the card's small visible bounds. This
incidentally addresses a separate complaint ("it is difficult to zoom, as you can act only on the
box") without any gesture-specific change.

## The "Timeline sheet flush behind the tab bar" fix (0.6.1) never actually shipped (0.6.3)

Reported again from a TestFlight build as if new: the Timeline-detail scrub-track sheet floats as a
fully-rounded card with gaps on every side instead of sitting flush behind the tab bar, square
bottom corners, exactly the bug the 0.6.1 changelog claims was fixed. `git log --all` found the real
fix commit (`d8e1a2f`, "Timeline tab: actually fix the sheet gap") sitting on a stale local ref,
**not an ancestor of `origin/main`** — its `AuroraSheetModifier` rewrite (glass/border/glow moved
into a `.background(alignment:)` closure with `ignoresSafeArea` *inside* it, per the "only a
background layer's independent geometry reaches the true edge" finding recorded when it was first
built) was lost during this session's repeated squash-merge branch recreation
([[squash-merge-branch-hygiene]]): a cherry-pick pass treated its content as already captured by a
sibling commit's squash and dropped it, and nothing in the review or test suite caught the gap
because `AuroraSheetModifier`'s own re-recorded baselines (isolated host, `.background`-based
flushness reads correctly there too) still passed — only a *real* `TabView`'s floating tab bar
exposes the difference, and the app was never actually run against one before the affected PR merged.

Fixed by re-applying the exact diff from `d8e1a2f` on a fresh branch off `origin/main` (the source
change only — its binary snapshot re-recordings were stale against baselines re-recorded several
times since, for unrelated reasons) and re-recording the 6 Timeline `ready-*` states fresh.

The general lesson: a cherry-pick that "looks captured" by a squash needs to be verified by diffing
the *resulting file content*, not just by recognizing a similar commit message nearby — and a fix
that only manifests inside real system chrome (a real `TabView`, a real `NavigationStack`) needs
that chrome checked again after any branch surgery, not just a green isolated-host suite.

## The blur only masks the picture that's grown past its frame, not the whole picture (0.6.4)

0.6.2's `.blur(radius: chrome.imageBlurRadius)` was applied to the *whole* zoom container, so at
mid-zoom the entire picture read as blurred — including the center, which was never meant to lose
sharpness at all. Reported directly: "while mid zoom, the whole image is blurred… it must be
blurred only outside of the box!"

Fixed with the standard SwiftUI two-layer technique for a partial/graduated blur (there's no public
API for a masked-radius blur): a non-interactive mirror of the same content, scaled and panned
identically to the real one via the same `zoomTransform` value, sits behind everything, blurred and
expanded to fill the whole canvas; the real, sharp, gesture-driving `ZoomableContainer` sits in
front, `.mask()`ed down to just the card's own rest-state rect, so the sharp copy is all that shows
there and the blurred mirror only shows through where the picture has grown beyond it. Verified via
a throwaway diagnostic at a fixed mid-zoom scale before touching production code (a static diagnostic
can't drive `ZoomableContainer`'s private gesture state, so it replicates the composition by hand
with a hardcoded scale, same technique used earlier in this session for the unbound-growth check).

`.mask()` does not affect hit-testing (confirmed: `ZoomableContainer`'s gestures attach via
`.simultaneousGesture` on a view with an explicit `.contentShape(Rectangle())`, which fixes the
hit-testable region independent of any visual mask a caller composes around it afterward) — so the
whole-canvas gesture area from 0.6.2 is unaffected by adding the mask on top.

## Timeline detail's picture grows past its own card too, matching Live (0.6.4)

0.6.2 deliberately kept Timeline detail's growth boundary equal to its rest-state card — "zoomed
footage must never spill into the timeline panel." Reported directly that this reads as a bug, not
a feature: "in timeline details, the surface is cropped, should be like in camera details. Allowing
the image to go full screen, till behind the control panel." The panel is meant to *float over* a
full-screen picture once zoomed, the same relationship Live's controls already have to its video —
not to bound how large the picture can ever get.

Fixed by restructuring `.stacked` and `.split` (not `.rail` — see below) from a `VStack` that shares
space between the video and the panel to a `ZStack` where the panel overlays a video that's free to
grow to the full canvas: the new `growableSlot(boxSize:alignment:)` mirrors
`LiveVideoLayout.videoSurface`'s pattern exactly (`ZoomableContainer` given no explicit frame of its
own, so it expands to whatever canvas its caller offers; `video` inside it sized to the rest-state
card; `AuroraZoomFrame` as a fixed, non-resizing overlay) but adds an `alignment` parameter to
`ZoomableContainer` (default `.center`, matching Live unchanged) so Timeline detail's top-anchored
card can sit at `.top` within a much taller canvas instead of Live's centered one — `ZStack`'s own
alignment governs where natural-sized content sits before `scaleEffect`/`.offset` are applied,
independent of the scale transform's own math, so this is a safe, additive change.

**`.rail` (landscape phone) is deliberately left unchanged.** `ZoomTransform`'s own doc comment
states its pan/zoom clamp math "assumes content fills the viewport" — already an approximation
Live's shipped design leans on (its card is only ~30% of the canvas height at rest, an accepted
gap), but tolerable there because the card and canvas share the same *horizontal* center. `.rail`'s
box sits leading-anchored, offset from the canvas's horizontal center — a materially different,
untested case for that same approximation, and gesture *feel* (as opposed to static layout) can't be
verified without a real device. Extending growth to `.rail` is a follow-up once that's checked by
hand, not bundled into this pass.

A subtle box-size bug caught by the screenshot suite before it shipped: `split`'s box width was
computed as `min(canvas.width, splitPanelMaxWidth) - 40`, but the original layout's modifier order
reserves the 20pt horizontal padding on each side *before* the `splitPanelMaxWidth` cap applies —
the correct formula is `min(canvas.width - 40, splitPanelMaxWidth)`. These differ whenever
`canvas.width - 40` already undercuts the cap, producing a narrower box than before and clipping
`RecordingHeroOverlay`'s trailing-aligned "Alert" badge off the edge — caught by the iPad `.split`
baselines failing at rest (unchanged zoom state), fixed, then confirmed against a re-recorded
baseline that the rest-state render is pixel-equivalent to before.

## The mask and the blurred backdrop both need their own rounded corners (0.6.4, same pass)

Two follow-on bugs in the sharp/blurred split above, both reported directly from a rendered
diagnostic (not a device — cheap enough to catch before it ever reached one):

1. The mask (`Rectangle()`, sized to the box) is what determines the visible corner shape at the
   box's fixed edge, independent of what the *content* underneath is clipped to — past scale 1 the
   sharp content's own rounded corners are scaled up and pushed outward by the pinch, past where
   the fixed-size mask cuts, so a *plain* rectangle mask always reads as a square corner there
   regardless of the content's own rounding. Fixed by rounding the mask itself
   (`RoundedRectangle(cornerRadius: ... * chrome.borderOpacity)`, matching the sharp layer's clip
   exactly) in both `LiveVideoLayout.videoSurface` and `RecordingDetailLayout.growableSlot`.
2. The blurred backdrop had no rounding applied to its own shape at all — a plain rectangle, then
   blurred — so its corners read as soft square corners even once the mask fix above made the sharp
   layer's corners correct, visibly mismatching the border's curvature right where the two meet.
   Fixed by giving the backdrop the *same* `clipShape(RoundedRectangle(cornerRadius: ... *
   chrome.borderOpacity))` as the sharp layer, before it's scaled and blurred.

Both were verified via a throwaway diagnostic using an exaggerated corner radius relative to a
small canvas (60pt radius on a 160pt box, rather than the real 22pt on ~300pt) specifically so the
corner region is visible without needing a precise crop — a lesson from repeatedly fighting `sips`'
`--cropOffset` semantics earlier the same session; exaggerating the geometry itself sidesteps the
tooling problem entirely.

## Timeline detail's video centers between the nav bar and the panel, not flush to the top (0.6.4)

Reported directly, after the growth-behind-the-panel work above: at rest the video should sit
*centred* in the gap between the nav bar and the panel — matching Live's own centred card — not
flush against the top with only an 8/20pt gap. The flush positioning was also the root cause of a
separately-reported blur asymmetry (the blurred backdrop had no margin to bleed into above a
top-anchored, full-width box, so the halo looked cut-off on 3 of 4 sides) — centering the box fixes
both by construction, since a centred box has margin on every side by definition.

Centering needs the panel's actual rendered height, which is content-driven and not known in
advance, while the picture's *growth* boundary when zoomed must still extend all the way to
`canvas`, past the panel — two different reference frames for the same `growableSlot` call. Three
approaches were tried, in order, each one caught by actually looking at the rendered result (not
just reasoning about the API) before landing on the last:

1. `PanelHeightPreferenceKey` + `backgroundPreferenceValue`, so the video could be built as a
   same-pass function of the measured value and placed as the panel's own `.background`. Surfaced a
   worse, unrelated bug first: with the panel as the *only* child of a bare `ZStack`, the `ZStack`
   proposes its own (canvas-sized) size to it directly, and `RecordingTimelinePanel`'s content has
   enough internal flexibility to visibly grow into that oversized proposal — the panel swallowed
   the entire canvas and the video disappeared behind it completely. The original (pre-growth)
   layout never hit this because a `VStack` measures each non-flexible child at its own intrinsic
   size first, handing only the *leftover* space to a `Spacer` — so avoiding it needs the panel back
   in a `VStack` + leading `Spacer`, which doesn't compose with `backgroundPreferenceValue`'s
   same-pass structure.
2. Reverted to a `VStack` + `Spacer` for the panel (fixing the above), keeping
   `PanelHeightPreferenceKey` but reading it via `@State` + `.onPreferenceChange` instead. This
   *looked* plausible (video visible again, positioned lower than flush-top) and was nearly shipped
   — until a debug label rendering the live `panelHeight`/`topInset` values directly in the
   screenshot showed `panelHeight` permanently stuck at its `0` default. `.onPreferenceChange` never
   fired in this view tree at all — not "a frame late" as assumed, genuinely never — so the video was
   silently centering against the *full* canvas as if the panel didn't exist, which happened to
   still produce a small, plausible-looking (but wrong, and asymmetric) gap above the panel rather
   than an obviously broken result. Reported directly: "the video is drawn behind the timeline, which
   is ok only when we zoom, but the initial box should be above."
3. Landed on `.onGeometryChange(for:of:action:)` — the same pattern `CameraGridView` already uses
   for its own `headerHeight`, attached directly to the panel rather than routed through a
   `GeometryReader`-in-`.background` + `PreferenceKey` several containers deep. Confirmed correct via
   the same debug-label technique before removing it. This still settles a render after the panel
   first appears (the same "settles a pass later" tradeoff `body`'s own doc comment flags for
   safe-area insets) — accepted here because it's a purely cosmetic rest position, not something the
   user watches move, and the screen is already mid-push-transition when it first appears, which
   masks it.

The general lesson, again: a value that's supposed to update reactively needs to be *verified*
updating — via a debug label, a print, or some other direct evidence — not inferred from the code
compiling and the result looking plausible. A stuck-at-default value can still produce output that
looks like a real (if imperfect) fix.

## `.rail`'s blurred backdrop also needed its own rounding — the "always covered" claim was wrong

Reported directly from a rendered screen, right after the centering fix above: on the landscape-phone
`.rail` arrangement, the video's corners were square — a black rectangle visibly overflowing the
rounded border. `slot()`'s own doc comment claimed this couldn't happen ("since both are exactly the
same size here... the opaque sharp layer always fully covers the backdrop"), reasoning only about
*size*, not *shape*: the sharp layer is clipped to a *rounded* rect, so at the 4 corners specifically
it does **not** cover the full square bounds — those corner regions are exactly where an unrounded
backdrop shows through. Same class of bug as the two `growableSlot` corner fixes above, just missed
there because `slot()` was believed unaffected by the "mask/backdrop need their own rounding" fix
(true for the mask, which doesn't apply here since there's no separate growth canvas to mask against
— but false for the backdrop's own shape, which still matters even when it's meant to be fully
hidden). Fixed the same way: `.clipShape(RoundedRectangle(cornerRadius: ... * chrome.borderOpacity))`
on the backdrop, matching the sharp layer.

## `.stacked`/`.split`'s box size must be capped by *height* too, not just width

Reported directly, from an iPad-landscape screenshot: the video's bottom portion was hidden behind
the panel, "the user will never be able to see the bottom part of the stream" — a real, structural
overlap, not the earlier (now-fixed) centering bug. Root cause: `boxSize` was capped only by width
(`min(canvas.width - 40, splitPanelMaxWidth)` for `.split`, plain `canvas.width` for `.stacked`) —
on a wide-but-short canvas (exactly what iPad landscape is, and what any canvas becomes once a tall
panel eats into `availableHeight`), a 16:9 box sized purely from an uncapped width can be
*intrinsically* taller than the space actually free above the panel. No centering formula fixes
that: if `boxSize.height > availableHeight`, the box overlaps the panel even at `topInset` clamped
to 0 — there is nowhere non-overlapping left to put it.

Fixed by capping the width by `availableHeight * 16 / 9` too, alongside the existing caps — the same
technique `LiveVideoArrangement.metrics(canvas:)` already uses (`min(canvas.width - 32, canvas.height
* 16 / 9)`), just not one this file had carried over when `growingAboveThePanel` introduced a panel
that can consume a variable, content-driven amount of height. This guarantees `boxSize.height ≤
availableHeight` by construction, so the box can never overlap the panel at rest regardless of canvas
proportions — the box shrinks instead, which is the right trade-off (a smaller resting card, not a
resting card that hides part of itself).

## Padding `growableSlot`'s own output silently shrank the growth canvas — use `restOffset` instead

Reported directly, describing two distinct-sounding symptoms that turned out to share one cause:
"the top video has a horizontal bar with another part of the video" and "the initial zoom seems
unnatural, like the image is bounded to do not exceed the top bound." The second description named
the actual bug precisely: `growingAboveThePanel` centered the rest-state card above the panel by
calling `growableSlot(boxSize:alignment: .top).padding(.top, topInset)` — padding the *whole
function's return value*. Padding a view reports a *smaller* size to that view's own parent (the
padding amount is subtracted), and that reported size is exactly what `ZoomableContainer`'s internal
`GeometryReader` reads as `proxy.size` — the canvas both the gesture math and the growth clip measure
against. So the growable canvas was silently `topInset` points shorter than the true canvas the whole
time: zooming could never actually reach the true top edge, no matter the scale, because the
container's own idea of "the top edge" was `topInset` points too low.

Fixed by giving `ZoomableContainer` a new `restOffset: CGSize` parameter — a fixed, gesture-independent
visual shift applied via `.offset()` to the *content*, not via padding to the *container*. `.offset()`
never changes a view's own reported size, so `proxy.size` — and everything measured from it, growth
boundary included — stays the true, full canvas throughout. `growableSlot` grew a matching `topInset`
parameter, applied identically (`.offset(y: topInset)`) to every rest-state-positioned piece it draws
by hand outside `ZoomableContainer` itself: the blurred backdrop, the mask, the border rim, the hero
overlay, the diagnostic highlight — all of them need the same shift for the same reason a wrapping
`.padding()` doesn't work for any of them either.

## `ZoomableContainer`'s gesture math measured against the container, not the (smaller) content (0.6.6)

Reported directly, after 0.6.5 (the `topInset`/`restOffset` fix above) had merged and shipped:
"none of the two issues is fixed." Timeline detail's zoom still showed the exact same symptoms —
including a new detail that named the actual mechanism: "the image only zooming downward." In the
same report, a second, previously unnoticed bug on a different screen: Live's card "zooms from
center only, and then need to pan. The pinch to zoom should zoom exactly where you are pinching."

Both trace to one root cause. `ZoomTransform`'s own doc comment is explicit about its contract:
"Digital zoom + pan for **viewport-filling content**" — every anchor, pan, and clamp calculation
assumes the content passed to `.magnified(anchor:viewport:)`/`.panned(viewport:)` fills `viewport`
exactly at scale 1. `ZoomableContainer` always passed its own `GeometryReader`'s `proxy.size` as that
`viewport` — correct for `.rail`'s `slot()` and Live's `.fill` (content genuinely does fill the
container there), but wrong for every "grow past a smaller rest-state box" screen: `growableSlot`'s
content is `boxSize`, positioned via `alignment`/`restOffset` inside a `proxy.size` that's
deliberately *bigger* (that's the whole point of "grow past the box"), and Live's `.card` has the
same shape even without any growth involved — `metrics.videoSize` has always been smaller than the
safe-area canvas `ZoomableContainer` measures, centred within it since 0.6.0.

Two distinct-looking symptoms, one shared cause, differing only by `alignment`:
- `growableSlot` (`alignment: .top`): a pinch anywhere on the small, top-positioned box computes a
  `UnitPoint` far above 0.5 (the box sits near the top of a much taller canvas) — the anchor math
  reads that as "pinching near the very top," so scaling visibly drags the picture down and away
  from the anchor, regardless of where within the box you actually touched. Reads as "only zooms
  downward."
- Live's `.card` (`alignment: .center`): the box is centred, so any pinch within it computes a
  `UnitPoint` close to 0.5 no matter where in the box you touch (the box occupies only a small
  central sliver of the much taller canvas) — the anchor collapses toward centre regardless of pinch
  location. Reads as "zooms from center only, need to pan afterward."

Fixed by giving `ZoomableContainer` a `contentSize: CGSize?` parameter (`nil` — the default — preserves
today's exact behaviour for `.rail`/`.fill`, where content genuinely fills the container). When
provided, a new `contentRect(in:)` computes where content actually sits within the measured canvas
(from `contentSize`, `alignment`, and `restOffset` — the same three inputs that already position it
for rendering), and every gesture location is mapped into a `UnitPoint` relative to *that* rect before
being handed to `ZoomTransform`, whose own `viewport:` parameter also switches from `proxy.size` to
`contentSize`. `ZoomTransform` itself needed no change — its "viewport-filling content" contract was
correct all along; only what `ZoomableContainer` was passing as `viewport` was wrong. `growableSlot`
now passes `contentSize: boxSize`; Live's `.card` now passes `contentSize: metrics.videoSize` (already
optional, so no unwrapping needed — `.fill`'s `nil` metrics case never reaches this code path).

`contentRect(in:)` is the one piece of this fix that's a pure function of its inputs — kept internal
(not `private`) specifically so `ZoomableContainerGeometryTests` can drive it directly, the same way
`ZoomTransformTests` drives `ZoomTransform`'s own pure math; the surrounding gesture closures
(`MagnifyGesture`/`DragGesture`/`SpatialTapGesture` handlers) aren't unit-testable in this project
either before or after this change — `Gesture.Value` types can't be constructed outside a live gesture
recognizer, and none of `magnify`/`pan`/`taps` had direct test coverage previously. Verified instead by
confirming the fix is *rendering-inert*: `contentRect`/`contentSize` only feed the gesture-math
functions, never the view's actual `.scaleEffect`/`.offset` chain, so every existing screenshot
baseline (rest state, scale 1, no gesture in flight) stayed byte-identical — a real, independent check
that this change couldn't have silently altered layout while fixing gestures.

## Live's zoomed picture grows to the true screen edges, behind both bars (0.6.6)

Reported directly: "Camera looks amazing! But why the bounds are below top bar and above bottom bar?
It should extends edge to edge and go below top bar and bottom bar." Unlike Timeline detail (whose
`growingAboveThePanel` already grows past its panel to fill the whole screen), Live's `.card` had
never been given a bigger canvas to grow into — `videoSurface` offered `ZoomableContainer` only the
safe-area-respecting rest canvas, the same one `metrics` sizes the resting card against, so the
picture could scale but never actually reach past the nav bar or the floating controls.

Fixed with the same `restCanvas`/growth-canvas split `growingAboveThePanel` already established,
adapted for a canvas whose top exclusion (the nav bar) isn't a view `LiveVideoLayout` owns and can
measure directly — only a safe-area inset. `LiveVideoLayout.body` now measures `controlsHeight` via
`.onGeometryChange` (`controls` switched from `.safeAreaInset(edge: .bottom)`, which reserved layout
space, to `.overlay(alignment: .bottom)`, which doesn't) and computes `restCanvas = geo.size` minus
that height — the same canvas `.card`'s resting card has always been sized and centred against, now
computed explicitly since controls no longer reserve it automatically. `cardVideoSurface` (split out
from the old, single `videoSurface` — `.fill` keeps its own unchanged path in `fillVideoSurface`,
since it was already unconditionally full-bleed and had nothing to fix) gives `ZoomableContainer` an
*explicit* `growthCanvas`-sized frame plus `.ignoresSafeArea()` — `geo.size` plus every
`safeAreaInsets` edge added back — so it measures and clips against the true full screen. A
`restOffset` of `(geo.safeAreaInsets.top - controlsHeight) / 2` keeps the resting card exactly where
`metrics` (sized against the smaller `restCanvas`) already puts it, applied the same way
`growableSlot`'s `topInset` is: `.offset()` on the blurred backdrop, mask, and border rim, and through
`ZoomableContainer`'s own `restOffset` parameter for the interactive layer — never `.padding()`, for
the same reason documented above.

Verified with a throwaway diagnostic (deleted before commit, per this project's usual
diagnostic-before-implement pattern for geometry that's hard to reason about statically) wrapping a
test screen in a real `NavigationStack` with a `.navigationTitle`, so `safeAreaInsets.top` reflected
an actual nav bar height rather than a guess — confirmed the resting card centred correctly between
the title and a simulated controls bar, and the growth boundary reaching the true physical screen
edges behind both. `CameraDetailSnapshotTests`' `.card` baselines needed re-recording (the rest-state
render now happens inside an explicit `growthCanvas`-sized frame instead of the old ambient one) —
`.fill`'s baseline stayed byte-identical, confirming that arrangement's own code path was untouched.
The test helper that builds these screenshots also needed a real `NavigationStack` wrapper for the
same reason the diagnostic did: without one, `safeAreaInsets.top` in the test wouldn't match what a
`CameraDetailView` pushed onto a real navigation stack actually sees.

## `ZoomableContainer`'s outer `.frame` silently overrode a non-center alignment (0.6.7)

Reported directly, after 0.6.6 (the `contentSize`/anchor fix above) had merged: "Timeline has same
problems: doesn't draw behind the top bar; it has an overlapping image (stream) popping from the
bottom... the blurred one is very well aligned with pinch anchor though." The second half named the
actual bug precisely: the blurred backdrop (positioned by hand in `growableSlot`, correctly threading
`alignment` through its own `.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: alignment)`)
was right; the interactive `ZoomableContainer` layer, sitting right on top of it, was not.

Root cause, inside `ZoomableContainer.zoomArea`: `ZStack(alignment: alignment) { content... }
.offset(restOffset).frame(width: proxy.size.width, height: proxy.size.height)` — that trailing
`.frame` had no `alignment:` argument of its own, so it defaulted to `.center`. This matters because
`.offset()` never changes a view's *reported* layout size (documented elsewhere in this file for
exactly this reason), so the inner `ZStack`'s own natural size collapses to `content`'s size —
`boxSize`, not `proxy.size` — whenever content is smaller than the container. With nothing left
inside the ZStack bigger than `boxSize` for `alignment: .top` to position *against*, the outer
`.frame`'s own (default, `.center`) alignment is what actually places content within the bigger
canvas — silently overriding the `.top` the caller asked for. For Live (`alignment: .center`,
unchanged since 0.6.0) the default happened to already match the intent, so the bug was invisible
there; Timeline detail's `.top`-aligned `growableSlot` was the first caller where it didn't.

Fixed with one added argument: `.frame(width: proxy.size.width, height: proxy.size.height,
alignment: alignment)`. Verified by re-recording `RecordingPlayerSnapshotTests`' rest-state
baselines and actually looking at them this time (the prior 0.6.6 round trusted the math and a
byte-identical-elsewhere diff instead) — the video card now sits correctly positioned in the gap
above the panel rather than centred deep in the growth canvas.

## Timeline detail's growth never reached behind the nav bar, unlike Live (0.6.7)

The other half of the same report: "doesn't draw behind the top bar." Unlike Live's `.card` (fixed
in 0.6.6 with an explicit `growthCanvas` = `restCanvas` plus `safeAreaInsets.top`, wrapped in
`.ignoresSafeArea()`), Timeline detail's `growingAboveThePanel` had only ever grown to fill `canvas`
itself — the *already safe-area-excluding* size `body`'s top-level `GeometryReader` reports — so the
picture could scale but never actually paint behind the nav bar, no matter how far zoomed.

Fixed the same way: `growableSlot` inside `growingAboveThePanel` now gets an explicit
`growthCanvas = CGSize(width: canvas.width, height: canvas.height + insetTop)` frame plus
`.ignoresSafeArea(edges: .top)`, and `topInset` (the rest-state card's downward shift, previously
measured from `canvas`'s own top) gains `insetTop` on top of it — the card now renders flush to
`growthCanvas`'s own (higher) top, so without that addition it would sit `insetTop` points too high,
poking out from behind the nav bar even at rest. `stacked`/`split` also widened their outer
`.ignoresSafeArea(.container, edges:)` from `.bottom` alone to `[.top, .bottom]` — otherwise the
`surfaceHighlight` diagnostic overlay and the aurora background (both applied outside
`growingAboveThePanel`, only around it) would stop at the old boundary, understating the picture's
now-true growth extent even though the picture itself was already painting past it.

The `RecordingPlayerSnapshotTests` view builder needed the same `NavigationStack` + `.navigationTitle`
wrapper `CameraDetailSnapshotTests` got in 0.6.6, for the identical reason (a bare `RecordingDetailLayout`
never sees a real nav bar's `safeAreaInsets.top`) — plus replicating `RecordingPlayerView`'s own
`.toolbar(verticalSizeClass == .compact ? .hidden : .visible, for: .navigationBar)`, since `.rail`
doesn't read `insetTop` but its canvas still shrinks if a nav bar is visibly reserving space above it
that production hides in that arrangement. Re-recording surfaced the fix directly: the `SURFACE`
diagnostic outline (previously stopping short below the nav title) now runs behind it, visually
matching Live's own already-fixed behaviour.

## Alert-led ordering becomes a preference, and both grids animate the swap (0.6.8)

The alert-led hero (0.6.0, on the Cameras wall and the Timeline tab's compact grid alike) moves a
camera out from under the user's thumb. It is now governed by one observed boolean preference —
"Follow Activity", in Settings → Cameras — rather than being unconditional.

Four decisions worth keeping:

- **One preference, both grids.** The Cameras wall and the Timeline grid do the same thing for the
  same reason, so a switch that governed only one would leave the other reshuffling and read as a
  bug. It lives on the single `SettingsRepository` beside the camera order, not on a new
  micro-repository — a new field is not a new entity.
- **Off means the hero slot holds the first camera, not that the hero disappears.** The layouts are
  unchanged; only the promotion stops. Flattening the wall to a uniform grid would have been a much
  bigger visual change than the complaint warranted, and would have thrown away the design's focal
  point to fix an ordering problem.
- **The preference governs position, never reporting.** Alert badges, the activity chip and
  `rightNow` are all untouched by it. Suppressing what the screen *says* because the user asked for a
  stable *layout* would answer a question they didn't ask, and would hide real events.
- **Default on.** It is the shipped behaviour, so an install that never opens Settings sees no
  change; `loadDynamicCameraOrder` treats an absent key as `true` rather than letting
  `UserDefaults.bool(forKey:)` read a missing value as "turned off".

Both view models observe the preference (per the "preferences are observed, not polled" rule) and
re-pick the hero on every emission, so a wall already on screen re-settles the moment the toggle
flips rather than waiting for the sheet to be dismissed.

Separately: **the Timeline grid's hero flip had no animation at all** and snapped to the new
arrangement — the Cameras wall had had `.smooth(duration: 0.35)` since 0.6.0. That curve is now a
single `Animation.auroraHeroSwap` token in `CommonDesign`, used by both grids, applied to the
`Layout` container (not the tile) so the tiles *below* the hero travel too instead of being
repositioned outside the animated scope. The Settings toggle is `.tint(.accentColor)`: the stock
green reads as a foreign control against the aurora palette, and unlike a segmented `Picker`'s
selection indicator, a `Toggle`'s tint genuinely takes.

## Events paging: a cursor on the oldest event, nudged, deduplicated (0.6.9)
Frigate has no page/offset parameter — `/api/events` orders `start_time desc` and bounds the window
with `start_time < before`. So the cursor is the oldest event already held, and paging walks the
window backwards. Four things this settled:

- **The cursor is nudged a millisecond past the oldest event, not set to it.** The server's clause
  is strictly-less-than, so cursoring on the exact start time silently drops anything sharing that
  instant. Nudging re-serves the boundary event instead, and the page is deduplicated by id, so the
  overlap costs nothing.
- **`before` goes on the wire unrounded**, unlike the `after` the Cameras summary sends: the cursor
  is an event's exact start time, and rounding it to a whole second would skip (or re-serve) a busy
  second's worth of events.
- **A page that adds nothing means the end of the list**, alongside the obvious short-page test.
  Without it, a window where every event shares the cursor's instant would be re-requested forever.
- **Paging state is orthogonal to the screen's state.** Loaded events are never blanked or replaced
  to fetch older ones; a failed page parks a `paging` value on `.failed` and the footer offers a
  retry, exactly as the "refresh in place, never re-blank" rule already demands of `load()`.

The footer that drives it is a **direct child of the `LazyVStack`**, deliberately not part of the
`content` view. A `LazyVStack` only defers its own children: nested inside the content `VStack` the
footer would be built eagerly with the rest of the list, and its `.task` would fetch all of history
on first paint instead of on scroll. It is keyed `.task(id: loadedCount)` so a page that lands
re-arms the trigger while the footer is still on screen, and paging stops when it scrolls away.
Nothing is drawn once the server has no older events — the list simply ends.

## Detection feedback is a yes/no — the API carries nothing else (0.6.10)
The ask was "tell it the cat isn't a dog". **Frigate cannot take that.** Verified against v0.17.2:
`POST /api/events/{id}/plus` and `PUT /api/events/{id}/false_positive` both annotate using the
event's **own** label (`plus_api.add_annotation(plus_id, box, event.label)`), and there is no
parameter for a corrected one. Frigate's own web dialog is binary for exactly this reason — the
relabelling happens on plus.frigate.video once the image is in the dataset. So the panel ships the
same two verdicts the web UI has, and says where the correction is actually made. Rejected
alternatives: writing the right label to `POST /events/{id}/sub_label` (local Frigate metadata that
never reaches training — it would look like teaching the model while doing nothing), and shipping
nothing.

- **The panel is invisible until the server confirms it.** `/api/config` carries a top-level
  `plus.enabled`, and a submission additionally needs a finished event, a snapshot, and a tracked
  object (`data.type == "object"`) — the same gate Frigate's own UI uses. A control that reports
  nothing is worse than no control, so the view model starts at `.unavailable` and only leaves it
  once every condition holds; a *failed* capability read leaves it hidden too.
- **`plus_id` on the event means "already in the dataset".** Frigate refuses a second submission
  with a 400, so an event that carries one reports its state instead of asking again. It also
  covers the false-positive path, which sets `plus_id` on the way through.
- **400 got its own transport error.** `FrigateApiError.rejected` → `EventsError.notAccepted`, and
  the panel offers **no retry** for it: the server understood and refused, so a repeat fails
  identically. Cameras and the Timeline fold it into `.unknown` — they only read.
- **The verdict rides in the failure state** (`.failed(DetectionVerdict, EventsError)`) so a retry
  re-sends the user's own answer rather than silently substituting one.

`FrigateApiClient` gained `post`/`put` for this — the first writes the app makes. `GET` now routes
through the same private `send`, so auth, the 15s timeout and status mapping stay in one place.

## The verdict on record is the server's memory, not ours (0.6.11)
0.6.10 shipped with a real bug: the detail screen judged "already reported" from the `Event` the
**list** handed it, which was fetched before the report. Leave the screen, come back, and it offered
to report again — and that second attempt failed, because Frigate had taken the first.

**No local store was added.** Frigate already remembers, on the event row: `plus_id` (in the
dataset) and `false_positive` (the label was reported wrong). `GET /api/events/{id}` returns the
whole row, so the detail screen re-reads it on open. That is authoritative, survives reinstalls,
and picks up verdicts given in Frigate's web UI or on another device — none of which a cache would.
The list gets both columns in the response it already makes, so marking rows cost no extra request.

- **One optional type, not two booleans.** `Event.verdict: DetectionVerdict?` — `nil` means nothing
  is on record, which is the only state in which one can still be sent. `false_positive` wins when
  both are set: the false-positive endpoint fills `plus_id` on its way through, so the pair is true
  together and only the former says which verdict it was.
- **`verdict` is separate from the panel's `feedback` phase** on the view model. The struck-through
  label has to stand even when the panel is hidden — Frigate+ turned off since, or the capability
  read failed — or the detail screen would contradict the row it was opened from.
- **The re-read is best effort and takes the verdict only**, never the whole event: the single-event
  endpoint carries no review join, so adopting its copy wholesale would drop the event's alert
  severity from the header.
- **A verdict given here is written back into the loaded list** (`record(_:for:)`), rather than
  re-fetching it — a refresh would discard every older page the user had scrolled to.

The reporting panel also moved to the bottom edge, with the clip centred in the space above it: the
`VStack` packed them together mid-screen, so the panel read as part of the video rather than as the
screen's own footer.

## The "NOT A …" badge is out; the strikethrough carries it alone (0.6.12)
0.6.11's marker was a struck-through label **plus** a `Not a <label>` badge, on the argument that a
strikethrough alone could read as "deleted". On a real deployment it shipped a mangled row: the badge
text scales with the label, so `motorcycle` left the row no width and the label, the severity tag
**and** the badge each wrapped mid-word — `Motorc / ycle`, `ALE / RT`, `NOT A MOT / ORCY / CLE`.

- **One signal, not two.** The badge restated in the narrowest place what the event screen's panel
  already says in a full sentence with room to say it ("Reported as not a motorcycle."). The
  strikethrough plus muted ink is the glance-level cue; the sentence is the explanation.
- **The label yields by shrinking, not by truncating or wrapping.** `.lineLimit(1)` +
  `.minimumScaleFactor(0.8)`; truncating to `Motorcyc…` hides *which* object it was, which is the
  only thing the row exists to say. The severity tag takes `.fixedSize()` so it keeps its shape.
- **The fixture was the real defect.** Eight green baselines per state proved nothing because every
  fixture label was `person`, `dog` or `car`. The snapshot fixtures now carry `motorcycle`, so the
  overflow lands in a committed PNG rather than in a user's screenshot. Rule recorded in
  `swift-testing`; the width-planning rule in `swift-style`.
- **The ink is `TextMuted`, not `TextTertiary` (0.6.13).** Tertiary shipped first and read as barely
  dimmed — `#5F5A7C` against a `#1A1630` primary is a shade, not a step, so the strikethrough was
  carrying the whole signal alone. `TextMuted` is the one token that sits furthest back in **both**
  schemes (`#8C87A8` light, `#7C7896` dark); the ramp is otherwise monotonic per scheme, so
  Quaternary/Muted invert between them and only Muted recedes either way. At 17pt bold the label is
  "large text" for contrast purposes, so the dimmer ink still clears the 3:1 threshold.

## A fixed-width icon, chosen by rendering four candidates side by side (0.6.14)
Muted ink still didn't read as "wrong" at a glance — fair: colour alone is a weak signal when
scanning a list, strikethrough or not. Rather than guess again, four treatments were rendered
side by side (muted+strikethrough / icon+muted+strikethrough / row tint / opacity-only fade) as a
throwaway comparison image and shown to the user before touching production code.

- **A fixed-width icon in front of the label won.** `ReportedWrongIcon` — a small `xmark.circle.fill`
  — is sized independent of the label's font, unlike the "NOT A …" text badge 0.6.12 removed: that
  one scaled with the label and wrapped. The icon can't, by construction.
- **Row tint was the runner-up but risked disappearing into production chrome.** The comparison used
  a flat white/black background; the real row sits on a translucent glass card, which likely
  swallows a faint wash even further. Untested — not worth the risk when the icon already worked.
- **The icon ate into the row's width budget.** Adding it dropped `.minimumScaleFactor(0.8)`
  (0.6.12) below what "Motorcycle" needs to stay on one line — `0.6` was needed to clear the icon +
  label + severity tag together. The detail screen has no such pressure (full-width header, no
  minimumScaleFactor) and didn't need a change.
- **Comparison images were never committed.** A scratch `AuraTests` snapshot test rendered the four
  candidates to `__Snapshots__/`, was shown to the user for the decision, then deleted along with
  its output before implementing the winner — a one-off visual aid, not a regression guard.

## Timeline detail: live HLS at the edge, preview media while scrubbing (0.6.15)

The detail player's live edge is a distinct media mode, not the final instant of a recording VOD.
When a camera has a `CameraStreamSource`, opening or seeking to the live edge immediately builds the
authenticated go2rtc HLS player and reports footage as available. Recording metadata still loads in
the background so seeking or skipping back into history can replace the live player with the
appropriate VOD, even when the target remains inside the same hour window. A live refresh advances
the playhead to the new present instead of leaving the clock behind the stream.

Dragging the detail timeline no longer seeks the full-resolution VOD for every gesture update. It
uses the same `PreviewTileViewModel` material as the main Timeline tab: low-resolution
`preview.mp4` clips for recorded hours and the live-hour WebP near the edge. The full-resolution VOD
is sought exactly once when the gesture settles, preserving the precise final playhead while making
the drag responsive. If preview material is still loading or unavailable, the current video remains
visible rather than replacing an operable scrubber with a blank surface.

## A confirmed detection gets the same fixed-width treatment (0.6.16)

Correct and incorrect reports are now both visible at a glance. A correct verdict renders a small
blue `checkmark.circle.fill` before the label; an incorrect verdict keeps the muted
`xmark.circle.fill`, muted label and strikethrough established in 0.6.14. The label itself remains
untouched for a correct verdict — the check communicates confirmation without restating it in text.

- **One verdict icon owns both cases.** `DetectionVerdictIcon` switches exhaustively over the
  domain verdict and is used by the list row, hero card and detail header, so the three surfaces
  cannot choose different symbols.
- **Verdict appearance animates with the layout.** Each label row uses the framework-default
  transition when its verdict changes, preventing the fixed-width icon from snapping the label
  sideways after a report succeeds.
- **Small chrome has an explicit snapshot state.** A dedicated verified-event list fixture covers
  the hero and row across phone/tablet, portrait/landscape and light/dark; the existing submitted
  detail references also carry the check. A whole-screen percentage threshold alone can miss a
  symbol this small, so the icon-to-symbol mapping has a focused unit test as well.

## Exports: browse, play and copy the server's clips (0.7.0)

A fourth `Exports` tab over an `Exports` feature vertical, built to the approved design. The library
is the server's; Aura browses it and hands a copy to the platform, and keeps nothing of its own.

- **The export record has no duration, so no duration is shown.** `/api/exports` carries exactly
  `id`, `camera`, `name`, `date`, `video_path`, `thumb_path`, `in_progress` — verified against the
  v0.17.2 model — and the timestamp-derived name encodes only a start. The design's card overlay is
  therefore omitted rather than inferred from the file name's `start-end` pair, which describes the
  *requested* range and is wrong across a recording gap. The player, which has the file, can show a
  real length. Davide's call, 2026-09-20.
- **Media paths are untrusted input, validated in Data.** Frigate reports server filesystem paths
  under `/media/frigate/`; the media itself is served from the **root** with that prefix stripped
  (`<base>/exports/…`), no `api/` — verified against the v0.17.2 web UI. `FrigateExportMediaUrl`
  refuses anything outside the root or carrying `.`/`..`/empty segments, and a row whose video path
  is refused is **dropped from the list** rather than rendered with inert controls: "the server
  described a file we will not fetch" has no honest on-screen state, and an inert card is the dead
  control the app does not ship.
- **Progress lives in an app-scoped `DownloadCenter`, not on the card.** The card and the player
  are two views onto the same transfer, so scrolling away, leaving the tab or opening the player
  cannot interrupt or lose it. **Not** a background `URLSession`: the transfer is a delegate-driven
  download task on an ordinary session, so it survives navigation but **not app suspension** — true
  out-of-process continuation needs `.background(withIdentifier:)` plus app-delegate completion
  plumbing and is a follow-up.
- **Server progress and transfer progress are deliberately unalike.** The server reports only a
  boolean, so processing is an indeterminate 3pt sweep on the card's top edge with a reason printed
  beside the disabled controls; a download knows its bytes, so it gets a determinate bar in the
  card body. Both can be true at once on different cards.
- **The screen can never return to `.loading` once rows exist.** `ExportsListState` has no
  refreshing or stale case: a refresh is a separate flag and a failed refresh a separate error, so
  blanking loaded content is unrepresentable rather than merely avoided. The Updating pill also
  waits 400ms before appearing — the tab's own re-entry refresh usually finishes sooner, and a pill
  that flashes on every visit teaches the user to ignore it.
- **Wider than it is tall means the clip sits beside the library.** One geometry comparison drives
  it, so iPhone landscape, iPad landscape and the Mac window all split while both upright
  arrangements push. The narrow split column uses a 72×41 frame instead of 104×59 — at 352pt the
  full-size frame squeezes the meta line until it truncates away the time, which is the part that
  tells two clips from the same camera apart.
- **No filter row ships.** Day grouping answers "when" and the camera is on every card; a row of
  chips would cost 44pt off a 852pt screen — one whole card — to filter a list most people see in
  one flick. The header subtitle ("14 clips · 4 cameras") answers the same question for 17pt and
  cannot be tapped and disappoint anyone. It is suppressed entirely on an empty library, where
  "0 clips · 0 cameras" above "No exports yet" reads as a broken count.
- **The empty state's copy is not the design's.** The approved text told the user to cut clips with
  a `Clip…` control on the Timeline tab, which ships with the range-selector release. Until it
  does, the copy says clips are cut on the server and that cutting them in Aura arrives later —
  naming a control that is not there would send the user hunting. Davide's call, 2026-09-20.
- **The platform destination UI is a `CommonFiles` wrapper.** `UIActivityViewController` on iOS and
  `NSSavePanel` on macOS, behind one view modifier, so the `#if os` split stays out of feature code
  exactly as `CommonPlayer` holds the video one. `.fileExporter` was rejected: it gives the iOS
  document picker, losing the AirDrop/Messages/Save Video options the design draws, and `ShareLink`
  needs its item when the view is built while this file only exists once the transfer lands.

**Not built yet, deliberately:** the macOS sidebar (`.tabViewStyle(.sidebarAdaptable)`) and the
separate player window (`openWindow(value:)`) the design specifies for the Mac, the `⌘R`/`⌘S`/`⌘.`
key equivalents, and the right-click "Show in Timeline" action. All four are app-scene or
whole-app-shell changes rather than Exports-local ones.

## Cutting a clip on the timeline: the export range selector (0.7.1)

The editor from issue #57, built to the Claude Design return for issue #60. Export mode transforms
the scrub track already on screen — one timeline, not two — seeded at the playhead −0:30/+1:00 and
quantised to whole seconds throughout.

- **The zoom ladder gained a fourth rung, `Minute` at 3 600 pt/hour.** This was forced, not chosen.
  `Hour` (480 pt/hour) was the shipped floor, and there the settled 1:30 seed is **twelve points
  wide** — narrower than the 3pt handle bars either side of it. Three alternatives that leave the
  ladder alone were each worse: an export-only density makes the control read "Hour" while showing
  six minutes; a magnified inset is the second timeline the inline decision exists to prevent; and
  seeding a fixed 90pt regardless of what it means in seconds proposes an export nobody asked for.
  The rung is **permanent**, not export-only — a control whose option count changes under the
  user's finger is its own defect, and one-point-per-second is useful for ordinary fine scrubbing.
  Davide confirmed it before the UI was built. Cost paid: every `RecordingPlayerSnapshotTests`
  baseline re-recorded.
- **Whole seconds are an invariant of the value, not a step at submission.** `ExportSelection`
  floors both bounds in its initializer. Frigate 0.17.2 converts export bounds to integers
  internally, so a selection carrying fractions promises precision the server discards and leaves
  the readout disagreeing with the file that arrives.
- **Gaps are not bounds.** A clip may span or begin inside a stretch with no footage; the server
  exports what exists and the result is simply shorter. The panel states the arithmetic
  ("Includes 0:32 with no recording") rather than warning. The only invalid selection is one
  holding **zero** recorded seconds.
- **Handles are chrome you grab; the playhead is state you read.** The playhead keeps the brand
  gradient, the 12pt dot and the pink glow. The handles are flat `TextPrimary` ink — no gradient,
  no glow, no tint. That contrast is what lets both share a 72pt track. **No new colour token was
  introduced by this feature.**
- **Knobs sit flush outside the selection.** Facing inward, two knobs on a 14pt clip would overlap
  each other and eat the region's own drag area. Outside, they flank it and no rule changes as the
  clip shortens. Each bar reserves 22pt of the interior, so a drag starting near a boundary belongs
  to that handle; at the one-second minimum nothing is left and the region gesture does not exist
  at all rather than fighting the handles for the same pixels. A touch exactly between two bars
  goes to whichever handle moved last — a tie broken by view order is not a rule.
- **The dim is drawn in the Canvas, not scrimmed over it.** Content outside the clip is a layer at
  `grayscale(1)` and 0.32 opacity; review markers get their own layer at 0.55 with hue intact,
  because finding the event you want to clip is the task; the ruler is never dimmed at all, which
  is why the boundary times stay trustworthy. Deliberately below the 3:1 contrast floor — nothing
  load-bearing is carried by it, since the boundary is the handles (13:1) and the ruler (16:1). A
  scrim toward `Base` was tried first and dropped: it washes out in light mode, where the well is
  already light.
- **Below Hour the handles are absent, not inert.** A 1:30 clip is 3pt at Day. The selection
  becomes a gradient mark with brackets and the readout offers "Zoom in to adjust", which selects
  Minute. Keyboard and VoiceOver adjustment keep working throughout.
- **The day-overview bar is withdrawn on `stacked` during export mode** and the readout takes its
  row — a day-scale fling is not something to leave under a thumb doing second-scale work, and the
  swap keeps the panel the same height. `split` keeps the bar: there is room, and a pointer does
  not fling one by accident. **The day stepper goes with it**, for the same reason: stepping a
  whole day while cutting a ninety-second clip would leave the selection behind and the playhead
  somewhere else entirely. Davide's call, 2026-09-21, on seeing it in the first baselines.
- **The stepper gets a row to itself the rest of the time.** With four rungs the picker and the
  stepper no longer fit one line on a 393pt phone, and sharing truncated the day to "SUN,…" — the
  one thing that control exists to tell you. A second row costs 12pt of panel and is the only
  option that keeps both the 44pt chevron targets and the full date. The clock and the zoom picker
  share the row beneath it.
- **The rung is labelled `Min` where four words do not fit and `Minute` where they do** — phone and
  rail abbreviate, the 300pt split column spells it out. The design raised the inconsistency as its
  own open question rather than hiding it; Davide ruled to keep it as drawn, 2026-09-21. The label
  varying by available width is the same bargain the zoom control already makes by becoming a
  cycling chip on the rail.
- **Dates go through `Text(_:format:)`, never `Date.formatted(_:)`.** The first resolves against
  the **view's** locale and calendar, the second against the **process's**. Where a host overrides
  the environment — every snapshot in this suite does — the two disagree, and the export readout
  shipped its first baselines naming a different hour than the clock six points above it. This is
  general, not export-specific: any date formatted to a `String` and handed to `Text` silently
  ignores an overridden locale.
- **`Clip` lives on the panel, in the transport's chip cluster, in all three arrangements.** Not a
  nav bar: the `rail` has none, and an entry point that relocates when the phone rotates costs more
  than one extra chip. It is **absent** on a camera with nothing recorded, because a dimmed chip in
  a chip cluster reads as a fourth playback speed.
- **Retryability is a property of the error, not of the view.** `ExportsError.isRetryable` decides
  whether a `Try again` control exists at all. A server rejection is the one place in this app
  where a control is **removed** rather than disabled: pressing it could only fail the same way, so
  the caption asks for the only thing that can change the outcome, and moving any handle clears the
  failure — the range the server refused no longer exists.
- **Selection playback returns to the start once and stops.** Looping is the obvious thing to want
  while trimming, but a loop with no visible loop control is a state the user can neither see nor
  deliberately stop. Flagged as the design's open question 8.
- **No tab badge announces a finished clip.** Timeline Detail hides the tab bar, so a badge would
  post a notification to a surface that is not on screen. The lifecycle strip carries the state on
  the panel start to finish, and `View in Exports` is live from the moment the request is accepted,
  because the row genuinely exists there as `in_progress` by then.

## Two server addresses, chosen by one short probe (0.7.2)
The connection carried a single address, so a deployment reached remotely over Tailscale was reached
that way at home too — every byte round-tripping through the tunnel while the server sat on the same
LAN. `ConnectionSettings` now holds a **required `remote`** and an **optional `local`** `ServerAddress`
(one new value type; scheme + host + port), sharing one set of credentials because both reach the same
Frigate. The rest of the app is untouched by the choice: the composition root is built from a resolved
**`ActiveServer`**, so no repository, loader or view model knows a second address exists.

- **Prefer local, fall back to remote — and the fallback is never probed.** A probe of the remote
  address would add a round trip to every launch away from home and buy nothing, because a failure
  there has no second choice to offer; the screens already report an unreachable server. So there is
  exactly one probe, and only when it can pay: no local address configured → remote with no wait at
  all (which is also every install that predates this, and it never even touches the path monitor);
  no Wi-Fi or wired interface → remote with no wait, since a private address cannot work on cellular
  and asking would only burn the timeout; otherwise one probe of the local address.
- **600 ms, enforced by a race rather than by `URLRequest.timeoutInterval`.** A LAN round trip is
  tens of milliseconds, so the budget is ~20× what a server that *is* there needs — enough for a
  sleepy Wi-Fi radio, small enough that arriving at a café isn't a visible delay. It cannot be left
  to the request timeout: that is an **idle** timer, and the case this must be fast in is precisely
  the one where a foreign network drops packets for a private address in silence, so nothing ever
  arrives to time out against. `FrigateServerProbe` races the request against a `Task.sleep` and
  cancels the loser.
- **The probe requires Frigate specifically, not merely an answer.** On a café's Wi-Fi the home
  router's own IP is perfectly likely to have *a* web server on it, and switching the whole app onto
  a stranger's host is a worse failure than falling back. It reads `GET /api/version` (the cheapest
  endpoint Frigate answers — plain text, no `/api/config` payload) and requires 2xx **and** a short
  body beginning with a digit; an HTML login page or a captive portal fails that. A reverse proxy
  that rewrites `/api/version` would false-negative into remote, which is the safe direction.
- **Two interface-pinned `NWPathMonitor`s, not the default path's interface type.** A VPN is the
  normal state here rather than an exotic one — Tailscale is the whole reason a remote address
  exists — and with a tunnel up the default path runs over `utun`, so asking it "are you Wi-Fi?"
  answers no while the Wi-Fi underneath reaches the LAN perfectly well. A monitor constructed with
  `requiredInterfaceType:` answers about *that* interface, tunnel or no tunnel. The `.wifi` and
  `.wiredEthernet` monitors are collapsed into one boolean, first update always emitted (seeding the
  "emitted" value with `false` would swallow the no-Wi-Fi case and leave the app resolving forever).
- **Only *changes* are emitted.** `ObserveActiveServer` dedupes, so a flapping interface that
  resolves the same way rebuilds nothing, and the common case — arriving home, leaving home —
  rebuilds the tab tree exactly once. `RootView` keys the tree on the resolved address, which is the
  mechanism that was already there for changing servers.
- **A "Finding your server…" state, not an optimistic first paint.** Emitting remote immediately and
  correcting to local a moment later would start every launch at home with a Tailscale round trip
  and then visibly reload. The root instead shows a brief real state bounded by the probe, and
  deliberately does **not** blank the current server while re-resolving — otherwise every Settings
  dismissal would tear down the tab tree, and any playback in it, for the milliseconds a new answer
  takes.
- **`ServerConfig(ActiveServer)` moved to `SettingsData`.** The composition root used to own this
  domain→infra mapping by hand; the probe needs the same one, and two copies is one too many. This
  is the reason `SettingsData` gained `CommonFrigate` + `CommonNetwork` — choosing between two
  addresses means asking a Frigate server whether it answers, which is Data-layer work.
- **`SettingsError` cases name the route** (`invalidHost(.local)`), because two addresses are now
  editable on one screen and "invalid port" alone leaves the user hunting for the field. The Settings
  menu row shows the active route as a tag, and only when two addresses are configured — with one,
  nothing was chosen and a permanent "REMOTE" would read as a setting rather than as a fact.
- **Known cost, accepted:** a route flip mid-download abandons the transfer. `DownloadCenter` is
  keyed by the resolved address, so a flip starts a fresh one rather than reusing a downloader bound
  to an address that just became unreachable — but the in-flight transfer on the old centre becomes
  invisible instead of reporting its failure. The transfer is genuinely dead either way (the LAN
  address is gone), and flips are rare; surfacing it needs the centre to outlive the address, which
  is a larger change than this slice.
- **Also not done:** nothing re-probes *within* a route. If the local address dies while the app is
  open on Wi-Fi, every read fails until the network changes or the app is relaunched — falling back
  on a failed read means retry logic inside `FrigateApiClient`, which is a separate slice.

## A chip's border carries the shape in light mode, so it cannot also be white (0.7.3)

Reported as "the buttons in the clip editor are invisible in light mode". They were — and so was
every other chip on an elevated surface, on four screens, which is why the fix is a token rather
than a style.

- **The fill and the border were both white in light mode**, and a chip only ever had one of them
  doing any work. Over the aurora background that is fine: the white fill is the chip, and the
  border is invisible ornament nobody misses. Over an *elevated* white surface — a card, a sheet,
  the timeline panel — the fill has nothing to contrast against either, and the control collapses
  to a bare glyph with no edge. A button that looks like a decal is the dead-control failure by
  another route: it works, but nothing on screen says it is pressable.
- **So the border became ink and the fill stayed white.** One token, no call sites touched, which
  matters more than it sounds: the alternative was a third `AuroraGlassSurface` case and a manual
  decision at ~14 call sites about which surface each chip sits on. Every one of those is a chance
  to classify wrong, and a wrong one is invisible until someone opens that screen in light mode.
  A token that works on both surfaces has no such decision to get wrong.
- **The two surfaces now differ deliberately**: over the background a chip is a solid white pill,
  over a card it is an outlined one. Same control, two appearances — driven by what is behind it,
  which is the same rule `over: .video` already encodes.
- **Dark mode is untouched** (still white at 19 %), and a test pins it there: the contrast ratio of
  the composited border against the surface is asserted in *both* schemes, so a future light-mode
  adjustment cannot be paid for out of dark.
- **Caught a second instance for free**: the divider between event rows inside a card is the same
  token and had been invisible in light mode since it shipped. Nobody had reported it.
- **Why a colour test and not just the screenshots**: a 1 pt rim is far below the snapshot suite's
  area tolerance, so every light baseline would have stayed green while depicting the bug. The 284
  light references were deleted and re-recorded deliberately for that reason, not because the suite
  asked.

## The video card exists only while there is a picture in it (0.7.4)

Reported from a TestFlight screenshot: over a gap the Timeline detail's hero turned into a
full-width, square-cornered, near-black slab. Four things were wrong at once and one rule
replaces them — `Timeline Detail - Empty States.dc.html`, option **1c**, chosen by Davide.

- **Why it was a slab.** The hero overlay painted the no-footage well inside the same `ZStack`
  that forces the dark colour scheme for the chips, so the token's light value never showed and
  the dark one did in both appearances; the overlay was composed after the zoom frame and never
  clipped to its shape, so it covered the rim with square corners; the failed state was a stock
  `ContentUnavailableView` (SF Pro, system grey) with the forced-dark chip floating on a light
  surface; and the message was tile-sized type in a hero-sized slot.
- **The rule: the card goes with the picture.** The rim, the glow and the letterbox are drawn only
  while the slot holds a picture; over a gap, while loading and with the server unreachable the
  slot is transparent and a message sits in its place, on the aurora, in the app's own appearance.
  The camera chip, the LIVE pill and the marker badge go with the picture too — the nav title, the
  panel clock and the panel's Live pill already carry the camera, the instant and the live state.
  Loading is unframed as well; otherwise the frame would flash on every scrub → load → gap cycle.
  Two framed alternatives (a glass interior, a hatched well) were drawn and rejected: a framed
  message right after the picture had filled the screen reads as a rest-size card around nothing.
- **What the slot holds is a state value, not a view-model display.** `RecordingDetailState` gains
  a four-case `slot` (loading / footage / no footage / failed) replacing the `hasFootage` flag, so
  the layout stays a pure function of literal state and every empty state is snapshot-tested
  without a player. The view model derives it: while a drag owns the playhead, the low-resolution
  preview being up *is* the picture, whatever the full-resolution stream is doing underneath;
  otherwise a loaded hour with nothing under the playhead is a gap, not a picture of the next
  recorded moment.
- **Hidden, not removed.** The layout fades the picture, letterbox, rim and glow to zero rather
  than dropping them from the tree, so the zoom container keeps its transform and the picture
  comes back at the zoom it left at; hit-testing is off while it is hidden so a pinch on nothing
  cannot silently re-zoom. The message is an overlay in the rest rect, outside the zoom, so it
  never scales. The rest rect itself is unchanged and nothing else on the screen moves.
- **One crossfade, both directions.** Picture, rim, glow and chrome out, message in, on one shared
  200 ms ease-out (`auroraSlotCrossfade`), keyed on the slot value at the slot's own container so
  both halves are one gesture. Cut under Reduce Motion, matching the live pill's precedent.
- **The Timeline tiles follow.** A tile with no picture clears the well and keeps its 1 pt outline
  — the grid needs the outline to stay a grid — so the aurora shows through and the message sits
  on it; the hero tile drops its rim and glow with the picture but keeps the plain outline at the
  framed footprint, so the grid does not shift when the picture arrives. The letterbox black is
  drawn only behind a picture. Type is unchanged.
- **The failed stack is the one Live draws** for "No live stream" — 44 pt symbol, headline, body —
  hand-composed here rather than through `ContentUnavailableView`, so the colours are the design's
  (tertiary symbol and body, primary headline) and both player screens fail the same way.
- **Open questions decided with the implementation.** No hold-the-frame delay while a finger is
  down: with preview material loaded the low-resolution picture stays up through a gap during a
  drag, so the card does not pop; the gap only shows once the drag settles. No retry chip on the
  failed state: auto-refresh already runs, and the screen hides its transport on failure. The
  stacked arrangement's rest card is still canvas-wide (Live's is inset 16 pt each side); the
  design flagged aligning them as worth doing in the same change, and it is left for a decision
  rather than folded in — it re-records every phone-upright baseline on the screen.
- **Snapshots re-recorded:** the detail's *no-footage* and *failed* states (the latter now driven
  by literal state instead of a hand-built view), and every Timeline-tab state whose tiles settle
  on the placeholder. The `NoFootage` token stays — the Cameras, Events and Exports thumbnails
  still use it as a still-image well.

## Frigate 0.18 live playback shares the selected host with separate transport (2026-10-01)

Frigate 0.18.0 removed the general nginx go2rtc proxy used by Aura's historical live-HLS
URL. The running deployment returns 404 there while API previews continue to work;
direct go2rtc HLS is reachable and plays in native macOS AVPlayer. This supersedes the
earlier assumption that live can always reuse the Frigate API base URL.

- The saved connection retains its required remote and optional local **API** addresses,
  and adds an optional **live scheme and port** for each route. The existing local Frigate probe
  chooses the route; the live URL always uses the host of that selected API address. There is
  no third IP address or independently configured live host.
- Configured live transport uses direct go2rtc HLS with **empty headers**. Frigate credentials
  are never copied to it, even on the same hostname. Separate live authentication needs its
  own explicit design. Preview/event/config/recording connections keep their API address.
- Empty live ports retain the historical proxy for older servers and existing installs.
  Live transport is explicit, no cross-route live fallback occurs, and no server configuration
  is changed. Frigate's API port is never rewritten.
- Editing live transport recreates the screen's player even if the API address is unchanged;
  API-bound download identity remains unchanged. Non-secret live scheme/port settings use separate
  preference keys; the original API keys and Keychain password keep their meaning.
- Live loading and prolonged stalls are bounded; media failure becomes a visible message
  and a Retry action that replaces the stale item. Failure UI stays outside the zoom, and
  the original video host stays mounted so Retry preserves its PiP layer binding.

The native Mac probe decoded all three configured primary streams with advancing player
time. Physical iPhone/iPad playback, remote-network reachability, and PiP remain distinct
verification items; successful HTTP/FFmpeg playback alone does not establish them.

## New live settings start with the go2rtc default (2026-10-02)

New server setups prefill HTTP port 1984 for live video, including a local address added
later. Saved custom transports and existing proxy choices keep their settings; clearing
a live port still selects the older Frigate proxy. With no local host, the form discards
the unused local live fields, just as it discards the local API port.

Local and remote ports remain independently editable because a remote proxy or port
mapping can expose the same service on a different port. The user confirmed that setting
the live port to 1984 restored playback in the updated app.

## Screenshot CI retains runtime diagnostics (2026-10-01)

The screenshot job can exit unexpectedly while tests are still running and produce no
image mismatches. The HTML diff report alone then contains no evidence of the cause.
Failed runs now also retain the Xcode result bundle so crash reports, timeouts, and test
activities can be inspected. The image report remains the first artifact for visual
mismatches; screenshot cases, reference images, and comparison tolerances are unchanged.

## Concurrent thumbnail requests require a Sendable test fake (2026-10-02)

The retained screenshot crash report located a SIGSEGV in the export thumbnail fake's
array append. Export cards request thumbnails concurrently; the fake claimed unchecked
Sendable conformance while appending to an unsynchronized array. No test inspected that
tracking. The fake now holds immutable canned bytes with compiler-checked Sendable
conformance. A regression sends 10,000 concurrent requests and checks that every request
completes with the configured bytes; it reproduced signal 11 before the change.

## Recording fast-forward uses bounded original-file compositions (2026-10-11)

Native AVPlayer's Frigate VOD HLS path produced less than one decoded frame per second at
4×/8× on macOS and iOS Simulator, matching the physical iPhone report. Its ready items
reported no fast-forward capability. Removing audio or changing buffering did not fix it;
the server rejects the alternative I-frame playlist. Original recording MP4 video tracks
assembled into a native composition decoded smoothly at both speeds.

Use HLS with audio at 1×/2× and video-only compositions at 4×/8× in both recording surfaces.
Resolve the VOD JSON mapping through the existing API route, then retain each original-file
source, mapped offset and duration. Use aligned two-minute windows: resolving a full hour's
hundreds of assets took about thirteen seconds, while bounded windows started in roughly a
second. Switching media modes preserves the requested instant and play/pause intent;
switching 4×↔8× reuses the item. Gaps and empty historical windows retain transport semantics.

## Prepare the following historical recording window during playback (2026-10-13)

The physical iPhone report of a brief no-footage message every roughly fifteen seconds at 8×
matches the two-minute composition boundary. Both recording surfaces previously fetched the
following window only at that boundary. In detail, the exhausted native item's final time
also mapped to the loaded recording's exclusive end and falsely displayed a footage gap.

Prepare one following window within five seconds of the current item's end, and wait for its
native player to become ready while paused. Only prepare windows whose end is already in the
past: caching a growing window can omit footage recorded after preparation. Coalesce the
foreground handoff with preparation, retry speculative failures once through a shared
foreground request, and allow a later explicit retry after a foreground failure. Cancel
preparation when playback ends or changes media mode. Preserve the last valid detail frame
while the next item loads and reject periodic callbacks from replaced players. Genuine gaps
and selection boundaries retain their existing behavior.

Some original files carry an audio timestamp much later than their video track, inflating
the container duration. Insert only the mapped video range, never the whole container or its
audio track. Authentication remains attached to each original URL asset. API/live transport
settings and server configuration are unchanged. Physical iPhone performance and authenticated
remote media access remain TestFlight verification items.

## Timeline scrubbing brakes gently and ticks through the glide

UIKit rounds intermediate rates to its fast or normal setting. The iOS Timeline tab uses
fast native braking and lets SwiftUI extend the landing position in proportion to release
velocity. Camera detail stops immediately after a gentle release and gives a deliberate flick
a short glide. The release threshold also reduces the remaining glide speed, so releases just
above the threshold travel only a small distance and every glide eases to rest.

Both scrubbers request system selection feedback through the drag and any resulting glide.
A tick requires at least 16 points of travel since the previous tick and at least 80 ms between
ticks. The cadence carries across release, and measuring distance on the track keeps it
consistent at every zoom. Only playhead movement within the available time range counts
toward a tick. Feedback stops when the scrub settles or the histogram zoom changes.

## Camera switching in detail (0.9.0)

The camera title opens a compact strip of selectable previews in both details. In Timeline's
iPhone landscape rail, the picker sits with the clock because the title bar is hidden. Opening
the menu captures the exact playhead and the play/pause intent. All thumbnails and the selected
camera use that captured time, even if the source recording advances while the menu is open.
An exact camera switch starts in recording mode at that time, including near the live edge.
If the destination has a gap, the playhead stays there so the gap is visible.

Live uses the camera wall's recent snapshots and follows the saved camera order. Timeline uses
the recording preview path for the hour containing the playhead, with a two-second tolerance.
Choosing a camera replaces playback in place. The menu is hidden during clip editing or
processing so switching cannot discard the clip in progress.

## Camera wall preview modes

The preview menu stores Auto, Live, or a fixed still cadence per device. Auto uses the system path
estimate and Low Data Mode as an initial budget, with playback feedback deciding how far the wall
can expand. On a strong path, start with the lead camera and admit one more stream after the
current attempt plays steadily. A buffering stream reduces the wall to the lead camera while
playback recovers. The moderate budget keeps the lead live and fetches half-second stills.
The limited budget fetches two-second stills.

Explicit Live requests all visible cameras even on a constrained path. An unavailable stream falls
back individually to half-second stills with a status badge. The wall uses the same configured
live transport as camera detail, muted and without Picture-in-Picture. It releases players when
tiles scroll out of view, when opening a camera, and when the app goes to the background.
The stills and activity badges refresh on independent schedules.

## Mute in Timeline Detail

The speaker control sits on the video, outside its zoom, so it remains in the same position
in the portrait, landscape and tablet layouts. Timeline Detail applies the current mute choice
to the new player before playback starts when seeking between live video and recordings.

Camera Detail and Timeline Detail share one device preference for every camera. Aura reads it
before opening either detail screen and applies changes to active detail players, including
Picture-in-Picture. The preview wall still plays silently.
