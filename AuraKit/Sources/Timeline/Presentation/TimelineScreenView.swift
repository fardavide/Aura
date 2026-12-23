import SwiftUI

import CamerasDomain
import CamerasEntities
import CamerasPresentation
import CommonDesign
import CommonPlayer
import TimelineDomain

public struct TimelineScreenView: View {
    // @State-pinned, like the sibling tabs: RootView builds a
    // fresh view model on every body re-evaluation (tab switches alone produce two), while the
    // `.task` closures below only rebind on an appearance. A plain `let` let a re-evaluation swap
    // the *displayed* model for a never-loaded one whose only exit from `.loading` — the
    // appearance-driven `loadIfNeeded` — stayed bound to the discarded instance: a permanent
    // full-screen spinner (`shouldRefreshNow` gates every refresh path off while `.loading`).
    // Pinning keeps the first instance for the view's identity lifetime, so the displayed and
    // task-driven model are always the same object; a connection change still rebuilds it via
    // RootView's `.id`.
    @State private var viewModel: TimelineScreenViewModel
    @State private var cameraWall: CameraGridViewModel
    private let makeTileViewModel: (Camera) -> PreviewTileViewModel
    private let makeRecordingPlayerViewModel: RecordingPlayerView.ModelFactory
    private let loadRecordingPreview: RecordingPlayerView.PreviewLoader
    private let onOpenSettings: () -> Void
    /// Where a clip cut on the detail screen is reached afterwards. The detail screen hides the
    /// tab bar, so it cannot select the tab itself.
    private let onOpenExports: () -> Void

    @State private var tiles = TileStore()
    @State private var cardHeight: CGFloat?
    @State private var disclosure: RecordingTimelineDisclosure
    @GestureState private var disclosureDrag: CGSize?
    @State private var openedRecording: RecordingRoute?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    // Pinned outside the grid's ScrollView (except over the side-by-side grid — see `showsHeader`),
    // so it needs its own measured height to
    // reserve as top spacing and its own scroll-offset tracking for its glass backing — see
    // `AuroraTabHeader`'s doc comment for why this is hand-rolled rather than a system toolbar.
    @State private var headerHeight: CGFloat = 0
    @State private var isHeaderGlass = false

    // Read the real size class so the layout re-evaluates on rotation. iOS-only: macOS has no
    // size class, so the side-by-side branch never applies there.
    #if os(iOS)
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    #endif

    /// True when the vertical size class is compact — in practice iPhone landscape. iPad reports a
    /// regular height in every orientation and multitasking mode (Split View / Stage Manager make
    /// only the *width* compact), and macOS has no size class, so neither takes the side-by-side layout.
    private var isCompactHeight: Bool {
        #if os(iOS)
        verticalSizeClass == .compact
        #else
        false
        #endif
    }

    /// The side-by-side grid needs every point of a compact height, so it drops the header and its
    /// rail carries the gear instead. Every other state is a centred message with room to spare, and
    /// keeps the header — and with it the route to Settings.
    private var showsHeader: Bool {
        guard isCompactHeight, case .ready = viewModel.state else { return true }
        return false
    }

    /// True when the horizontal size class is compact — iPhone portrait and narrow iPad splits.
    /// macOS has no size class, so it always lays out as regular width.
    private var isCompactWidth: Bool {
        #if os(iOS)
        horizontalSizeClass == .compact
        #else
        false
        #endif
    }

    /// True on iOS regular width (iPad) — the fixed 3-column grid and the large toolbar title.
    /// **macOS keeps `TimelineGridLayout.bestFit`** (0.3.4) and the compact title: it reports
    /// regular width too, but a ~28–38pt Mac title bar would clip a 28pt ExtraBold title or force
    /// the bar to grow, and no snapshot baseline covers macOS. A *platform* discriminator as much
    /// as a size-class one, so it is named for the decision it drives rather than the class it reads.
    private var usesFixedColumnGrid: Bool {
        #if os(iOS)
        horizontalSizeClass == .regular
        #else
        false
        #endif
    }

