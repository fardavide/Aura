#if os(iOS)
import AVFoundation

final class FakeReadyPlayerLayer: AVPlayerLayer {
    override var isReadyForDisplay: Bool { true }
}
#endif
