# Live clocks and camera detail motion

Live readouts follow the current time while playing. Activity and available recording ranges still
refresh on their own cadence, and scrubbing or playing a recording shows the selected recording
time. A drag from a playing live wall starts recording playback when it settles in history. Clock
updates within one recording window share a request. Crossing into a different window can
supersede a pending request, and cancellation leaves the tile free to load again.

Detail holds the last video frame while checking for more footage at the end of a recording.
When playback catches up, it hands off to the configured live stream. With no live stream it
settles just inside the latest available recording in the current window. If that window is empty,
the Live view explains the missing media and the Live control can retry the recording fetch.

The bottom timeline fade shrinks with the hidden portion of the controls as the sheet approaches
full height. One continuous mask covers the expanded and retracted positions.

On the stacked and split detail layouts, live video grows on its full canvas while retaining the
single native layer used for Picture in Picture. The resting frame and controls keep their own
layout. Recordings retain the blurred extension outside the resting card, and phone landscape
continues to use the video area beside the rail as the zoom boundary.
