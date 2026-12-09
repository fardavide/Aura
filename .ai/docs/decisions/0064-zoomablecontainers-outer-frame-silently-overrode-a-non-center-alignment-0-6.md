# `ZoomableContainer`'s outer `.frame` silently overrode a non-center alignment (0.6.7)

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
