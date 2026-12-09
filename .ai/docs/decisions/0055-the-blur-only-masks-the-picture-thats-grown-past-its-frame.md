# The blur only masks the picture that's grown past its frame, not the whole picture (0.6.4)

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
