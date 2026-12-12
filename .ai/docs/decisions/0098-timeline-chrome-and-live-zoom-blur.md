# Timeline chrome and live zoom blur

At full expansion, the bottom timeline rests in the system safe area. The glass extends to the
edge of the screen and the control mask extends through that same inset, so the control glow can
continue under the bar. During a drag, controls pass behind the real tab bar or home indicator
before they fade at the bottom of the window. The height reserved for the camera area tracks
the part of the panel above that inset.

A drag can start at the handle or on the exposed sheet background. Buttons, timeline scrolling,
and the camera behind the sheet retain their own input. The trailing panel follows the same rule
along its horizontal axis.

Live camera detail uses one native video surface for playback and Picture in Picture. During
zoom, a material samples that surface over the portion of the image that extends past the
resting card. The center stays sharp, and the same zoom curve settles the blur and border as the
picture fills the view.
