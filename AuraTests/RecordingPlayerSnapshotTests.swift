import SwiftUI
import Testing

import CamerasEntities
import TestDoubles
import TimelineDomain
import TimelinePresentation

/// Screenshot tests for the Timeline-detail screen. Recorded video never renders in a snapshot, so
/// `RecordingDetailLayout` is captured over a black placeholder: what's verified is the chrome —
/// the hero badges, the glass timeline panel with its day-overview bar, scrub track, ruler and
/// transport — in each of the three arrangements the device matrix produces (phone upright, phone
/// on its side, iPad), and that it all sits inside the safe area. The Hour-zoom filmstrip is
/// captured the same way network images can't render, so its store is given no material and the
/// strip degrades to its stable placeholder cells.
///
/// Driven by literal `RecordingDetailState`, so no `AVPlayer` and no server are involved.
@MainActor
struct RecordingPlayerSnapshotTests {

    @Test func `given collapsed timeline controls then the handle stays beside the video`() {
        let view = recordingDetailScreen(
            state: detailState(),
            startsWithTimelineExpanded: false
        ) { Color.black }

        assertScreenSnapshot(view, named: "detail-collapsed")
    }

    @Test func `given live playback fails then the error and retry fit the video slot`() {
        // given
        let view = recordingDetailScreen(
            state: detailState(instant: snapshotNow, isPlaying: false, slot: .liveStreamFailed, isLive: true, isPlayable: false),
            retryLive: {}
        ) { Color.black }

        // then
        assertScreenSnapshot(view, named: "detail-live-failed")
    }

    @Test func `given a playing recording when the screen is shown then the timeline panel reads`() {
        // given
        let view = recordingDetail(state: detailState())

        // then
        assertScreenSnapshot(view, named: "detail")
    }

    @Test func `given a paused recording at eight times speed then the transport matches`() {
        // given
        let view = recordingDetail(state: detailState(isPlaying: false, speed: .eightX))

        // then
        assertScreenSnapshot(view, named: "detail-paused-8x")
    }

    @Test func `given the week zoom then the track covers more of the span`() {
        // given
        let view = recordingDetail(state: detailState(zoom: .week))

        // then
        assertScreenSnapshot(view, named: "detail-week")
    }

    @Test func `given the hour zoom then the filmstrip's placeholder slots line the track`() {
        // given
        let view = recordingDetail(state: detailState(zoom: .hour))

        // then
        assertScreenSnapshot(view, named: "detail-hour")
    }

    @Test func `given a playhead with nothing recorded then the hero says so`() {
        // given — the card goes with the picture: no rim, no glow, no chip, the message on the aurora
        let view = recordingDetail(
            state: detailState(
                instant: snapshotSpanStart.addingTimeInterval(20 * 3600),
                timeline: gappyTimelineFixture(),
                slot: .noFootage,
                isPlayable: false
            )
        )

        // then
        assertScreenSnapshot(view, named: "detail-no-footage")
    }

    @Test func `given the playhead parked at the live edge then the Live chip is prominent`() {
        // given
        let view = recordingDetail(state: detailState(instant: snapshotNow, isMuted: true, isLive: true))

        // then
        assertScreenSnapshot(view, named: "detail-live")
    }

    @Test func `given area highlights then the surface and the initial camera slot are outlined`() {
        // given — diagnostics on: the outlined slot must never sit under the glass panel, and the
        // outlined surface shows how far zoomed footage may legitimately spill
        let view = recordingDetail(state: detailState())
            .environment(\.cameraAreaHighlights, true)

        // then
        assertScreenSnapshot(view, named: "detail-areas")
    }

    @Test func `given the playhead inside a detection marker then the hero badge is amber`() {
        // given — 15.5–16.2 h in `richTimelineFixture()` is a detection marker
        let view = recordingDetail(state: detailState(instant: snapshotSpanStart.addingTimeInterval(15.8 * 3600)))

        // then
        assertScreenSnapshot(view, named: "detail-detection")
    }

    @Test func `given the playhead at the start of the span then the region before it is hatched`() {
        // given — every other fixture sits well inside the two-day span, so the widest zoom never
        // shows the "before this camera's history" hatch; parking near the start at week zoom does
        let view = recordingDetail(
            state: detailState(instant: snapshotSpanStart.addingTimeInterval(0.5 * 3600), zoom: .week)
        )

        // then
        assertScreenSnapshot(view, named: "detail-span-start")
    }

