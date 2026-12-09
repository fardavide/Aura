# Aurora restyle: the Cameras wall gets a hero (0.6.0)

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