    public init(
        viewModel: TimelineScreenViewModel,
        cameraWall: CameraGridViewModel,
        startsWithTimelineExpanded: Bool = true,
        makeTileViewModel: @escaping (Camera) -> PreviewTileViewModel,
        makeRecordingPlayerViewModel: @escaping RecordingPlayerView.ModelFactory,
        loadRecordingPreview: @escaping RecordingPlayerView.PreviewLoader,
        onOpenSettings: @escaping () -> Void,
        onOpenExports: @escaping () -> Void
    ) {
        self.onOpenExports = onOpenExports
        _viewModel = State(initialValue: viewModel)
        _cameraWall = State(initialValue: cameraWall)
        _disclosure = State(initialValue: startsWithTimelineExpanded ? .expanded : .collapsed)
        self.makeTileViewModel = makeTileViewModel
        self.makeRecordingPlayerViewModel = makeRecordingPlayerViewModel
        self.loadRecordingPreview = loadRecordingPreview
        self.onOpenSettings = onOpenSettings
    }

    public var body: some View {
        NavigationStack {
            ZStack(alignment: .top) {
                content
                    // `.background` (inside `.auroraBackground()`) sizes itself to its content, and
                    // the `.loading` branch is a bare `ProgressView()` — without this the aurora
                    // background would only paint a postage-stamp patch behind it.
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .auroraBackground()
                if showsHeader {
                    VStack(alignment: .leading, spacing: 8) {
                        header
                        wallInformation(leadingPadding: usesFixedColumnGrid ? 24 : 16)
                    }
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { headerHeight = $0 }
                }
            }
            .auroraHiddenNavigationBar()
            .navigationDestination(item: $openedRecording) { recording in
                recordingDetail(for: recording)
            }
        }
        .onChange(of: openedRecording) { _, recording in
            if recording == nil { cameraWall.finishLivePreviewHandoff() }
        }
        .onDisappear { cameraWall.discardLivePreviewHandoff() }
        .task { await cameraWall.load() }
        .onChange(of: viewModel.transport.isLivePreviewPaused, initial: true) { _, isPaused in
            cameraWall.isPreviewPaused = isPaused
        }
        .task(id: isCameraWallActive) {
            guard isCameraWallActive else { return }
            await cameraWall.monitorWall()
        }
        .task { await viewModel.loadIfNeeded() }
        .task { await viewModel.autoRefresh() }
        // The playhead's own tick. It runs for the screen's life and does nothing while paused, so
        // play/pause never has to start or stop a task.
        .task { await viewModel.transport.run() }
        // Keeps the hero tile and the tile badges current while the screen is visible — without it
        // they would only update on `load()`/`performRefresh()` and freeze for the whole of playback.
        .task { await viewModel.followHero() }
        // Returning from the background catches up right away instead of waiting for the next
        // tick — the app may have been suspended for hours, leaving the whole screen at the old
        // live edge. Same gate as the periodic tick: never disturbs a scrub or history browsing.
        .task(id: scenePhase) {
            guard scenePhase == .active, viewModel.shouldRefreshNow else { return }
            await viewModel.refresh()
        }
    }

    private var header: some View {
        AuroraTabHeader("Cameras", isGlass: isHeaderGlass, onOpenSettings: onOpenSettings, accessory: {
            if case .ready = viewModel.state {
                HStack(spacing: 8) {
                    if !viewModel.transport.showsLivePreviews { TimelineDayLabel(clock: viewModel.clock) }
                    CameraPreviewMenu(selection: cameraWall.previewMode, select: cameraWall.selectPreviewMode)
                }
            }
        })
    }

    private var isCameraWallActive: Bool {
        openedRecording == nil && scenePhase != .background
    }

    private func wallInformation(leadingPadding: CGFloat) -> some View {
        CameraWallInformation(viewModel: cameraWall, leadingPadding: leadingPadding) { camera in
            openRecording(camera, at: .now)
        }
    }

    @ViewBuilder private var content: some View {
        switch viewModel.state {
        case .loading:
            ProgressView()
        case .empty:
            ContentUnavailableView("No cameras", systemImage: "video.slash")
        case .failed:
            ContentUnavailableView {
                Label("Can't reach the server", systemImage: "wifi.slash")
            } description: {
                Text("Check your connection settings.")
            } actions: {
                Button("Retry") { Task { await viewModel.load() } }
                    .buttonStyle(.auroraGradient)
                Button("Settings", action: onOpenSettings)
                    .buttonStyle(.plain)
                    .auroraChip()
            }
        case let .ready(cameras, timeline):
            let visible = cameraWall.selectedGroupName == nil ? cameras : cameraWall.visibleCameras
            ready(cameras: visible, timeline: timeline)
        }
    }

