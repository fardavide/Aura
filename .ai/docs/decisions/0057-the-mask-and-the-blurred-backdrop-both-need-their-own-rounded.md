# The mask and the blurred backdrop both need their own rounded corners (0.6.4, same pass)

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
