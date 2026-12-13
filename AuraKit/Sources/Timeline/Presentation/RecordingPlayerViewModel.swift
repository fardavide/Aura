import AVFoundation
import Foundation
import Observation
import SwiftUI

import CamerasDomain
import CamerasEntities
import CommonPlayer
import ExportsDomain
import TimelineDomain

/// Full-resolution playback of one camera's recordings, opened from a tile at the instant it was
/// tapped. Unlike the scrub grid's low-res preview material this plays the recorded stream itself,
/// with the transport (play/pause, skip, speed) the Frigate web client offers.
///
/// Playback runs over one bounded window at a time — the server won't serve a whole day in a
/// single playlist — so the model swaps windows underneath the transport whenever a skip runs off
/// one end or the stream plays out. `RecordingTimeline` converts between the wall clock the
/// readout shows and the stream's own clock, which drift apart by exactly the footage that is
/// missing: the stream omits the gaps entirely.
///
/// **Skipping is in stream time, not wall-clock time.** Ten seconds back means ten seconds of
/// footage back, so a skip steps over a gap instead of stalling inside it — which is what a
/// viewer means by the button, and what the player can actually do.
@Observable
@MainActor
public final class RecordingPlayerViewModel {
    public enum StartMode {
        case automatic
        case cameraSwitch(isPlaying: Bool)
    }

    public enum Display {
        case loading
        case ready(AVPlayer)
        case live(AVPlayer)
        /// The hour holds no footage at all — the skips stay live so it can be left.
        case noFootage
        case failed
    }

    public let camera: Camera
    /// The Hour-zoom filmstrip's thumbnails — owned here so the strip survives zoom flips and
    /// re-layouts, handed to the layout beside `state`.
    public let filmstrip: RecordingFilmstripStore
    /// The same low-resolution preview path used by the main Timeline grid, shown while a drag
    /// owns the playhead so the hero follows without seeking the full-resolution recording.
    public let scrubPreview: PreviewTileViewModel
    public private(set) var display: Display = .loading
    public var isPlaying: Bool { livePlayback?.isPlaying ?? isRecordingPlaying }
    public private(set) var speed: PlaybackSpeed = .oneX
    /// The wall-clock instant under the playhead — what the readout shows, and what a window swap
    /// re-seeks to on the other side.
    public private(set) var instant: Date
    /// Whether the playhead sits over recorded footage. False inside a gap, where the stream shows
    /// the next recorded moment instead — worth saying rather than silently showing the wrong time.
    public private(set) var hasFootage = false
    /// The history the scrub track covers: `[start, now]`. The start is fixed for the screen's
    /// life; a refresh only extends the end to the present.
    public private(set) var span: TimeRange
    /// This camera's activity over `span` — the markers, motion and gaps the track draws.
    public private(set) var dayTimeline = DayTimeline(markers: [], motion: [], gaps: [])
    /// The density the track is drawn at.
    public private(set) var zoom: TimelineZoom = .hour
    public private(set) var isScrubbing = false
    private var liveReadoutInstant: Date?

    /// Everything the layout renders, as one value — the screen's chrome is a pure function of it,
    /// which is what lets every arrangement be screenshot-tested without a player.
    public var state: RecordingDetailState {
        RecordingDetailState(
            cameraName: camera.friendlyName ?? camera.name.value,
            instant: instant,
            readoutInstant: liveReadoutInstant ?? instant,
            span: span,
            dayTimeline: dayTimeline,
            zoom: zoom,
            isPlaying: isPlaying,
            isMuted: playbackMute.isMuted,
            speed: speed,
            slot: slot,
            isLive: followsLiveEdge,
            isPlayable: isPlayable,
            export: exportEditor,
            isPlayingSelection: isPlayingSelection
        )
    }

    /// The range editor, assembled from the mutable half (the selection and where the request has
    /// got to) and the screen's own live values. Keeping span, playhead, zoom and gaps out of
    /// stored state is what stops the editor drifting out of step with the track beneath it.
    private var exportEditor: ExportEditorState? {
        guard let exportSelection else { return nil }
        return ExportEditorState(
            selection: exportSelection,
            span: span,
            playhead: instant,
            zoom: zoom,
            gaps: dayTimeline.gaps,
            phase: exportPhase
        )
    }

    /// Whether there is anything to start or speed up. An hour holding no footage isn't playable,
    /// though the skips and the track stay live so it can be left.
    private var isPlayable: Bool {
        switch display {
        case .ready: true
        case .live: livePlayback?.state != .failed && livePlayback != nil
        case .loading, .noFootage, .failed: false
        }
    }

