# Timeline scrubbing brakes gently and ticks through the glide

UIKit rounds intermediate rates to its fast or normal setting. The iOS Timeline tab uses
fast native braking and lets SwiftUI extend the landing position in proportion to release
velocity. Camera detail stops immediately after a gentle release and gives a deliberate flick
a short glide. The release threshold also reduces the remaining glide speed, so releases just
above the threshold travel only a small distance and every glide eases to rest.

Both scrubbers request system selection feedback through the drag and any resulting glide.
A tick requires at least 16 points of travel since the previous tick and at least 80 ms between
ticks. The cadence carries across release, and measuring distance on the track keeps it
consistent at every zoom. Only playhead movement within the available time range counts
toward a tick. Feedback stops when the scrub settles or the histogram zoom changes.
