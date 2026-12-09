import Observation

import CamerasDomain
import CamerasEntities
import CommonPlayer

@Observable
@MainActor
public final class CameraDetailViewModel {
    public enum State: Equatable {
        case playing(CameraStreamSource)
        case unavailable
    }

    public let title: String
    public let state: State
    public let playbackMute: PlaybackMute

    public init(
        camera: Camera,
        streamProvider: any CameraStreamProviding,
        playbackMute: PlaybackMute = PlaybackMute()
    ) {
        title = camera.friendlyName ?? camera.name.value
        self.playbackMute = playbackMute
        if let source = streamProvider.streamSource(for: camera) {
            state = .playing(source)
        } else {
            state = .unavailable
        }
    }
}
