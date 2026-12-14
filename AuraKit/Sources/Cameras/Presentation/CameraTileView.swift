import SwiftUI

import CamerasDomain
import CamerasEntities
import CommonDesign
import CommonPlayer

/// A wall tile and the visibility that lets it borrow a live preview from the camera wall.
package struct CameraWallTile: View {
    private let viewModel: CameraGridViewModel
    private let camera: Camera
    private let isHero: Bool
    private let isActive: Bool
    @State private var isVisible = false

    package init(viewModel: CameraGridViewModel, camera: Camera, isHero: Bool, isActive: Bool) {
        self.viewModel = viewModel
        self.camera = camera
        self.isHero = isHero
        self.isActive = isActive
    }

    package var body: some View {
        CameraTileView(
            camera: camera,
            activity: viewModel.activity(for: camera),
            isOffline: viewModel.isOffline(camera),
            imageData: viewModel.previewImage(for: camera),
            style: isHero ? .hero : .tile,
            previewStatus: viewModel.previewStatus(for: camera),
            liveSource: isActive ? viewModel.livePreviewSource(for: camera) : nil,
            mountLivePreview: { viewModel.mountLivePreview($0, for: camera) },
            reclaimLivePreview: { viewModel.reclaimLivePreview(for: camera) },
            unmountLivePreview: { viewModel.unmountLivePreview($0, for: camera.id) },
            onPlaybackStateChange: { state in
                switch state {
                case .playing: viewModel.reportLivePreviewReady(for: camera.id)
                case .loading: viewModel.reportLivePreviewBuffering(for: camera.id)
                case .paused: viewModel.reportLivePreviewStopped(for: camera.id)
                case .failed: viewModel.reportLivePreviewFailure(for: camera.id)
                }
            }
        )
        .onScrollVisibilityChange(threshold: 0.2) {
            isVisible = $0
            viewModel.setPreviewVisibility($0 && isActive, for: camera.id)
        }
        .onChange(of: isActive) { _, active in
            viewModel.setPreviewVisibility(isVisible && active, for: camera.id)
        }
        .onDisappear {
            isVisible = false
            viewModel.setPreviewVisibility(false, for: camera.id)
        }
    }
}

/// A still stays behind the video so the tile can keep showing a picture while live playback loads.
struct CameraTileView: View {
    let camera: Camera
    let activity: CameraActivity?
    let isOffline: Bool
    let imageData: Data?
    let style: Style
    let previewStatus: CameraGridViewModel.PreviewStatus
    var liveSource: CameraStreamSource? = nil
    var mountLivePreview: (LivePlayerModel) -> LivePlayerModel = { $0 }
    var reclaimLivePreview: () -> LivePlayerModel? = { nil }
    var unmountLivePreview: (LivePlayerModel) -> Void = { $0.stop() }
    var onPlaybackStateChange: (LivePlayerModel.State) -> Void = { _ in }

    @State private var image: Image?

    var body: some View {
        Color.auroraNoFootage
            .overlay {
                if let image, !isOffline || liveSource != nil {
                    image.resizable().scaledToFill()
                }
            }
            .overlay {
                if let liveSource {
                    LivePreviewVideoView(
                        url: liveSource.url, headers: liveSource.headers,
                        isPaused: previewStatus == .paused,
                        cornerRadius: style == .hero ? 24 : 18,
                        mount: mountLivePreview,
                        reclaim: reclaimLivePreview,
                        unmount: unmountLivePreview,
                        onPlaybackStateChange: onPlaybackStateChange
                    )
                    .id(liveSource.url)
                }
            }
            .clipped()
            .overlay { overlay }
            .modifier(TileFrame(style: style))
            .task(id: imageData) {
                image = imageData.flatMap(platformImage(from:))
            }
    }

    @ViewBuilder private var overlay: some View {
        if isOffline && liveSource == nil {
            OfflineTileOverlay(name: displayName, style: style)
                .overlay(alignment: .topLeading) {
                    if previewStatus == .unavailable {
                        PreviewStatusPill(status: previewStatus).padding(style == .hero ? 12 : 10)
                    }
                }
        } else {
            LiveTileOverlay(name: displayName, activity: activity, style: style, previewStatus: previewStatus)
        }
    }

    private var displayName: String { camera.friendlyName ?? camera.name.value }

