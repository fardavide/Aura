# `.stacked`/`.split`'s box size must be capped by *height* too, not just width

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