    @Test func `given an unreachable server then the failure card fits the video slot`() {
        // given — the same unframed stack Live draws for "No live stream", centred in the slot;
        // the placeholder picture behind it is hidden with the rest of the card
        let view = recordingDetail(state: detailState(slot: .failed, isPlayable: false))

        // then
        assertScreenSnapshot(view, named: "detail-failed")
    }
}

// MARK: - View builder

@MainActor
private func recordingDetail(state: RecordingDetailState) -> some View {
    recordingDetailScreen(state: state) {
        Color.black
    }
}

/// Wrapped in a real `NavigationStack` with an inline title, mirroring `RecordingPlayerView`
/// exactly (including hiding the nav bar in the compact/landscape `.rail` arrangement) —
/// `.stacked`/`.split`'s growth canvas reads `GeometryReader`'s `safeAreaInsets.top` to find the
/// true nav bar height (see `RecordingDetailLayout.growingAboveThePanel`), so a bare
/// `RecordingDetailLayout` here would bake the wrong (nav-bar-less) geometry into the baseline —
/// same reason `CameraDetailSnapshotTests.liveControls` wraps `LiveVideoLayout` the same way. The
/// `.rail` arrangement doesn't read `safeAreaInsets.top` at all, but a visible nav bar still
/// shrinks the canvas `RecordingDetailLayout`'s own `GeometryReader` measures, so hiding it in
/// compact height (as production does) keeps `.rail`'s baselines exactly as they were.
@MainActor
func recordingDetailScreen<Video: View>(
    state: RecordingDetailState,
    retryLive: (() -> Void)? = nil,
    startsWithTimelineExpanded: Bool = true,
    @ViewBuilder video: () -> Video
) -> some View {
    RecordingDetailScreen(
        state: state, retryLive: retryLive, startsWithTimelineExpanded: startsWithTimelineExpanded, video: video()
    )
}

struct RecordingDetailScreen<Video: View>: View {
    let state: RecordingDetailState
    let retryLive: (() -> Void)?
    let startsWithTimelineExpanded: Bool
    let video: Video

    #if os(iOS)
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    #endif

    var body: some View {
        NavigationStack {
            RecordingDetailLayout(
                state: state,
                actions: .inert,
                filmstrip: emptyFilmstrip(),
                retryLive: retryLive,
                startsWithTimelineExpanded: startsWithTimelineExpanded
            ) { video }
                .navigationTitle(state.cameraName)
                #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar(verticalSizeClass == .compact ? .hidden : .visible, for: .navigationBar)
                #endif
        }
    }
}

/// A store with nothing to load from — every filmstrip slot stays on its placeholder cell.
@MainActor
private func emptyFilmstrip() -> RecordingFilmstripStore {
    RecordingFilmstripStore(
        camera: CameraName("driveway"),
        previews: GetCameraPreviews(provider: FakeCameraPreviewProvider()),
        imageLoader: FakePreviewImageLoader()
    )
}

/// A playhead 33.4 hours into the two-day span — inside the rich fixture's busy stretch, with
/// markers on both sides of it so the jump buttons and the marker lane both have something to show.
func detailState(
    instant: Date = snapshotSpanStart.addingTimeInterval(33.4 * 3600),
    timeline: DayTimeline = richTimelineFixture(),
    zoom: TimelineZoom = .day,
    isPlaying: Bool = true,
    isMuted: Bool = false,
    speed: PlaybackSpeed = .oneX,
    slot: RecordingSlot = .footage,
    isLive: Bool = false,
    isPlayable: Bool = true,
    export: ExportEditorState? = nil,
    isPlayingSelection: Bool = false
) -> RecordingDetailState {
    RecordingDetailState(
        cameraName: "Driveway",
        instant: instant,
        readoutInstant: instant,
        span: TimeRange(start: snapshotSpanStart, end: snapshotNow),
        dayTimeline: timeline,
        zoom: zoom,
        isPlaying: isPlaying,
        isMuted: isMuted,
        speed: speed,
        slot: slot,
        isLive: isLive,
        isPlayable: isPlayable,
        export: export,
        isPlayingSelection: isPlayingSelection
    )
}
