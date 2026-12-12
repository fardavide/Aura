# Timeline chrome and live zoom blur

At full expansion, the bottom timeline rests in the system safe area. The glass extends to the
edge of the screen and the control mask extends through that same inset, so the control glow can
continue under the bar. During a drag, controls pass behind the real tab bar or home indicator
before they fade at the bottom of the window. The mask stays at the window edge through the
last part of the drag and the remaining controls dissolve as the sheet closes. The height
reserved for the camera area tracks the part of the panel above the inset.

A drag can start at the handle or on the exposed sheet background. The hit area shares the
shape and safe-area extension of the glass. Buttons, timeline scrolling, and the camera
behind the sheet retain their own input. The trailing panel follows the same rule along its
horizontal axis.

Live camera detail uses one native video surface for playback and Picture in Picture. During
zoom, a material samples that surface over the portion of the image that extends past the
resting card. The center stays sharp, and the same zoom curve settles the blur and border as the
picture fills the view.
