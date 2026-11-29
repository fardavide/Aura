import SwiftUI

import CamerasDomain
import CommonDesign
import CommonPlayer

/// The camera grid, and the stack that pushes one camera's live stream — and, from there, that
/// camera's recordings. The recordings screen belongs to the Timeline vertical, so it arrives as
/// an injected builder rather than as a dependency of this one.
public struct CameraGridView<CameraTimeline: View>: View {
    @State private var viewModel: CameraGridViewModel
    private let onOpenSettings: () -> Void
    private let makeDetailViewModel: (Camera) -> CameraDetailViewModel
    private let cameraTimeline: (Camera, [Camera]) -> CameraTimeline

    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.scenePhase) private var scenePhase
    @State private var detailPath: [Camera] = []
    // Pinned outside the wall's ScrollView, so it needs its own measured height to reserve as top
    // spacing and its own scroll-offset tracking to know when to show its glass backing — see
    // `AuroraTabHeader`'s doc comment for why this is hand-rolled rather than a system toolbar.
    @State private var headerHeight: CGFloat = 0
    @State private var isHeaderGlass = false

    public init(
        viewModel: CameraGridViewModel,
        onOpenSettings: @escaping () -> Void,
        makeDetailViewModel: @escaping (Camera) -> CameraDetailViewModel,
        @ViewBuilder cameraTimeline: @escaping (Camera, [Camera]) -> CameraTimeline
    ) {
        _viewModel = State(initialValue: viewModel)
        self.onOpenSettings = onOpenSettings
        self.makeDetailViewModel = makeDetailViewModel
        self.cameraTimeline = cameraTimeline
    }

    public var body: some View {
        NavigationStack(path: $detailPath) {
            screen
                .auroraBackground()
                .navigationTitle("Cameras")
                .auroraHiddenNavigationBar()
                .task { await viewModel.load() }
                .task(id: isPreviewWallActive) {
                    guard isPreviewWallActive else { return }
                    await viewModel.monitorWall()
                }
                .navigationDestination(for: Camera.self) { camera in
                    let cameras = if case .loaded(let cameras) = viewModel.state { cameras } else { [camera] }
                    CameraDetailView(
                        camera: camera,
                        cameras: cameras,
                        preview: { viewModel.previewImage(for: $0).flatMap(platformImage(from:)) },
                        makeViewModel: makeDetailViewModel,
                        cameraTimeline: { cameraTimeline($0, cameras) }
                    )
                }
        }
    }

    private var isPreviewWallActive: Bool { detailPath.isEmpty && scenePhase != .background }

    /// The pinned header floats over the scrolling wall (glass fading in once tiles scroll behind
    /// it); the chip rows stay pinned below it, outside the scroll, same as before. Every piece
    /// outside the `switch` in `content`, so the title and the gear render in every state
    /// (`.loading`, `.loaded`, `.empty` and `.failed` alike) — `.empty` in particular has no
    /// actions of its own, so losing the gear there would strand the user with no route to Settings.
    private var screen: some View {
        ZStack(alignment: .top) {
            VStack(alignment: .leading, spacing: verticalSizeClass == .compact ? 8 : 12) {
                Color.clear.frame(height: headerHeight)
                if viewModel.hasSummaryChips {
                    summaryChips(leadingPadding: contentPadding)
                }
                groupChipsRow
                content
            }
            header
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { headerHeight = $0 }
        }
    }

    private var header: some View {
        AuroraTabHeader("Cameras", isGlass: isHeaderGlass, onOpenSettings: onOpenSettings, accessory: {
            if case .loaded = viewModel.state {
                CameraPreviewMenu(selection: viewModel.previewMode, select: viewModel.selectPreviewMode)
            }
        })
    }

    private func summaryChips(leadingPadding: CGFloat) -> some View {
        CameraSummaryChips(
            rightNow: viewModel.rightNow,
            todayChipText: viewModel.todayChipText,
            todayBreakdownText: viewModel.todayBreakdownText,
            freeBytes: viewModel.storage?.freeBytes,
            retentionChipText: viewModel.retentionChipText,
            offlineChipText: viewModel.offlineChipText,
            leadingPadding: leadingPadding
        )
    }


    @ViewBuilder private var groupChipsRow: some View {
        if !viewModel.groups.isEmpty {
            GroupChips(
                groups: viewModel.groups,
                selected: viewModel.selectedGroupName,
                onSelect: viewModel.selectGroup,
                leadingPadding: contentPadding
            )
        }
    }

    @ViewBuilder private var content: some View {
        switch viewModel.state {
        case .loading:
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        case .loaded:
            wallScroller
        case .empty:
            ContentUnavailableView("No cameras", systemImage: "video.slash")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .failed(let error):
            ContentUnavailableView {
                Label("Couldn't load cameras", systemImage: "exclamationmark.triangle")
            } description: {
                Text(message(for: error))
            } actions: {
                Button("Retry") { Task { await viewModel.load() } }
                Button("Settings", action: onOpenSettings)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    /// The one `ScrollView` on screen. A group whose cameras are all disabled/hidden shows an empty
    /// state instead of the wall — the group chip must never look like it did nothing. No
    /// `.scrollClipDisabled()`: scrolled tiles must never paint over the pinned header.
    private var wallScroller: some View {
        ScrollView {
            if viewModel.visibleCameras.isEmpty {
                ContentUnavailableView("No cameras in this group", systemImage: "video.slash")
                    .frame(maxWidth: .infinity, minHeight: 280)
            } else {
                wall
                    .padding(.horizontal, contentPadding)
                    .padding(.bottom, 24)
            }
        }
        .auroraTrackingScrollGlass(isGlass: $isHeaderGlass)
        .refreshable { await viewModel.load() }
    }

    /// One `ForEach` inside `CameraWallLayout`, so a hero swap re-proposes a size and flips a style
    /// parameter rather than re-parenting a tile — the tile's decoded-image `@State` survives.
    /// Hero order and hero styling both come from `wallStyle.hasHero`: the compact-height 3-up wall
    /// (no hero) iterates `visibleCameras` in place, so an alert never reshuffles it.
    private var wall: some View {
        CameraWallLayout(style: wallStyle, spacing: 12) {
            ForEach(wallStyle.hasHero ? viewModel.wallCameras : viewModel.visibleCameras) { camera in
                NavigationLink(value: camera) {
                    CameraTileView(
                        camera: camera,
                        activity: viewModel.activity(for: camera),
                        isOffline: viewModel.isOffline(camera),
                        imageData: viewModel.previewImage(for: camera),
                        style: wallStyle.hasHero && camera.id == viewModel.heroCamera?.id ? .hero : .tile,
                        previewStatus: viewModel.previewStatus(for: camera),
                        liveSource: isPreviewWallActive ? viewModel.livePreviewSource(for: camera) : nil,
                        onPlaybackStateChange: { state in
                            switch state {
                            case .playing: viewModel.reportLivePreviewReady(for: camera.id)
                            case .loading: viewModel.reportLivePreviewBuffering(for: camera.id)
                            case .paused: viewModel.reportLivePreviewStopped(for: camera.id)
                            case .failed: viewModel.reportLivePreviewFailure(for: camera.id)
                            }
                        }
                    )
                }
                .buttonStyle(.plain)
                .onScrollVisibilityChange(threshold: 0.2) {
                    viewModel.setPreviewVisibility($0, for: camera.id)
                }
                .onDisappear { viewModel.setPreviewVisibility(false, for: camera.id) }
            }
        }
        .animation(.auroraHeroSwap, value: viewModel.heroCamera)
        .background {
            AuroraGlow()
                .padding(.horizontal, -contentPadding)
                .padding(.vertical, -12)
        }
    }

    /// A full-width vertical list in iPhone portrait (compact width, regular height), with a hero
    /// on top; a uniform 3-up grid in iPhone landscape (compact height), no hero; a 2fr/1fr hero
    /// leading layout on iPad and macOS (regular width).
    private var wallStyle: CameraWallLayout.Style {
        if verticalSizeClass == .compact {
            return .uniform(columns: 3)
        }
        if horizontalSizeClass == .compact {
            return .heroTop
        }
        return .heroLeading
    }

    private var contentPadding: CGFloat {
        horizontalSizeClass == .compact ? 16 : 24
    }

    private func message(for error: CamerasError) -> String {
        switch error {
        case .unreachable: "Can't reach the server. Check the address and your connection."
        case .notAuthorized: "Authentication failed. Check your username and password."
        case .serverUnavailable: "The server returned an error. Try again later."
        case .invalidData: "The server's response couldn't be read."
        case .unknown: "Something went wrong."
        }
    }
}
