# Live view: digital pinch-zoom via a gesture container over the platform players
Pinch-to-zoom + pan on the live camera detail is a SwiftUI **gesture container in `CommonPlayer`
wrapped around the untouched platform players** — not a custom `AVPlayerLayer` host (which would
forfeit `AVPlayerViewController`'s free PiP) and not per-platform recognizers. One platform-neutral
implementation covers touch pinch (iOS) and trackpad magnify (macOS). The zoom/pan geometry is a
**pure, clamped value type** — anchor-preserving magnify (1x–10x), pan bounded so the content edges
never pull inside the viewport, double-tap toggling 1x↔2x at the tap point — unit-tested in the
package (`CommonPlayerTests`, the target's first test suite); the gesture wiring stays thin and
untested. All gestures attach as `simultaneousGesture` so the player's own tap-to-toggle-controls
and PiP are never blocked, and because a pinch fires the magnify and drag gestures **together**,
both cumulative values compose against one shared gesture-start baseline (not last-writer-wins,
which jitters). Drag is inert at 1x so navigation swipe-back keeps working; a size change (rotation)
re-clamps the offset through the same math. Fallback if SwiftUI gestures ever fail to reach through
a hosted player view: recognizers in the platform wrappers' coordinators feeding the same math —
not needed so far.

On iOS one thing *did* have to be neutralized: `AVPlayerViewController` installs its **own** pinch
(video aspect fit↔fill) and double-tap zoom recognizers on private descendant views, which raced the
container's gestures — the built-in pinch gave a second, **center-anchored** zoom that desynced the
clamped pan and made the right pinch hard to land (the v0.2.3 anchor fix was downstream of, and
invisible under, this). There's no public API to disable it, so the iOS wrapper walks
`AVPlayerViewController.view`'s subtree and disables every `UIPinchGestureRecognizer` and two-tap
`UITapGestureRecognizer`, re-asserting in `updateUIViewController` since AVKit adds them lazily;
single-tap controls and the PiP button stay live. macOS's `AVPlayerView` has no such on-glass gesture,
so it's iOS-only (v0.2.4, verified on device — this hosted-recognizer conflict can't surface in the
package or snapshot tests).