    /// What the video slot holds. While a drag owns the playhead the low-resolution preview is the
    /// picture, whatever the full-resolution stream is doing underneath it; otherwise the loaded
    /// stream decides — and a loaded hour with nothing recorded under the playhead is a gap, not a
    /// picture of the next recorded moment.
    private var slot: RecordingSlot {
        if isScrubbing {
            switch scrubPreview.display {
            case .clip, .recording, .frame: return .footage
            case .loading, .unavailable, .failed: break
            }
        }
        switch display {
        case .loading: return .loading
        case .ready:
            if hasFootage { return .footage }
            return followsLiveEdge ? .liveUnavailable : .noFootage
        case .live:
            guard let livePlayback else { return .loading }
            switch livePlayback.state {
            case .loading: return .loading
            case .playing, .paused: return .footage
            case .failed: return .liveStreamFailed
            }
        case .noFootage: return followsLiveEdge ? .liveUnavailable : .noFootage
        case .failed: return .failed
        }
    }

    /// The clip being cut, or `nil` outside export mode.
    private var exportSelection: ExportSelection?
    private var exportPhase: ExportEditorPhase = .editing
    /// Whether playback is fenced to the selection. Distinct from `isPlaying`, which stays the
    /// honest answer to whether the video is moving.
    public private(set) var isPlayingSelection = false
    @ObservationIgnored private var exportPollTask: Task<Void, Never>?

    private let preloader: RecordingWindowPreloader
    private let getDayTimeline: GetDayTimeline
    private let createExportUseCase: CreateExport
    private let getExport: GetExport
    private let liveSource: CameraStreamSource?
    private let now: @MainActor () -> Date
    private let startMode: StartMode
    /// The motion-strip resolution, pinned from the span at birth so every overlay window — and
    /// every refresh — comes back at the same bucket width.
    private let bucket: TimeInterval
    private var window: TimeRange
    private var timeline: RecordingTimeline
    /// The oldest instant overlays have been loaded back to. The window walk runs newest-first,
    /// so coverage is always the suffix `[overlaysLoadedBack, span.end]`; a walk an unreachable
    /// server cut short leaves this shy of the span start, and the next refresh resumes there.
    private var overlaysLoadedBack: Date
    /// How close to the live edge the playhead must be for a periodic refresh to fire — the same
    /// window the tab uses, so neither screen re-reads anything while history is browsed.
    private static let liveEdgeWindow: TimeInterval = 600
    /// How close to the span's end a deliberate move must land to count as "at the live edge".
    private static let liveEdgeTolerance: TimeInterval = 1
    /// How far inside the newest clip Live parks. Right on the boundary the half-open footage
    /// check would read "no footage" for the very frame being shown.
    private static let liveSettleBackoff: TimeInterval = 0.5
    /// Whether the playhead is parked at (or following) the newest recorded footage — what the
    /// Live chip and the hero badge read. Only a deliberate move away from the edge clears it;
    /// the player drifting a couple of seconds behind the wall clock must not read as history.
    private var followsLiveEdge: Bool
    /// Whether a track drag owns the playhead, and whether playback was running when it took it —
    /// the settle hands playback back, unless an explicit play/pause taken meanwhile wins.
    private var resumePlaybackOnSettle = false
    /// Stamps each grab of the track, so a settle that suspended on an hour fetch can tell a
    /// newer grab took the playhead while it was away — and yield to it.
    private var scrubGeneration = 0
    /// Stamps each window load so one that lands after a newer request — a second skip, or a seek
    /// the user made while it was in flight — is dropped instead of yanking the playhead back.
    private var loadGeneration = 0
    private var isRecordingPlaying = false
    private var isLiveOpeningPaused = false
    private var needsInitialLoadAfterHandoff = false
    @ObservationIgnored private var borrowsLivePreview = false
    private(set) var livePlayback: LivePlayerModel?
    @ObservationIgnored private weak var floatingLivePlayback: LivePlayerModel?
    @ObservationIgnored private var player: AVPlayer?
    @ObservationIgnored private let playbackMute: PlaybackMute
    @ObservationIgnored private var timeObserver: Any?
    @ObservationIgnored private var endObserver: (any NSObjectProtocol)?
    @ObservationIgnored private var speedLoad: Task<Void, Never>?

