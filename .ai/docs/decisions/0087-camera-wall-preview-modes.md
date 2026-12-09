# Camera wall preview modes

The preview menu stores Auto, Live, or a fixed still cadence per device. Auto uses the system path
estimate and Low Data Mode as an initial budget, with playback feedback deciding how far the wall
can expand. On a strong path, start with the lead camera and admit one more stream after the
current attempt plays steadily. A buffering stream reduces the wall to the lead camera while
playback recovers. The moderate budget keeps the lead live and fetches half-second stills.
The limited budget fetches two-second stills.

Explicit Live requests all visible cameras even on a constrained path. An unavailable stream falls
back individually to half-second stills with a status badge. The wall uses the same configured
live transport as camera detail, muted and without Picture-in-Picture. It releases players when
tiles scroll out of view, when opening a camera, and when the app goes to the background.
The stills and activity badges refresh on independent schedules.
