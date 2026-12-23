# Camera wall glow behind previews

The timeline panel draws a decorative glow that extends outside its own bounds. With a wide
window, the glow's circles grow with the panel width and can wash over camera tiles well above
the panel. The same effect can reach camera tiles next to the landscape rail.

The Cameras screen draws this glow as a background aligned to the timeline panel, using the
panel's visible extent. The glass, border and controls still draw above the camera wall. Camera
footage and its overlays therefore retain their colours while the ambient glow remains visible
around them.