    @ViewBuilder
    private func ready(cameras: [Camera], timeline: DayTimeline) -> some View {
        // iPhone landscape is wide but short: a bottom scrubber would eat the scarce height, so put
        // the grid and a vertical scrubber side by side. Everywhere else keeps the bottom card.
        Group {
            if isCompactHeight {
                sideBySide(cameras: cameras, timeline: timeline)
            } else {
                bottomCard(cameras: cameras, timeline: timeline)
            }
        }
        .modifier(TimelineDisclosureMotion(disclosure: disclosure, translation: disclosureDrag))
    }

    private func bottomCard(cameras: [Camera], timeline: DayTimeline) -> some View {
        let visibleHeight: CGFloat? = if let cardHeight {
            disclosure.visibleControlsExtent(fullExtent: cardHeight, translation: disclosureDrag, edge: .bottom)
        } else {
            disclosure == .collapsed ? 0 : nil
        }
        let bottomInset = TimelineDisclosureHandle.bottomHeight + (visibleHeight ?? 180)
        return GeometryReader { proxy in
            ZStack(alignment: .bottom) {
                grid(cameras: cameras, bottomInset: bottomInset)
                VStack(spacing: 0) {
                    TimelineDisclosureHandle(
                        edge: .bottom, controlsExtent: cardHeight ?? 0, identifier: "camera-wall-timeline-disclosure",
                        disclosure: $disclosure, drag: $disclosureDrag
                    )
                    ScrollableTimelineView(
                        arrangement: isCompactWidth ? .stack : .row,
                        span: viewModel.span, timeline: timeline, clock: viewModel.clock, transport: viewModel.transport
                    ) { time in
                        viewModel.scrub(to: time)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { cardHeight = $0 }
                    .modifier(TimelineBottomControls(
                        visibleHeight: visibleHeight, disclosure: disclosure,
                        fullHeight: cardHeight, bottomInset: proxy.safeAreaInsets.bottom
                    ))
                }
                .frame(maxWidth: .infinity)
                .modifier(TimelineDisclosureBackgroundDrag(
                    edge: .bottom, controlsExtent: cardHeight ?? 0, disclosure: $disclosure, drag: $disclosureDrag
                ))
                .auroraSheet(edge: .bottom, showsGrabber: false, showsGlow: false)
            }
            .background(alignment: .bottom) {
                // The glow extends above the sheet, so it must sit behind the camera wall.
                Color.clear
                    .frame(height: bottomInset)
                    .background(alignment: .top) {
                        AuroraGlow().padding(-30)
                            .ignoresSafeArea(.container, edges: .bottom)
                    }
                    .allowsHitTesting(false)
            }
        }
    }

    private func sideBySide(cameras: [Camera], timeline: DayTimeline) -> some View {
        // Drive the split from the available size directly: a flexible GeometryReader sibling inside an
        // HStack collapses both panes, so measure once and lay out with explicit widths/heights.
        GeometryReader { geo in
            let cardWidth: CGFloat = 160
            let gap: CGFloat = 12
            let visibleWidth = disclosure.visibleControlsExtent(fullExtent: cardWidth, translation: disclosureDrag, edge: .trailing)
            let columnWidth = max(0, geo.size.width - TimelineDisclosureHandle.size - visibleWidth - gap)
            VStack(spacing: 8) {
                HStack(alignment: .top, spacing: 8) {
                    wallInformation(leadingPadding: 0)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    CameraPreviewMenu(selection: cameraWall.previewMode, select: cameraWall.selectPreviewMode)
                    AuroraSettingsButton(action: onOpenSettings)
                }
                .padding(.trailing, 12)

                HStack(spacing: gap) {
                    if cameras.isEmpty {
                        ContentUnavailableView("No cameras in this group", systemImage: "video.slash")
                            .frame(width: columnWidth)
                    } else {
                        // One camera fills the landscape column, with the next just below it.
                        ScrollView {
                            LazyVStack(spacing: 12) {
                                ForEach(cameras) { camera in
                                    cameraTile(camera, style: .regularGrid)
                                        .frame(width: columnWidth, height: columnWidth * 9 / 16)
                                }
                            }
                        }
                        .frame(width: columnWidth)
                    }

                    HStack(spacing: 0) {
                        TimelineDisclosureHandle(
                            edge: .trailing, controlsExtent: cardWidth, identifier: "camera-wall-timeline-disclosure",
                            disclosure: $disclosure, drag: $disclosureDrag
                        )
                        ScrollableTimelineView(
                            arrangement: .rail,
                            span: viewModel.span, timeline: timeline, clock: viewModel.clock, transport: viewModel.transport
                        ) { time in
                            viewModel.scrub(to: time)
                        }
                        .frame(width: cardWidth)
                        .frame(width: visibleWidth, alignment: .leading)
                        .clipped()
                        .contentShape(.rect)
                        .allowsHitTesting(disclosure == .expanded)
                        .accessibilityHidden(disclosure == .collapsed)
                    }
                    .frame(maxHeight: .infinity)
                    .modifier(TimelineDisclosureBackgroundDrag(
                        edge: .trailing, controlsExtent: cardWidth, disclosure: $disclosure, drag: $disclosureDrag
                    ))
                    .auroraSheet(edge: .trailing, showsGrabber: false, showsGlow: false)
                }
                .background(alignment: .trailing) {
                    Color.clear
                        .frame(width: TimelineDisclosureHandle.size + visibleWidth)
                        .background(alignment: .leading) {
                            AuroraGlow().padding(-30)
                                .ignoresSafeArea(.container, edges: .trailing)
                        }
                        .allowsHitTesting(false)
                }
            }
        }
        .padding(.leading, 12)
        .padding(.top, 8)
    }

    @ViewBuilder
    private func grid(cameras: [Camera], bottomInset: CGFloat) -> some View {
        if cameras.isEmpty {
            ContentUnavailableView("No cameras in this group", systemImage: "video.slash")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.top, headerHeight)
                .padding(.bottom, bottomInset)
        } else if isCompactWidth {
            // Hero + the rest in **one** container over **one** `ForEach`, so a hero flip is a
            // reorder — `Camera.id` keeps each tile's identity, and `ScrubbingPlayerView`/the
            // tile's `.task`s never re-run on the swap (see `HeroGridLayout`).
            let ordered = viewModel.transport.showsLivePreviews && !cameraWall.wallCameras.isEmpty
                ? cameraWall.wallCameras
                : viewModel.heroOrderedCameras(cameras)
            ScrollView {
                HeroGridLayout(spacing: 12) {
                    ForEach(ordered) { camera in
                        cameraTile(camera, style: camera.id == ordered.first?.id ? .hero : .compactGrid)
                    }
                }
                // On the layout, not the tile: the tiles below the hero are positioned by
                // `HeroGridLayout`, so an animation scoped inside a tile would let them snap.
                .animation(.auroraHeroSwap, value: ordered.first?.id)
                .padding(16)
                .padding(.top, headerHeight)
                .padding(.bottom, bottomInset)
            }
            .auroraTrackingScrollGlass(isGlass: $isHeaderGlass)
        } else if usesFixedColumnGrid {
            // iPad: a fixed 3-column grid — `bestFit` would pick two huge columns for a handful of
            // cameras on an 11" iPad, which the mock does not show.
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 14), count: 3), spacing: 14) {
                    ForEach(cameras) { camera in cameraTile(camera, style: .regularGrid) }
                }
                .padding(24)
                .padding(.top, headerHeight)
                .padding(.bottom, bottomInset)
            }
            .auroraTrackingScrollGlass(isGlass: $isHeaderGlass)
        } else {
            // macOS: size the tiles to the window — a handful of cameras fills it like a video wall
            // rather than huddling at the adaptive minimum in a corner of a big display (0.3.4).
            GeometryReader { geo in
                let spacing: CGFloat = 12
                let padding: CGFloat = 16
                let available = CGSize(
                    width: max(0, geo.size.width - padding * 2),
                    height: max(0, geo.size.height - headerHeight - bottomInset - padding * 2)
                )
                let layout = TimelineGridLayout.bestFit(
                    tileCount: cameras.count,
                    available: available,
                    spacing: spacing,
                    minimumTileWidth: 220
                )
                ScrollView {
                    LazyVGrid(
                        columns: Array(
                            repeating: GridItem(.fixed(layout.tileWidth), spacing: spacing),
                            count: layout.columnCount
                        ),
                        spacing: spacing
                    ) {
                        ForEach(cameras) { camera in cameraTile(camera, style: .regularGrid) }
                    }
                    // Center the wall in the space above the scrubber card; the fallback
                    // (more cameras than fit) grows past `minHeight` and scrolls as before.
                    .frame(maxWidth: .infinity, minHeight: available.height)
                    .padding(padding)
                    .padding(.top, headerHeight)
                    .padding(.bottom, bottomInset)
                }
                .auroraTrackingScrollGlass(isGlass: $isHeaderGlass)
            }
        }
    }

    private func cameraTile(_ camera: Camera, style: PreviewTileStyle) -> some View {
        let anchor = tiles.livePreviewAnchor(for: camera.id)
        return Button {
            guard openedRecording == nil else { return }
            let liveTile: LiveTileOpening?
            if viewModel.transport.showsLivePreviews {
                let player = cameraWall.takeLivePreview(for: camera)
                liveTile = LiveTileOpening(
                    player: player,
                    still: cameraWall.isOffline(camera) && player == nil ? nil : cameraWall.previewImage(for: camera),
                    isPaused: viewModel.transport.isLivePreviewPaused,
                    anchor: anchor,
                    cornerRadius: style == .hero ? 24 : 18
                )
            } else {
                liveTile = nil
            }
            openRecording(camera, at: viewModel.detailStartInstant, liveTile: liveTile)
        } label: {
            if viewModel.transport.showsLivePreviews {
                CameraWallTile(viewModel: cameraWall, camera: camera, isHero: style == .hero, isActive: isCameraWallActive)
                    .aspectRatio(16.0 / 9.0, contentMode: .fit)
                    .livePreviewAnchor(anchor)
            } else {
                PreviewTileView(
                    viewModel: tiles.tile(for: camera, make: makeTileViewModel),
                    clock: viewModel.clock,
                    transport: viewModel.transport,
                    range: viewModel.span,
                    style: style,
                    alertLabel: viewModel.alertLabels[camera.name]
                )
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(camera.friendlyName ?? camera.name.value)
    }

    @ViewBuilder private func recordingDetail(for recording: RecordingRoute) -> some View {
        let cameras = if case .ready(let cameras, _) = viewModel.state { cameras } else { [recording.camera] }
        let detail = RecordingPlayerView(
            viewModel: recording.viewModel,
            cameras: cameras,
            makeViewModel: makeRecordingPlayerViewModel,
            loadPreview: loadRecordingPreview,
            onOpenExports: onOpenExports,
            keepsLivePreview: { cameraWall.ownsLivePreview($0, for: recording.camera.id) }
        )
        if let livePreview = recording.livePreview, !reduceMotion {
            detail.liveVideoNavigation(livePreview)
        } else {
            detail
        }
    }

    private func openRecording(_ camera: Camera, at instant: Date, liveTile: LiveTileOpening? = nil) {
        guard openedRecording == nil else { return }
        let detail = makeRecordingPlayerViewModel(camera, instant, .automatic)
        if let liveTile { detail.prepareLivePreview(liveTile.player, isPaused: liveTile.isPaused) }
        if liveTile?.player !== detail.livePlayback { cameraWall.discardLivePreviewHandoff() }
        if let liveTile, let playback = detail.livePlayback {
            playback.beginVideoNavigation(
                still: liveTile.still,
                from: liveTile.anchor,
                cornerRadius: liveTile.cornerRadius,
                reduceMotion: reduceMotion
            )
        }
        viewModel.transport.pause()
        openedRecording = RecordingRoute(
            camera: camera, instant: instant, viewModel: detail, livePreview: detail.livePlayback
        )
    }
}

private struct LiveTileOpening {
    let player: LivePlayerModel?
    let still: Data?
    let isPaused: Bool
    let anchor: LivePreviewAnchor
    let cornerRadius: CGFloat
}

/// The pushed recordings player: which camera, and the instant the tile was tapped at — the
/// playhead the full-resolution stream opens on.
private struct RecordingRoute: Hashable {
    let camera: Camera
    let instant: Date
    let viewModel: RecordingPlayerViewModel
    let livePreview: LivePlayerModel?

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.camera.id == rhs.camera.id && lhs.instant == rhs.instant
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(camera.id)
        hasher.combine(instant)
    }
}

/// Keeps one tile view model per camera alive across re-renders (so players aren't rebuilt).
@MainActor
private final class TileStore {
    private var tiles: [CameraName: PreviewTileViewModel] = [:]
    private var anchors: [CameraName: LivePreviewAnchor] = [:]

    func livePreviewAnchor(for camera: CameraName) -> LivePreviewAnchor {
        if let anchor = anchors[camera] { return anchor }
        let anchor = LivePreviewAnchor()
        anchors[camera] = anchor
        return anchor
    }

    func tile(for camera: Camera, make: (Camera) -> PreviewTileViewModel) -> PreviewTileViewModel {
        if let existing = tiles[camera.name] { return existing }
        let created = make(camera)
        tiles[camera.name] = created
        return created
    }
}
