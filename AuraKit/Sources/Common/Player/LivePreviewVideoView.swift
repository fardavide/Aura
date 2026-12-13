import SwiftUI

/// The camera wall uses the existing live transport without the detail controls or Picture-in-Picture.
public struct LivePreviewVideoView: View {
    @State private var model: LivePlayerModel
    @State private var hasStarted = false
    @State private var holdsFrame = false
    private let isPaused: Bool
    private let cornerRadius: CGFloat
    private let mount: (LivePlayerModel) -> LivePlayerModel
    private let reclaim: () -> LivePlayerModel?
    private let unmount: (LivePlayerModel) -> Void
    private let onPlaybackStateChange: (LivePlayerModel.State) -> Void

    public init(
        url: URL,
        headers: [String: String],
        isPaused: Bool = false,
        onPlaybackStateChange: @escaping (LivePlayerModel.State) -> Void
    ) {
        self.init(
            url: url, headers: headers, isPaused: isPaused,
            mount: { $0 }, unmount: { $0.stop() }, onPlaybackStateChange: onPlaybackStateChange
        )
    }

    package init(
        url: URL,
        headers: [String: String],
        isPaused: Bool = false,
        cornerRadius: CGFloat = 0,
        mount: @escaping (LivePlayerModel) -> LivePlayerModel,
        reclaim: @escaping () -> LivePlayerModel? = { nil },
        unmount: @escaping (LivePlayerModel) -> Void,
        onPlaybackStateChange: @escaping (LivePlayerModel.State) -> Void
    ) {
        _model = State(initialValue: LivePlayerModel(url: url, headers: headers, playbackMute: PlaybackMute(isMuted: true)))
        self.isPaused = isPaused
        self.cornerRadius = cornerRadius
        self.mount = mount
        self.reclaim = reclaim
        self.unmount = unmount
        self.onPlaybackStateChange = onPlaybackStateChange
    }

    public var body: some View {
        ZStack {
            if hasStarted {
                let showsVideo = model.state == .playing || (holdsFrame && model.state == .paused)
                LivePlayerView(model: model, presentation: .preview, cornerRadius: cornerRadius, showsPicture: showsVideo)
                    .id(ObjectIdentifier(model))
                    .opacity(showsVideo ? 1 : 0)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onAppear { applyPlaybackIntent() }
        .onChange(of: isPaused) { applyPlaybackIntent() }
        .onDisappear {
            guard hasStarted else { return }
            unmount(model)
            hasStarted = false
            holdsFrame = false
            onPlaybackStateChange(.paused)
        }
        .task(id: model.state) {
            guard !isPaused else { return }
            let state = model.state
            if state == .playing {
                // Wait for sustained playback before Auto opens another stream.
                do { try await Task.sleep(for: .seconds(2)) } catch { return }
            }
            guard !Task.isCancelled else { return }
            onPlaybackStateChange(state)
        }
    }

    private func applyPlaybackIntent() {
        if isPaused {
            if !hasStarted, let returned = reclaim() {
                model = returned
                hasStarted = true
            }
            holdsFrame = model.state == .playing || model.state == .paused
            if hasStarted && model.isPlaying { model.togglePlayPause() }
            return
        }

        holdsFrame = false
        if hasStarted {
            // A paused HLS item can age out of the server's live window.
            if !model.isPlaying { model.retry() }
        } else {
            model = mount(model)
            model.start()
            hasStarted = true
        }
    }
}
