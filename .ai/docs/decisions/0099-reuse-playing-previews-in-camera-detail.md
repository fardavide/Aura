# Reuse playing previews in camera detail

Opening a playing tile at Live transfers its current player, media item, and buffer to detail.
Only the selected camera can transfer and the detail stream must match the preview's URL and
request headers. Detail can show the stream while its recording timeline initializes. Tile
teardown leaves the selected player running, and the wall releases its other previews.

On iOS the playing video layer moves into a temporary view above the navigation contents. This
view scales and moves between the tile and the resting detail video area, keeping the layer visible
even while SwiftUI removes one host and mounts the next. On return it follows the system navigation
transition and rejoins detail if an interactive return is cancelled. Reduce Motion uses standard
navigation with the same playback handoff.

The wall takes back the stream when the matching tile can display live video again. On a strong
connection, Auto admits an eligible returning stream immediately and restores its ready state when
the tile takes it back. If the tile cannot display live video, the wall releases the stream after
navigation. The wall owns cleanup for a borrowed stream, so a
previous detail screen can be released without interrupting playback on the tile or on a later open.
Detail uses the saved mute preference and the wall plays silently. Active Picture in Picture retains
its existing ownership. Paused and still tiles and historical opens use their ordinary playback paths.
