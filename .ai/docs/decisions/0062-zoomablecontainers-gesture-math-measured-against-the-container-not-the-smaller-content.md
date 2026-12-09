# `ZoomableContainer`'s gesture math measured against the container, not the (smaller) content (0.6.6)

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
