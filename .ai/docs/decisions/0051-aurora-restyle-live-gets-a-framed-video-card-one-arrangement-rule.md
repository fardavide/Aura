# Aurora restyle: Live gets a framed video card, one arrangement rule for both size classes (0.6.0)

The live stream sits in a 16:9 card with the gradient frame and a soft violet glow, the LIVE pill
moved inside the card (top-left) rather than floating above it, and the transport controls become a
floating glass pill below the card instead of an overlay on the video. `LiveVideoArrangement` (`.card`
/ `.fill`) is the one pure rule behind both regular-height (framed card, pill below) and compact-height
/ landscape (full-bleed video, controls overlay) layouts — derived once from `verticalSizeClass` and
unit-tested independently of the view, rather than two `#if` branches drifting apart inside
`LiveVideoLayout`. The bare-`AVPlayerLayer` / `ZoomableContainer` contract is unchanged: the video
stays the container's only child, the zoom transform never touches the frame or the controls.
