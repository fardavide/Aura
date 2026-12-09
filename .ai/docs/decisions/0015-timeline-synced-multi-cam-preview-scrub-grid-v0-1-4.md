# Timeline: synced multi-cam preview-scrub grid (v0.1.4)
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
