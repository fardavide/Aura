# Live's zoomed picture grows to the true screen edges, behind both bars (0.6.6)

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
