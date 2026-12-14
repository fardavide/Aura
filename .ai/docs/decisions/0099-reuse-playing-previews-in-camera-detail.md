# Reuse playing previews in camera detail

Opening a tile at Live transfers its current player, media item, buffer, and play intent to detail.
Only the selected camera can transfer and the detail stream must match the preview's URL and
request headers. Detail can show the stream while its recording timeline initializes. The selected
player keeps its playback state through tile teardown, and the wall releases its other previews.

On iOS the visible video layer or cached still moves in a temporary view above the navigation
contents. This view scales and moves between the tile and the resting detail video area while
SwiftUI replaces its hosts. The still belongs to the opening playback and is discarded when its
first live frame is ready. Seeking into history and returning to Live leaves that still behind.
A paused frame stays paused. On return the picture follows the system navigation
transition and rejoins detail if an interactive return is cancelled. Reduce Motion uses standard
navigation with the same picture and playback handoff.

The wall takes back the stream when the matching tile can display live video again. On a strong
connection, Auto admits an eligible returning stream immediately and restores its ready state when
the tile takes it back. If the tile cannot display live video, the wall releases the stream after
navigation. The wall owns cleanup for a borrowed stream, so a previous detail screen can be
released without interrupting playback on the tile or on a later open.
Detail uses the saved mute preference and the wall plays silently. Active Picture in Picture retains
its existing ownership. Historical opens use the recording playback path.