    public init(
        camera: Camera,
        recordings: GetCameraRecordings,
        getDayTimeline: GetDayTimeline,
        createExport: CreateExport,
        getExport: GetExport,
        filmstrip: RecordingFilmstripStore,
        scrubPreview: PreviewTileViewModel,
        liveSource: CameraStreamSource?,
        now: @escaping @MainActor () -> Date,
        startingAt instant: Date,
        days: Int,
        startMode: StartMode = .automatic,
        playbackMute: PlaybackMute = PlaybackMute()
    ) {
        self.camera = camera
        self.filmstrip = filmstrip
        self.scrubPreview = scrubPreview
        self.playbackMute = playbackMute
        preloader = RecordingWindowPreloader(camera: camera.name, recordings: recordings)
        self.getDayTimeline = getDayTimeline
        createExportUseCase = createExport
        self.getExport = getExport
        self.liveSource = liveSource
        self.now = now
        self.startMode = startMode
        self.instant = instant
        let present = now()
        let historyStart = present.addingTimeInterval(-Double(days) * 86_400)
        let start: Date
        switch startMode {
        case .automatic:
            followsLiveEdge = present.timeIntervalSince(instant) <= Self.liveEdgeTolerance
            start = historyStart
        case .cameraSwitch:
            followsLiveEdge = false
            // The old detail may already have been open when this new history span was set.
            start = min(historyStart, instant)
        }
        let initialSpan = TimeRange(start: start, end: present)
        span = initialSpan
        bucket = OverlayWindow.bucketDuration(for: initialSpan)
        overlaysLoadedBack = initialSpan.end
        let initial = RecordingWindow.containing(instant)
        window = initial
        timeline = RecordingTimeline(window: initial, segments: [])
    }

    isolated deinit {
        // The wall can already be displaying the borrowed player when this detail is released.
        detachPlayer(stoppingLivePlayback: !borrowsLivePreview)
        speedLoad?.cancel()
        exportPollTask?.cancel()
    }

    // MARK: - The export range editor

    /// Opens the editor on the track already on screen, seeded around the playhead, and snaps the
    /// axis to Minute — at Hour the seed is twelve points wide, so the editor would open onto a
    /// clip nobody could grab.
    public func beginExport() {
        guard let seed = ExportSelection.seeded(around: instant, within: span) else { return }
        exportSelection = seed
        exportPhase = .editing
        if !zoom.showsExportHandles || zoom == .hour { zoom = .minute }
    }

    /// Leaves with nothing created. Safe from any phase the user can still reach it from — and it
    /// is absent from the ones they cannot.
    public func cancelExport() {
        stopSelectionPlayback()
        exportPollTask?.cancel()
        exportPollTask = nil
        exportSelection = nil
        exportPhase = .editing
    }

    public func change(selection: ExportSelection) {
        // Editing a boundary while the selection is playing pauses it: the preview must not keep
        // running outside the range the user is now describing.
        stopSelectionPlayback()
        exportSelection = selection
        // Any move clears a rejection — the range the server refused no longer exists, so the
        // failure it reported no longer describes anything on screen.
        if case .failed = exportPhase { exportPhase = .editing }
    }

    public func resetSelectionToPlayhead() {
        guard let seed = ExportSelection.seeded(around: instant, within: span) else { return }
        change(selection: seed)
    }

    /// Seeks to the clip's start and plays, fenced by `fenceSelectionPlayback`.
    public func playSelection() async {
        guard let exportSelection else { return }
        if isPlayingSelection {
            stopSelectionPlayback()
            return
        }
        await seek(to: exportSelection.start)
        isPlayingSelection = true
        setPlaying(true)
    }

    public func createExport() async {
        guard let exportSelection else { return }
        stopSelectionPlayback()
        exportPhase = .creating
        do {
            let id = try await createExportUseCase.execute(
                camera: camera.name, from: exportSelection.start, to: exportSelection.end
            )
            exportPhase = .processing(id)
            followExport(id: id)
        } catch {
            exportPhase = .failed(error)
        }
    }