    /// Whether the wall lays this tile out as the hero (full-bleed, gradient rim, larger type) or a
    /// regular tile (1pt glass frame, compact type). Set by `CameraWallLayout.Style.hasHero` and
    /// which camera, if any, is `CameraGridViewModel.heroCamera` — not a property of the tile itself.
    enum Style: Equatable {
        case hero
        case tile
    }
}

/// The hero gets the gradient video-frame rim at r24; a regular tile gets a 1pt glass stroke at r18
/// (mock: 1px `rgba(255,255,255,0.14)` frame r19 outer / r18 inner). No `AuroraGlow` on the hero
/// here — `.auroraFrame` clips its content and the tile root is opaque, so a glow confined to the
/// hero's own bounds would paint zero visible pixels; the screen's one glow sits behind the whole
/// wall instead (`CameraGridView`).
private struct TileFrame: ViewModifier {
    let style: CameraTileView.Style

    func body(content: Content) -> some View {
        switch style {
        case .hero:
            content.auroraFrame(cornerRadius: 24)
        case .tile:
            content
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(.auroraChipBorder, lineWidth: 1)
                }
        }
    }
}

private struct LiveTileOverlay: View {
    let name: String
    let activity: CameraActivity?
    let style: CameraTileView.Style
    let previewStatus: CameraGridViewModel.PreviewStatus

    var body: some View {
        LinearGradient(colors: [.black.opacity(0.78), .clear], startPoint: .bottom, endPoint: .center)
            .overlay(alignment: .topLeading) { PreviewStatusPill(status: previewStatus).padding(padding) }
            .overlay(alignment: .bottomLeading) {
                TileName(name: name, style: style).foregroundStyle(.white).padding(padding)
            }
            .overlay(alignment: .bottomTrailing) {
                if let activity { ActivityBadge(activity: activity, style: style).padding(padding) }
            }
    }

    private var padding: CGFloat {
        switch style {
        case .hero: 12
        case .tile: 10
        }
    }
}

private struct PreviewStatusPill: View {
    let status: CameraGridViewModel.PreviewStatus

    var body: some View {
        if status == .live {
            AuroraLivePill(style: .glass)
        } else {
            VStack(alignment: .leading, spacing: 1) {
                switch status {
                case .still(let interval):
                    Text(interval == CameraGridViewModel.fastPreviewInterval ? "0.5 s preview" : "2 s preview")
                case .connecting:
                    Text("Connecting…")
                case .paused:
                    Text("Paused")
                case .unavailable:
                    Text("Live unavailable")
                    Text("0.5 s preview")
                case .live:
                    EmptyView()
                }
            }
            .auroraText(.captionEmphasis)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .foregroundStyle(.white)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Color.auroraVideoChipFill, in: Capsule())
            .overlay { Capsule().strokeBorder(.auroraVideoChipBorder, lineWidth: 1) }
            .accessibilityElement(children: .combine)
        }
    }
}

private struct OfflineTileOverlay: View {
    let name: String
    let style: CameraTileView.Style

    var body: some View {
        VStack(spacing: 5) {
            Image(systemName: "video.slash.fill").font(.aurora(.headline))
            Text("Offline").auroraText(.caption)
        }
        .foregroundStyle(.auroraTextTertiary)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .bottomLeading) {
            TileName(name: name, style: style)
                .foregroundStyle(.auroraTextSecondary)
                .opacity(0.7)
                .padding(padding)
        }
    }

    private var padding: CGFloat {
        switch style {
        case .hero: 12
        case .tile: 10
        }
    }
}

/// No foreground colour of its own — over the live scrim the caller inks it `.white`; over the
/// offline (no-scrim, near-white-in-light) backing the caller inks it `.auroraTextSecondary`
/// instead, so it never renders white-on-white.
private struct TileName: View {
    let name: String
    let style: CameraTileView.Style

    var body: some View {
        Text(name)
            .auroraText(style == .hero ? .heroTitle : .tileTitle)
            .lineLimit(1)
    }
}

/// The gradient (alert) / amber (detection) pill that marks what Frigate is tracking on a tile.
private struct ActivityBadge: View {
    let activity: CameraActivity
    let style: CameraTileView.Style

    var body: some View {
        HStack(spacing: 4) {
            if activity.severity == .alert {
                Image(systemName: "person.fill")
            }
            Text(activity.label)
        }
        .auroraBadge(tone, size: style == .hero ? .regular : .compact)
    }

    private var tone: AuroraBadgeTone {
        switch activity.severity {
        case .alert: .alert
        case .detection: .detection
        }
    }
}
