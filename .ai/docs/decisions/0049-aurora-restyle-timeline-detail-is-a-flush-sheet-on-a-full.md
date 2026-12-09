# Aurora restyle: Timeline detail is a flush sheet on a full-bleed video slot (0.6.0)

The recording player overturns the 0.5.0 "floating card" for this screen: the sheet is flush to its
edge (bottom on iPhone/iPad portrait, trailing for the landscape rail) via the same `auroraSheet`
every other panel now uses, and the video slot is full-bleed with no rim — mock L107 draws none here,
unlike the Live screen's framed card, so this screen's frame stays absent rather than forcing one
recipe onto both. The landscape rail gains the Live control it previously omitted (a state the user
could not leave is a dead-control violation regardless of how rare the layout is). Four controls that
used to swallow a press — the two marker-jump buttons and the two day-step chevrons — are now visibly
disabled at the ends of their range rather than silently doing nothing. `TimelineTrackStyle` and
`TimelineHatch` (owned by the Timeline-tab slice, landed first) are consumed as-is: their paint now
delegates to `CommonDesign`'s `AuroraTrack`, so this screen's day histogram and scrub track share
motion-intensity colouring and the gradient playhead with the tab's strip for free. The zoom picker
is `AuroraSegmentedControl` with the full brand gradient (`.diagonal`) on its selected segment, not
the quieter `.badge` gradient other segmented controls use — this control is the screen's own primary
action, not a peer of the transport row.
