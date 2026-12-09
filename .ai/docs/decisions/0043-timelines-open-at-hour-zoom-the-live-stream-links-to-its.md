# Timelines open at Hour zoom; the live stream links to its camera's timeline (0.5.4)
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
