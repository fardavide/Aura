# Timeline detail's growth never reached behind the nav bar, unlike Live (0.6.7)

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
