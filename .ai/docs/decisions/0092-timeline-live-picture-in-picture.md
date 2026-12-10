# 0092. Picture in Picture follows the live stream

Timeline Detail uses the same native live video surface and recovery behavior as Camera Detail.
Only the foreground live layer supplies video to Picture in Picture. Historical footage and scrub
previews use the timeline player.

An active or starting floating window keeps the live stream when inline playback is detached.
Returning to Live in the same detail rejoins that stream. Closing the floating window releases
playback if the inline screen still has no use for it. If the inline layer is replaced, the
floating window keeps its source while playback continues. When the user closes it from the
detail screen, AVKit returns to the new inline layer once that layer is ready to display.