    /// Polls until the server says the cut has finished. `in_progress` is the server's own answer;
    /// readiness is never inferred from how long this has been running.
    private func followExport(id: ExportId) {
        exportPollTask?.cancel()
        exportPollTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                guard !Task.isCancelled, let self else { return }
                guard let export = try? await getExport.execute(id: id) else { continue }
                guard !Task.isCancelled else { return }
                if export.isReady {
                    exportPhase = .ready(export)
                    exportPollTask = nil
                    return
                }
            }
        }
    }

    /// The finished clip is dismissed and the panel returns to ordinary playback.
    public func finishExport() {
        cancelExport()
    }

    private func stopSelectionPlayback() {
        guard isPlayingSelection else { return }
        isPlayingSelection = false
        setPlaying(false)
    }

    package func prepareLivePreview(_ preview: LivePlayerModel?, isPaused: Bool = false) {
        guard case .loading = display, followsLiveEdge else { return }
        isLiveOpeningPaused = isPaused
        guard let liveSource else { return }
        needsInitialLoadAfterHandoff = true
        if let preview, preview.useStartedPlayback(url: liveSource.url, headers: liveSource.headers, mute: playbackMute) {
            if isPaused && preview.isPlaying { preview.togglePlayPause() }
            borrowsLivePreview = true
            presentLivePlayback(preview)
        } else {
            isRecordingPlaying = !isPaused
            showLive(liveSource)
        }
    }

    /// Loads on first appearance only, so returning to the screen doesn't restart the recording.
    public func loadIfNeeded() async {
        guard !Task.isCancelled else { return }
        if case .live = display {
            livePlayback?.start()
            guard needsInitialLoadAfterHandoff else { return }
        } else {
            guard case .loading = display else { return }
        }
        needsInitialLoadAfterHandoff = false
        let target: SeekTarget
        switch startMode {
        case .automatic:
            isRecordingPlaying = !isLiveOpeningPaused
            target = followsLiveEdge && liveSource == nil ? .liveRecordingEdge(instant) : .instant(instant)
        case .cameraSwitch(let isPlaying):
            isRecordingPlaying = isPlaying
            target = .cameraSwitch(instant)
        }
        if followsLiveEdge, let liveSource, livePlayback == nil {
            showLive(liveSource)
        }
        async let overlays = loadOverlays(in: span)
        async let preview: Void = scrubPreview.prepare(range: span, at: instant)
        await load(window: window, seeking: target)
        _ = await overlays
        _ = await preview
    }

    public func stopLivePlayback() {
        livePlayback?.stop()
    }

    func stopPlaybackForCameraSwitch() {
        loadGeneration += 1
        speedLoad?.cancel()
        detachPlayer()
        isRecordingPlaying = false
    }

    public func handleScenePhase(_ phase: ScenePhase) {
        livePlayback?.handleScenePhase(phase)
    }

    /// Extends the span to the present and re-reads **only the stretch since the last read**,
    /// merged in place without disturbing the playhead — history doesn't change, and re-reading
    /// seven days of it every tick is what buried the server. A walk an unreachable server cut
    /// short earlier is resumed too; a refresh the server fails outright changes nothing and is
    /// retried on the next tick.
    public func refreshOverlays() async {
        let present = now()
        let refreshedLivePlayback = livePlayback
        let delta = OverlayWindow.refresh(previousEnd: span.end, now: present, bucket: bucket)
        guard await loadOverlays(in: delta) > 0 else { return }
        if overlaysLoadedBack > span.start {
            await loadOverlays(in: TimeRange(start: span.start, end: overlaysLoadedBack))
        }
        span = TimeRange(start: span.start, end: present)
        // The user can scrub away or change playback while the overlays are being fetched.
        if let refreshedLivePlayback, livePlayback === refreshedLivePlayback, followsLiveEdge {
            instant = present
        }
        await scrubPreview.followLiveEdge(to: span, at: instant)
    }

    /// Keeps the track current while the screen is visible — but only while the playhead sits
    /// near the live edge: browsing history re-reads nothing, because history doesn't change.
    /// The owning `.task` cancels this loop when the view disappears.
    public func autoRefresh(every interval: Duration = .seconds(30)) async {
        while !Task.isCancelled {
            try? await Task.sleep(for: interval)
            guard shouldRefreshNow else { continue }
            await refreshOverlays()
        }
    }

    func followLiveReadout() async {
        while !Task.isCancelled {
            updateLiveReadout()
            try? await Task.sleep(for: .seconds(1))
        }
    }

    func updateLiveReadout() {
        guard livePlayback?.isPlaying == true, !isScrubbing else { return }
        liveReadoutInstant = now()
    }

    /// Whether a periodic tick should fire: only when the playhead is at (or within ten minutes
    /// of) the live edge — the tab's gate, mirrored.
    var shouldRefreshNow: Bool {
        instant >= span.end.addingTimeInterval(-Self.liveEdgeWindow)
    }

    public func togglePlayPause() {
        // An explicit play or pause is newer intent than a drag's pending resume.
        resumePlaybackOnSettle = false
        setPlaying(!isPlaying)
    }

    public func toggleMute() {
        playbackMute.toggle()
    }

    public func select(_ speed: PlaybackSpeed) {
        let previousMode = self.speed.recordingMode
        self.speed = speed
        guard livePlayback == nil else { return }
        if previousMode != speed.recordingMode {
            loadGeneration += 1
            speedLoad?.cancel()
            detachPlayer()
            display = .loading
            let target = instant
            speedLoad = Task { [weak self] in
                guard let self, !Task.isCancelled else { return }
                await self.load(
                    window: RecordingWindow.containing(target, mode: speed.recordingMode),
                    seeking: .instant(target)
                )
            }
            return
        }
        guard isPlaying else { return }
        player?.rate = speed.rate
    }

    public func select(_ zoom: TimelineZoom) {
        self.zoom = zoom
    }

    /// Moves the playhead by `seconds` **of footage**. Running off the end of the window continues
    /// into the neighbouring hour; running off the newest footage does nothing, because there is
    /// nothing recorded past it yet.
    public func skip(by seconds: TimeInterval) async {
        // A seek is a newer intent than any load still in flight — let it win.
        speedLoad?.cancel()
        loadGeneration += 1
        let origin = instant
        let target = timeline.playerTime(at: instant) + seconds
        if target < 0 {
            while !Task.isCancelled {
                let mode = speed.recordingMode
                let previous = RecordingWindow.containing(window.start.addingTimeInterval(-1), mode: mode)
                guard previous.end > span.start else {
                    setPlaying(false)
                    break
                }
                guard await load(window: previous, seeking: .latestFootage, stopWhenEmpty: mode == .standard) else { break }
                if mode == .fastForward, case .noFootage = display { continue }
                break
            }
        } else if target > timeline.playableDuration {
            await loadFollowingWindow()
        } else {
            if case .live = display {
                followsLiveEdge = false
                await load(window: window, seeking: .instant(timeline.instant(atPlayerTime: target)))
            } else if case .loading = display {
                let instant = timeline.instant(atPlayerTime: target)
                await load(window: RecordingWindow.containing(instant, mode: speed.recordingMode), seeking: .instant(instant))
            } else {
                seek(toPlayerTime: target)
            }
        }
        // Only a move that happened can demote the playhead to history — a forward skip with
        // nothing newer recorded is a no-op and must leave a live playhead live.
        guard instant != origin else { return }
        followsLiveEdge = span.end.timeIntervalSince(instant) <= Self.liveEdgeTolerance
    }

    /// Moves the playhead to a wall-clock instant, loading the hour holding it when that is not the
    /// hour already on screen. Every deliberate move — a settled drag, a marker jump, a day step,
    /// Live — funnels through here.
    ///
    /// The **readout keeps the instant asked for**, even inside a gap where the stream can only
    /// show the next recorded moment: reading the position back off the player would collapse the
    /// gap away and quietly report the wrong time.
    public func seek(to target: Date) async {
        speedLoad?.cancel()
        // Every seek, including Live, supersedes media still being prepared for older intent.
        loadGeneration += 1
        let clamped = span.clamp(target)
        followsLiveEdge = span.end.timeIntervalSince(clamped) <= Self.liveEdgeTolerance
        if followsLiveEdge, let liveSource {
            instant = span.end
            speed = .oneX
            showLive(liveSource)
            return
        }
        defer { settleOnNewestRecording() }
        let needsReload = switch display {
        case .live, .loading: true
        case .noFootage, .failed: followsLiveEdge
        case .ready: false
        }
        if needsReload || !window.contains(clamped) {
            await load(window: RecordingWindow.containing(clamped, mode: speed.recordingMode), seeking: .instant(clamped))
            return
        }
        apply(instant: clamped)
        guard timeline.playableDuration > 0 else { return }
        movePlayer(toPlayerTime: timeline.playerTime(at: clamped), exact: true)
    }

    /// Hands the playhead to a drag on the track — the transport would otherwise be driving the
    /// same instant the finger is. Playback the user was watching resumes when the drag settles;
    /// a chained grab (catching a fling mid-flight) keeps the original intent.
    public func beginScrub() {
        if !isScrubbing {
            isScrubbing = true
            resumePlaybackOnSettle = isPlaying
        }
        scrubGeneration += 1
        // Over loaded content a grab is also newer intent than any window load still in flight —
        // the drag owns the playhead, so a landing load must not yank it. (The very first load
        // stays: discarding it would strand the spinner.)
        switch display {
        case .ready, .live, .noFootage, .failed: loadGeneration += 1
        case .loading: break
        }
        if livePlayback != nil {
            detachPlayer()
            isRecordingPlaying = false
        } else {
            setPlaying(false)
        }
        scrubPreview.scrub(to: instant)
    }

    /// Follows the finger through the low-resolution preview material. The full-resolution stream
    /// is left alone until release; leaving its hour would otherwise fetch a playlist per frame.
    public func scrub(to target: Date) {
        let clamped = span.clamp(target)
        instant = clamped
        followsLiveEdge = span.end.timeIntervalSince(clamped) <= Self.liveEdgeTolerance
        scrubPreview.scrub(to: clamped)
        guard window.contains(clamped) else { return }
        hasFootage = timeline.hasFootage(at: clamped)
    }

    /// Settles the drag on its final instant, swapping windows if it ran into another hour, and
    /// hands playback back if the drag was what paused it. The settle can suspend on that swap's
    /// fetch — a newer grab taken meanwhile owns the playhead, so this one yields to it and the
    /// resume intent survives to the settle that is actually last.
    public func endScrub() async {
        let generation = scrubGeneration
        if followsLiveEdge {
            await goLive()
        } else {
            await seek(to: instant)
        }
        guard generation == scrubGeneration else { return }
        isScrubbing = false
        settleOnNewestRecording()
        guard resumePlaybackOnSettle else { return }
        resumePlaybackOnSettle = false
        if isPlayable { setPlaying(true) }
    }

    /// Jumps to the start of the next activity marker. Does nothing past the last one.
    public func jumpToNextMarker() async {
        guard let marker = MarkerNavigator.marker(after: instant, in: dayTimeline.markers) else { return }
        await seek(to: marker.start)
    }

    public func jumpToPreviousMarker() async {
        guard let marker = MarkerNavigator.marker(before: instant, in: dayTimeline.markers) else { return }
        await seek(to: marker.start)
    }

    /// Steps the playhead a whole day, clamped to the loaded history — the day stepper walks the
    /// span rather than falling off either end of it.
    public func stepDay(by days: Int) async {
        await seek(to: instant.addingTimeInterval(Double(days) * 86_400))
    }

    public func goLive() async {
        guard liveSource == nil else {
            await seek(to: span.end)
            return
        }
        let liveSlot = slot
        if followsLiveEdge, liveSlot == .liveUnavailable || liveSlot == .failed {
            display = .loading
        }
        speedLoad?.cancel()
        speed = .oneX
        followsLiveEdge = true
        let edge = span.end
        await load(window: RecordingWindow.containing(edge), seeking: .liveRecordingEdge(edge))
    }

    private func settleOnNewestRecording() {
        // The wall clock runs ahead of the newest recorded frame — segments land seconds late —
        // so the edge itself usually has no footage. Park a hair inside the newest clip instead,
        // where the readout, the footage check and the shown frame agree.
        guard followsLiveEdge, !isScrubbing, case .ready = display,
              !timeline.hasFootage(at: instant), timeline.playableDuration > 0 else { return }
        apply(instant: timeline.instant(atPlayerTime: newestRecordedPlayerTime))
        movePlayer(toPlayerTime: newestRecordedPlayerTime, exact: true)
    }

    /// The stream played out. Continues into the next hour when there is one. Otherwise playback
    /// has caught up with the newest recorded footage — and the in-progress hour keeps growing
    /// behind the loaded copy, so it is refetched once. When there is nothing new to play, hand
    /// off to the live stream if available, or hold the last recorded frame.
    func advanceToNextWindow() async {
        if await loadFollowingWindow(settleIfNewestWindowIsEmpty: true) { return }
        let playableBeforeRefetch = timeline.playableDuration
        // A user action taken while the refetch was in flight is newer intent — a superseded or
        // failed refetch must neither re-mark the playhead live nor pause what they resumed.
        guard await load(window: window, seeking: .instant(instant), stopWhenEmpty: liveSource == nil) else { return }
        guard timeline.playableDuration <= playableBeforeRefetch else {
            followsLiveEdge = liveSource == nil
            return
        }
        settleAtLiveEdge()
    }

    private func settleAtLiveEdge() {
        followsLiveEdge = true
        if let liveSource, isPlaying, exportSelection == nil {
            instant = span.end
            speed = .oneX
            showLive(liveSource)
        } else {
            setPlaying(false)
            settleOnNewestRecording()
        }
    }

    func playbackTimeChanged(to playerTime: TimeInterval, from sourcePlayer: AVPlayer) {
        guard player === sourcePlayer, isPlaying, playerTime.isFinite else { return }
        if speed.recordingMode == .fastForward,
           timeline.playableDuration - playerTime <= Double(speed.rate) * 5 {
            let next = RecordingWindow.containing(window.end, mode: .fastForward)
            if next.end <= now() { preloader.prepare(window: next) }
        }
        // The exhausted item's end is outside its footage. Keep its last frame until the
        // following window lands instead of presenting that loading interval as a gap.
        if playerTime >= timeline.playableDuration, !isPlayingSelection { return }
        apply(instant: timeline.instant(atPlayerTime: playerTime))
    }

    /// Loads the hour after the current one. Answers `false` without touching anything when that
    /// hour hasn't happened yet, which is how the live edge is recognised.
    @discardableResult
    private func loadFollowingWindow(settleIfNewestWindowIsEmpty: Bool = false) async -> Bool {
        while !Task.isCancelled {
            let mode = speed.recordingMode
            let next = RecordingWindow.containing(window.end, mode: mode)
            guard next.start < now() else { return false }
            guard await load(
                window: next, seeking: .instant(next.start), stopWhenEmpty: mode == .standard,
                settleIfNewestWindowIsEmpty: settleIfNewestWindowIsEmpty
            ) else { return true }
            if mode == .fastForward, window == next, case .noFootage = display { continue }
            return true
        }
        return true
    }

    /// Answers whether the window was applied — `false` for a superseded or failed load, so a
    /// caller with follow-up state changes (the live-hour catch-up) knows to drop them too.
    @discardableResult
    private func load(
        window requestedWindow: TimeRange,
        seeking target: SeekTarget,
        stopWhenEmpty: Bool = true,
        settleIfNewestWindowIsEmpty: Bool = false
    ) async -> Bool {
        guard !Task.isCancelled else { return false }
        loadGeneration += 1
        let generation = loadGeneration
        let prepared: PreparedRecordingWindow
        do {
            let mode = speed.recordingMode
            let current = try await preloader.load(window: requestedWindow, mode: mode)
            if case .liveRecordingEdge = target,
               current.recording.timeline.playableDuration == 0,
               requestedWindow.start > span.start,
               followsLiveEdge, generation == loadGeneration, !Task.isCancelled {
                // An in-progress hour can be empty for a few seconds. Check its predecessor
                // before replacing the video with the unavailable message.
                let precedingWindow = RecordingWindow.containing(requestedWindow.start.addingTimeInterval(-1), mode: mode)
                let preceding = try await preloader.load(window: precedingWindow, mode: mode)
                prepared = preceding.recording.timeline.playableDuration > 0 ? preceding : current
            } else {
                prepared = current
            }
        } catch {
            // A torn-down fetch (the screen was left) is not a server failure — leave the state
            // for whatever replaces it rather than flashing an error on the way out.
            if Task.isCancelled || generation != loadGeneration { return false }
            if case .live = display, followsLiveEdge { return false }
            // Tear the old player down first: the error screen hides the transport, so a player
            // left running would keep streaming — and keep moving the playhead — unstoppably.
            detachPlayer()
            display = .failed
            isRecordingPlaying = false
            return false
        }
        guard generation == loadGeneration, !Task.isCancelled else { return false }
        let playback = prepared.recording
        let newWindow = playback.timeline.window
        // The live hour's catch-up refetch found nothing new: the player is already parked on the
        // newest frame, and rebuilding it would only blank the picture for the same frames.
        if newWindow == window, playback.timeline == timeline, case .ready = display {
            if case .liveRecordingEdge = target, !isScrubbing {
                let resolved = resolve(target)
                apply(instant: resolved)
                movePlayer(toPlayerTime: timeline.playerTime(at: resolved), exact: true)
                setPlaying(isPlaying)
            }
            return true
        }
        if case .live = display, followsLiveEdge {
            window = newWindow
            timeline = playback.timeline
            return true
        }
        guard playback.timeline.playableDuration > 0 else {
            if settleIfNewestWindowIsEmpty, newWindow.contains(now()) {
                settleAtLiveEdge()
                return true
            }
            window = newWindow
            timeline = playback.timeline
            detachPlayer()
            apply(instant: isScrubbing ? instant : resolve(target))
            display = .noFootage
            if stopWhenEmpty { isRecordingPlaying = false }
            return true
        }
        let player: AVPlayer
        do {
            switch prepared {
            case .playable(_, let ready): player = ready
            case .empty, .unprepared: player = try await makeRecordingPlayer(source: playback.source)
            }
        } catch {
            guard generation == loadGeneration, !Task.isCancelled else { return false }
            detachPlayer()
            display = .failed
            isRecordingPlaying = false
            return false
        }
        guard generation == loadGeneration, !Task.isCancelled else { return false }
        window = newWindow
        timeline = playback.timeline
        detachPlayer()
        attach(player, playing: newWindow)
        display = .ready(player)
        // The initial or speed-change load can finish under a drag. Keep the finger's latest
        // instant while making the loaded media available for the eventual settle.
        let resolved = isScrubbing ? instant : resolve(target)
        apply(instant: resolved)
        movePlayer(toPlayerTime: timeline.playerTime(at: resolved), exact: true)
        // A camera switch into a gap parks there. Starting the stream would immediately move
        // the clock to the next recorded instant.
        if case .cameraSwitch = target, !hasFootage {
            setPlaying(false)
        } else {
            // A play/pause taken while the fetch was in flight is newer intent.
            setPlaying(isPlaying)
        }
        return true
    }

    private func resolve(_ target: SeekTarget) -> Date {
        switch target {
        case .instant(let instant), .cameraSwitch(let instant): instant
        case .latestFootage: timeline.instant(atPlayerTime: timeline.playableDuration)
        case .liveRecordingEdge(let instant):
            if timeline.playableDuration == 0 || timeline.hasFootage(at: instant) {
                instant
            } else {
                timeline.instant(atPlayerTime: newestRecordedPlayerTime)
            }
        }
    }

    private var newestRecordedPlayerTime: TimeInterval {
        max(0, timeline.playableDuration - Self.liveSettleBackoff)
    }

    /// Streams this camera's overlay windows into the track, newest first, and answers how many
    /// landed — zero means the server failed the very first window. Best-effort throughout: a
    /// short walk leaves the track short rather than failing the screen — the recording itself is
    /// what this screen is for, and it loads independently.
    @discardableResult
    private func loadOverlays(in range: TimeRange) async -> Int {
        var applied = 0
        for await slice in getDayTimeline.execute(for: .camera(camera.name), in: range, bucket: bucket) {
            dayTimeline = dayTimeline.replacing(slice)
            overlaysLoadedBack = min(overlaysLoadedBack, slice.window.start)
            applied += 1
        }
        return applied
    }

    private func seek(toPlayerTime playerTime: TimeInterval) {
        let clamped = min(max(playerTime, 0), timeline.playableDuration)
        apply(instant: timeline.instant(atPlayerTime: clamped))
        movePlayer(toPlayerTime: clamped, exact: true)
    }

    /// Moves the stream alone, leaving the readout to the caller.
    ///
    /// An **exact** seek is what a settled position needs: a tolerant one lands on a keyframe
    /// seconds away, and the readout would then disagree with the instant that was asked for. A
    /// drag passes `exact: false` — it issues a seek per frame, and keyframe-accurate is both
    /// enough and far cheaper.
    private func movePlayer(toPlayerTime playerTime: TimeInterval, exact: Bool) {
        let tolerance = exact ? CMTime.zero : CMTime(seconds: 0.5, preferredTimescale: 600)
        player?.seek(
            to: CMTime(seconds: min(max(playerTime, 0), timeline.playableDuration), preferredTimescale: 600),
            toleranceBefore: tolerance,
            toleranceAfter: tolerance
        )
    }

    private func apply(instant: Date) {
        self.instant = instant
        hasFootage = timeline.hasFootage(at: instant)
        fenceSelectionPlayback()
    }

    /// Selection playback stops at the trailing boundary and returns to the leading one — once,
    /// not on a loop. Looping is the obvious thing to want while trimming, but a loop with no
    /// visible loop control is a state the user can neither see nor deliberately stop.
    private func fenceSelectionPlayback() {
        guard isPlayingSelection, let exportSelection, instant >= exportSelection.end else { return }
        isPlayingSelection = false
        setPlaying(false)
        Task { await seek(to: exportSelection.start) }
    }

    /// Drives the rate rather than `play()`/`pause()` so resuming picks the chosen speed back up
    /// in one step instead of briefly running at 1×.
    private func setPlaying(_ playing: Bool) {
        if let livePlayback {
            guard livePlayback.isPlaying != playing else { return }
            livePlayback.togglePlayPause()
            return
        }
        isRecordingPlaying = playing
        player?.rate = playing ? speed.rate : 0
    }

    private func showLive(_ source: CameraStreamSource) {
        if let livePlayback {
            if livePlayback.state == .failed { livePlayback.retry() }
            return
        }
        let shouldPlay = isPlaying
        detachPlayer()
        let livePlayback: LivePlayerModel
        if let floatingLivePlayback, floatingLivePlayback.isPictureInPictureInProgress {
            livePlayback = floatingLivePlayback
            livePlayback.start()
        } else {
            livePlayback = LivePlayerModel(url: source.url, headers: source.headers, playbackMute: playbackMute)
            livePlayback.start()
            if !shouldPlay { livePlayback.togglePlayPause() }
        }
        floatingLivePlayback = nil
        presentLivePlayback(livePlayback)
    }

    private func presentLivePlayback(_ livePlayback: LivePlayerModel) {
        self.livePlayback = livePlayback
        display = .live(livePlayback.player)
        hasFootage = true
        updateLiveReadout()
    }

    private func attach(_ player: AVPlayer, playing playedWindow: TimeRange) {
        playbackMute.attach(player)
        self.player = player
        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.25, preferredTimescale: 600),
            queue: .main
        ) { [weak self, weak player] time in
            MainActor.assumeIsolated {
                // Only while running: paused, the playhead belongs to whoever positioned it, and
                // the observer's post-seek tick would otherwise collapse a gap-side instant onto
                // the footage the stream actually resumes at.
                guard let player else { return }
                self?.playbackTimeChanged(to: time.seconds, from: player)
            }
        }
        endObserver = NotificationCenter.default.addObserver(
            forName: AVPlayerItem.didPlayToEndTimeNotification,
            object: player.currentItem,
            queue: .main
        ) { [weak self, weak player] _ in
            Task { @MainActor in
                // An already queued notification may outlive its window or the entire camera.
                guard let self, let player, self.player === player, self.window == playedWindow else { return }
                await self.advanceToNextWindow()
            }
        }
    }

    private func detachPlayer(stoppingLivePlayback: Bool = true) {
        preloader.cancel()
        if stoppingLivePlayback, let livePlayback {
            isRecordingPlaying = livePlayback.isPlaying
            if livePlayback.isPictureInPictureInProgress {
                floatingLivePlayback = livePlayback
            }
            livePlayback.stop()
        }
        borrowsLivePreview = false
        livePlayback = nil
        liveReadoutInstant = nil
        if let player, let timeObserver {
            player.removeTimeObserver(timeObserver)
        }
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
        }
        timeObserver = nil
        endObserver = nil
        player?.rate = 0
        player = nil
    }
}

/// Where a freshly loaded window should open. `latestFootage` can't be named as an instant by the
/// caller — it is only known once that window's footage has been fetched.
private enum SeekTarget {
    case instant(Date)
    case cameraSwitch(Date)
    case latestFootage
    case liveRecordingEdge(Date)
}
