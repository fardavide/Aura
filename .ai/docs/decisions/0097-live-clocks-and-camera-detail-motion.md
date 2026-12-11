# Live clocks and camera detail motion

Live readouts follow the current time while playing. Activity and available recording ranges still
refresh on their own cadence, and scrubbing or playing a recording shows the selected recording
time. A drag from a playing live wall starts recording playback when it settles in history. Clock
updates within one recording window share a request. Crossing into a different window can
supersede a pending request, and cancellation leaves the tile free to load again.
An explicit play or pause in recordings carries over when the wall returns to Live.

Detail holds the last video frame while checking for more footage at the end of a recording.
When playback catches up, it hands off to the configured live stream, including when a new current
hour starts empty. Empty historical hours still show a recording gap. With no live stream, Live
settles on the latest available recording. Opening Live, tapping Live, and scrubbing to Live check
the immediately preceding hour if the current hour is empty. If media is missing or the recording
fetch fails, Live keeps a Retry button in the video area and gives the reason there.

The bottom timeline fade shrinks with the hidden portion of the controls as the sheet approaches
full height. One continuous mask covers the expanded and retracted positions.

On the stacked and split detail layouts, live video grows on its full canvas while retaining the
single native layer used for Picture in Picture. The resting frame and controls keep their own
layout. Recordings retain the blurred extension outside the resting card, and phone landscape
continues to use the video area beside the rail as the zoom boundary.
