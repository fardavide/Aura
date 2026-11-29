import SwiftUI

/// The camera wall uses the existing live transport without the detail controls or Picture-in-Picture.
public struct LivePreviewVideoView: View {
    @State private var model: LivePlayerModel
    private let onPlaybackStateChange: (LivePlayerModel.State) -> Void

    public init(url: URL, headers: [String: String], onPlaybackStateChange: @escaping (LivePlayerModel.State) -> Void) {
        _model = State(initialValue: LivePlayerModel(url: url, headers: headers))
        self.onPlaybackStateChange = onPlaybackStateChange
    }

    public var body: some View {
        LivePlayerView(model: model, presentation: .preview)
            .opacity(model.state == .playing ? 1 : 0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .onAppear {
                if !model.isMuted { model.toggleMute() }
                model.start()
            }
            .onDisappear {
                model.stop()
                onPlaybackStateChange(.paused)
            }
            .task(id: model.state) {
                let state = model.state
                if state == .playing {
                    // Wait for sustained playback before Auto opens another stream.
                    do { try await Task.sleep(for: .seconds(2)) } catch { return }
                }
                guard !Task.isCancelled else { return }
                onPlaybackStateChange(state)
            }
    }
}
