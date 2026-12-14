import AVFoundation
import Foundation
import Observation
import Testing

import CamerasDomain
import CamerasEntities
import ExportsDomain
import TestDoubles
import TimelineDomain
@testable import CommonPlayer
@testable import TimelinePresentation

struct PlaybackSpeedTests {

    @Test func `given a speed then its rate is the numeric multiplier`() {
        #expect(PlaybackSpeed.fourX.rate == 4)
    }

    @Test func `given the speeds then they read as multipliers in ascending order`() {
        #expect(PlaybackSpeed.allCases.map(\.title) == ["1×", "2×", "4×", "8×"])
    }

    @Test func `when stepping through the ladder then it climbs and wraps back to the slowest`() {
        #expect(PlaybackSpeed.allCases.map(\.next) == [.twoX, .fourX, .eightX, .oneX])
    }
}

@MainActor
struct RecordingPlayerViewModelTests {

    // MARK: - Loading

    @Test func `given a replaced recording player when its queued time callback arrives then the current playhead stays put`() async throws {
        // given
        let recordings = FakeCameraRecordingsRepository(.success(fullHour(from: 3600)))
        let sut = makeViewModel(repository: recordings, startingAt: at(5000))
        await sut.loadIfNeeded()
        guard case let .ready(previousPlayer) = sut.display else {
            Issue.record("Expected the initial recording player")
            return
        }
        recordings.result = .success(fullHour(from: 7200))
        await sut.seek(to: at(7300))
        try #require(sut.instant == at(7300))

        // when
        sut.playbackTimeChanged(to: 25, from: previousPlayer)

        // then
        #expect(sut.instant == at(7300))
    }

    @Test func `given footage when loading then it plays the window's stream`() async {
        // given
        let sut = makeViewModel(segments: fullHour(from: 3600))

        // when
        await sut.loadIfNeeded()

        // then
        #expect(isReady(sut.display))
        #expect(sut.isPlaying)
        #expect(sut.hasFootage)
    }

    @Test func `given a mid-hour instant when loading then the fetched window starts on the hour`() async {
        // given
        let repository = FakeCameraRecordingsRepository(.success(fullHour(from: 3600)))
        let sut = makeViewModel(repository: repository)

        // when
        await sut.loadIfNeeded()

        // then
        #expect(repository.lastWindow == TimeRange(start: at(3600), end: at(7200)))
    }

    @Test func `given an already loaded player when loading again then it does not refetch`() async {
        // given
        let repository = FakeCameraRecordingsRepository(.success(fullHour(from: 3600)))
        let sut = makeViewModel(repository: repository)
        await sut.loadIfNeeded()

        // when
        await sut.loadIfNeeded()

        // then
        #expect(repository.fetchCount == 1)
    }

    @Test func `given a window with no footage when loading then it reports none`() async {
        // given
        let sut = makeViewModel(segments: [])

        // when
        await sut.loadIfNeeded()

        // then
        #expect(isNoFootage(sut.display))
        #expect(!sut.isPlaying)
    }

    @Test func `given a live stream when loading at the live edge then it plays live`() async {
        // given
        let source = CameraStreamSource(
            url: URL(fileURLWithPath: "/unused-live-stream.m3u8"),
            headers: ["Authorization": "token"]
        )
        let sut = makeViewModel(segments: [], startingAt: now, liveSource: source)

        // when
        await sut.loadIfNeeded()

        // then
        #expect(isLive(sut.display))
        #expect(sut.hasFootage)
    }

    @Test func `given a started preview when loading at the live edge then detail keeps its player item`() async throws {
        // given
        let fixture = try #require(Bundle.module.url(forResource: "recording", withExtension: "mp4", subdirectory: "Fixtures"))
        let source = CameraStreamSource(url: fixture, headers: ["Authorization": "token"])
        let sut = makeViewModel(segments: [], startingAt: now, liveSource: source)
        let preview = LivePlayerModel(url: source.url, headers: source.headers)
        preview.start()
        defer { preview.stop() }
        let previewPlayer = preview.player
        let previewItem = try #require(previewPlayer.currentItem)

        // when
        sut.prepareLivePreview(preview)
        await sut.loadIfNeeded()

        // then
        guard case let .live(player) = sut.display else {
            Issue.record("Expected the live player")
            return
        }
        #expect(player === previewPlayer)
        #expect(player.currentItem === previewItem)
    }

    @Test func `given an opening still when seeking to history and returning to live then the new stream has no still`() async throws {
        // given
        let fixture = try #require(Bundle.module.url(forResource: "recording", withExtension: "mp4", subdirectory: "Fixtures"))
        let source = CameraStreamSource(url: fixture, headers: [:])
        let sut = makeViewModel(segments: fullHour(from: 3600), startingAt: now, liveSource: source)
        sut.prepareLivePreview(nil)
        let opening = try #require(sut.livePlayback)
        let still = try #require(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jf2sAAAAASUVORK5CYII="))
        opening.beginVideoNavigation(still: still, from: LivePreviewAnchor(), cornerRadius: 0, reduceMotion: true)
        try #require(opening.openingStill != nil)

        // when
        await sut.seek(to: at(5000))
        await sut.goLive()

        // then
        let returned = try #require(sut.livePlayback)
        #expect(returned !== opening)
        #expect(returned.openingStill == nil)
    }

    @Test func `given a layer displaying video when it is replaced then the consumed opening still cannot return`() async throws {
        // given
        let fixture = try #require(Bundle.module.url(forResource: "recording", withExtension: "mp4", subdirectory: "Fixtures"))
        let playback = LivePlayerModel(url: fixture, headers: [:])
        playback.start()
        defer { playback.stop() }
        let still = try #require(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jf2sAAAAASUVORK5CYII="))
        playback.beginVideoNavigation(still: still, from: LivePreviewAnchor(), cornerRadius: 0, reduceMotion: true)
        let readyLayer = try await readyVideoLayer(for: playback)
        playback.observeFrames(in: readyLayer)
        try await waitForVideoLayerCondition { playback.hasReadyFrame }
        try #require(playback.openingStill == nil)

        // when
        let replacement = AVPlayerLayer()
        playback.observeFrames(in: replacement)
        try await waitForVideoLayerCondition { !playback.hasReadyFrame }

        // then
        #expect(playback.openingStill == nil)
    }

    @Test func `given a replacement layer with a frame when the previous layer calls back then it cannot consume the still`() async throws {
        // given
        let fixture = try #require(Bundle.module.url(forResource: "recording", withExtension: "mp4", subdirectory: "Fixtures"))
        let playback = LivePlayerModel(url: fixture, headers: [:])
        playback.start()
        defer { playback.stop() }
        let still = try #require(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jf2sAAAAASUVORK5CYII="))
        playback.beginVideoNavigation(still: still, from: LivePreviewAnchor(), cornerRadius: 0, reduceMotion: true)
        let previous = AVPlayerLayer()
        playback.observeFrames(in: previous)
        let replacement = try await readyVideoLayer(for: playback)
        playback.observeFrames(in: replacement)

        // when
        playback.refreshFrameReadiness(from: ObjectIdentifier(previous))

        // then
        #expect(!playback.hasReadyFrame)
        #expect(playback.openingStill != nil)
    }

    private func readyVideoLayer(for playback: LivePlayerModel) async throws -> AVPlayerLayer {
        #if os(iOS)
        // The iOS package runner has no visible video host for a decoded first frame.
        FakeReadyPlayerLayer()
        #else
        let layer = AVPlayerLayer(player: playback.player)
        try await waitForVideoLayerCondition { layer.isReadyForDisplay }
        return layer
        #endif
    }

    private func waitForVideoLayerCondition(_ condition: () -> Bool) async throws {
        let clock = ContinuousClock()
        let deadline = clock.now + .seconds(5)
        while !condition() && clock.now < deadline {
            try await clock.sleep(for: .milliseconds(10))
        }
        try #require(condition())
    }

    @Test func `given a paused wall with a playing preview when opening at live then detail pauses the same item`() async throws {
        // given
        let fixture = try #require(Bundle.module.url(forResource: "recording", withExtension: "mp4", subdirectory: "Fixtures"))
        let source = CameraStreamSource(url: fixture, headers: [:])
        let sut = makeViewModel(segments: [], startingAt: now, liveSource: source)
        let preview = LivePlayerModel(url: source.url, headers: source.headers)
        preview.start()
        defer { preview.stop() }
        let previewItem = try #require(preview.player.currentItem)
        try #require(preview.isPlaying)

        // when
        sut.prepareLivePreview(preview, isPaused: true)
        let isPlayingBeforeLoad = sut.isPlaying
        await sut.loadIfNeeded()

        // then
        guard case let .live(player) = sut.display else {
            Issue.record("Expected the borrowed live player")
            return
        }
        #expect(player.currentItem === previewItem)
        #expect(!isPlayingBeforeLoad)
        #expect(!sut.isPlaying)
        #expect(player.rate == 0)
    }

    @Test func `given a started preview when preparing live detail then its player is exposed before any recordings request`() throws {
        // given
        let fixture = try #require(Bundle.module.url(forResource: "recording", withExtension: "mp4", subdirectory: "Fixtures"))
        let source = CameraStreamSource(url: fixture, headers: ["Authorization": "token"])
        let recordings = FakeCameraRecordingsRepository(.success([]))
        let sut = makeViewModel(repository: recordings, startingAt: now, liveSource: source)
        let preview = LivePlayerModel(url: source.url, headers: source.headers)
        preview.start()
        defer { preview.stop() }

        // when
        sut.prepareLivePreview(preview)

        // then
        #expect(recordings.fetchCount == 0)
        guard case let .live(player) = sut.display else {
            Issue.record("Expected live playback before loading recording metadata")
            return
        }
        #expect(player === preview.player)
    }

    @Test func `given a borrowed live preview when detail is released then the preview keeps its player item`() throws {
        // given
        let fixture = try #require(Bundle.module.url(forResource: "recording", withExtension: "mp4", subdirectory: "Fixtures"))
        let source = CameraStreamSource(url: fixture, headers: [:])
        let preview = LivePlayerModel(url: source.url, headers: source.headers)
        preview.start()
        defer { preview.stop() }
        let item = try #require(preview.player.currentItem)
        var detail: RecordingPlayerViewModel? = makeViewModel(segments: [], startingAt: now, liveSource: source)
        detail?.prepareLivePreview(preview)
        #expect(detail?.livePlayback === preview)

        // when
        detail = nil

        // then
        #expect(preview.player.currentItem === item)
    }

    @Test func `given no live source when opening at live then it shows the latest recording`() async {
        // given
        let sut = makeViewModel(segments: footage(from: 7200, to: 7250), startingAt: now)

        // when
        await sut.loadIfNeeded()

        // then
        #expect(sut.state.isLive)
        #expect(sut.state.slot == .footage)
        #expect(sut.instant == at(7249.5))
    }

    @Test func `given a paused tile without a live source when opening at live then the latest recording stays paused`() async {
        // given
        let sut = makeViewModel(segments: footage(from: 7200, to: 7250), startingAt: now)

        // when
        sut.prepareLivePreview(nil, isPaused: true)
        await sut.loadIfNeeded()

        // then
        #expect(sut.hasFootage)
        #expect(sut.instant == at(7249.5))
        guard case let .ready(player) = sut.display else {
            Issue.record("Expected the latest recording player")
            return
        }
        #expect(!sut.isPlaying)
        #expect(player.rate == 0)
    }

    @Test func `given an empty new hour and no live source when opening at live then the previous hour supplies the picture`() async {
        // given
        let clock = Clock(at(7202))
        let previousHour = TimeRange(start: at(3600), end: at(7200))
        let recentFootage = footage(from: 3600, to: 7198)
        let repository = FakeCameraRecordingsRepository(.success([]))
        repository.segmentsForWindow = { .success($0 == previousHour ? recentFootage : []) }
        let sut = makeViewModel(repository: repository, startingAt: clock.instant, clock: clock)

        // when
        await sut.loadIfNeeded()

        // then
        #expect(repository.lastWindow == previousHour)
        #expect(sut.state.isLive)
        #expect(sut.state.slot == .footage)
        #expect(sut.instant == at(7197.5))
    }

    @Test func `given no live source or recording when opening at live then it reports the live view is unavailable`() async {
        let sut = makeViewModel(segments: [], startingAt: now)

        await sut.loadIfNeeded()

        #expect(sut.state.isLive)
        #expect(sut.state.slot == .liveUnavailable)
    }

    @Test func `given live had no recording when a recording arrives then tapping Live can recover the picture`() async {
        let repository = FakeCameraRecordingsRepository(.success([]))
        let sut = makeViewModel(repository: repository, startingAt: now)
        await sut.loadIfNeeded()
        repository.result = .success(footage(from: 7200, to: 7250))

        await sut.goLive()

        #expect(sut.state.slot == .footage)
    }

    @Test func `given live has no picture when the user retries then the screen shows loading during the fetch`() async {
        let repository = FakeCameraRecordingsRepository(.success([]))
        let sut = makeViewModel(repository: repository, startingAt: now)
        await sut.loadIfNeeded()
        repository.onSegments = { [weak sut] _ in
            let slot = await sut?.state.slot
            #expect(slot == .loading)
        }

        await sut.goLive()

        #expect(repository.fetchCount == 4)
    }

    @Test func `given a paused playhead near live when switching cameras then the same moment opens paused`() async {
        // given
        let playhead = at(7299.75)
        let sut = makeViewModel(
            repository: FakeCameraRecordingsRepository(.success(footage(from: 7200, to: 7300))),
            startingAt: playhead,
            liveSource: CameraStreamSource(url: URL(fileURLWithPath: "/unused-live-stream.m3u8"), headers: [:]),
            startMode: .cameraSwitch(isPlaying: false)
        )

        // when
        await sut.loadIfNeeded()

        // then
        #expect(isReady(sut.display))
        #expect(sut.instant == playhead)
        #expect(!sut.isPlaying)
    }

    @Test func `given a camera switch into a recording gap when the source was playing then the playhead stays in the gap`() async {
        // given
        let playhead = at(7250)
        let sut = makeViewModel(
            repository: FakeCameraRecordingsRepository(.success(footage(from: 7260, to: 7300))),
            startingAt: playhead,
            startMode: .cameraSwitch(isPlaying: true)
        )

        // when
        await sut.loadIfNeeded()

        // then
        #expect(sut.state.slot == .noFootage)
        #expect(sut.instant == playhead)
        #expect(!sut.isPlaying)
    }

    @Test func `given live detail when time advances then the displayed clock moves before an overlay refresh`() async throws {
        // given
        let clock = Clock(at(7300))
        let fixture = try #require(Bundle.module.url(forResource: "recording", withExtension: "mp4", subdirectory: "Fixtures"))
        let source = CameraStreamSource(url: fixture, headers: [:])
        let sut = makeViewModel(segments: [], startingAt: clock.instant, clock: clock, liveSource: source)
        await sut.loadIfNeeded()
        try #require(sut.state.isLive)
        try #require(sut.isPlaying)

        // when
        clock.instant = at(7303)
        sut.updateLiveReadout()

        // then
        #expect(sut.state.readoutInstant == at(7303))
    }

    @Test func `given a live clock ahead of the track then the timeline playhead stays at the recording edge`() async throws {
        let clock = Clock(at(7300))
        let fixture = try #require(Bundle.module.url(forResource: "recording", withExtension: "mp4", subdirectory: "Fixtures"))
        let source = CameraStreamSource(url: fixture, headers: [:])
        let sut = makeViewModel(segments: [], startingAt: clock.instant, clock: clock, liveSource: source)
        await sut.loadIfNeeded()
        try #require(sut.state.isLive)
        clock.instant = at(7330)
        sut.updateLiveReadout()

        #expect(sut.state.instant == sut.state.span.end)
    }

    @Test func `given live playback when refreshing then the playhead follows the new live edge`() async {
        // given
        let clock = Clock(now)
        let source = CameraStreamSource(
            url: URL(fileURLWithPath: "/unused-live-stream.m3u8"),
            headers: [:]
        )
        let sut = makeViewModel(
            segments: [],
            startingAt: now,
            clock: clock,
            liveSource: source
        )
        await sut.loadIfNeeded()
        clock.instant = at(7330)

        // when
        await sut.refreshOverlays()

        // then
        #expect(sut.instant == at(7330))
        #expect(isLive(sut.display))
    }

    @Test func `given a live overlay refresh when seeking into history before it finishes then the historical playhead stays put`() async throws {
        // given
        let clock = Clock(now)
        let overlays = FakeCameraDayTimelineRepository(.success(activity))
        let sut = makeViewModel(
            segments: footage(from: 3600, to: 7300),
            overlays: overlays,
            startingAt: now,
            clock: clock,
            liveSource: CameraStreamSource(url: URL(fileURLWithPath: "/unused-live-stream.m3u8"), headers: [:])
        )
        await sut.loadIfNeeded()
        try #require(isLive(sut.display))
        clock.instant = at(7330)
        let historicalInstant = at(7250)
        overlays.onQuery = { [weak sut] in await sut?.seek(to: historicalInstant) }

        // when
        await sut.refreshOverlays()

        // then
        #expect(sut.instant == historicalInstant)
    }

    @Test func `given a failing repository when loading then it reports the failure`() async {
        // given
        let sut = makeViewModel(repository: FakeCameraRecordingsRepository(.failure(.serverUnavailable)))

        // when
        await sut.loadIfNeeded()

        // then
        #expect(isFailed(sut.display))
    }

    @Test func `given a playhead inside a gap when loading then it plays but reports no footage there`() async {
        // given — footage only in the first five minutes of the hour, playhead well past it
        let sut = makeViewModel(segments: [segment(from: 3600, to: 3900)])

        // when
        await sut.loadIfNeeded()

        // then
        #expect(isReady(sut.display))
        #expect(!sut.hasFootage)
    }

    // MARK: - Transport

    @Test func `given a playing recording when toggling play pause then it pauses`() async {
        // given
        let sut = makeViewModel(segments: fullHour(from: 3600))
        await sut.loadIfNeeded()

        // when
        sut.togglePlayPause()

        // then
        #expect(!sut.isPlaying)
    }

    @Test func `given a playing recording when toggling mute then its audio is muted`() async {
        // given
        let sut = makeViewModel(segments: fullHour(from: 3600))
        await sut.loadIfNeeded()
        guard case let .ready(player) = sut.display else {
            Issue.record("Expected a recording player")
            return
        }

        // when
        sut.toggleMute()

        // then
        #expect(player.isMuted)
    }

    @Test func `given a live camera was muted when opening a recording from another camera then it starts muted`() async {
        // given
        let playbackMute = PlaybackMute()
        let live = LivePlayerModel(
            url: URL(fileURLWithPath: "/other-camera/live.m3u8"), headers: [:], playbackMute: playbackMute
        )
        live.toggleMute()
        let sut = makeViewModel(
            repository: FakeCameraRecordingsRepository(.success(fullHour(from: 3600))),
            playbackMute: playbackMute
        )

        // when
        await sut.loadIfNeeded()

        // then
        guard case let .ready(player) = sut.display else {
            Issue.record("Expected a recording player")
            return
        }
        #expect(player.isMuted)
    }

    @Test func `given a paused recording when toggling play pause then it resumes`() async {
        // given
        let sut = makeViewModel(segments: fullHour(from: 3600))
        await sut.loadIfNeeded()
        sut.togglePlayPause()

        // when
        sut.togglePlayPause()

        // then
        #expect(sut.isPlaying)
    }

    @Test func `when selecting a speed then it is applied`() async {
        // given
        let sut = makeViewModel(segments: fullHour(from: 3600))
        await sut.loadIfNeeded()

        // when
        sut.select(.fourX)

        // then
        #expect(sut.speed == .fourX)
        #expect(sut.isPlaying)
    }

    @Test func `given a paused recording when selecting a speed then it stays paused`() async {
        // given
        let sut = makeViewModel(segments: fullHour(from: 3600))
        await sut.loadIfNeeded()
        sut.togglePlayPause()

        // when
        sut.select(.eightX)

        // then
        #expect(sut.speed == .eightX)
        #expect(!sut.isPlaying)
    }

    // MARK: - Skipping

    @Test func `given a playhead mid-window when skipping forward then it advances by the interval`() async {
        // given
        let sut = makeViewModel(segments: fullHour(from: 3600), startingAt: at(5000))
        await sut.loadIfNeeded()

        // when
        await sut.skip(by: 10)

        // then
        #expect(sut.instant == at(5010))
    }

    @Test func `given a playhead mid-window when skipping backward then it rewinds by the interval`() async {
        // given
        let sut = makeViewModel(segments: fullHour(from: 3600), startingAt: at(5000))
        await sut.loadIfNeeded()

        // when
        await sut.skip(by: -10)

        // then
        #expect(sut.instant == at(4990))
    }

    @Test func `given a skip landing inside the window then no further window is fetched`() async {
        // given
        let repository = FakeCameraRecordingsRepository(.success(fullHour(from: 3600)))
        let sut = makeViewModel(repository: repository, startingAt: at(5000))
        await sut.loadIfNeeded()

        // when
        await sut.skip(by: 10)

        // then
        #expect(repository.fetchCount == 1)
    }

    // Ten seconds back means ten seconds of *footage* back — a gap has no length in the stream, so
    // a backward skip steps over it instead of sticking at the near edge.
    @Test func `given a gap behind the playhead when skipping backward then it crosses into the earlier footage`() async {
        // given — a minute of footage, a gap, then another minute; playhead ten seconds into the second
        let sut = makeViewModel(
            segments: [segment(from: 3600, to: 3660), segment(from: 4000, to: 4060)],
            startingAt: at(4010)
        )
        await sut.loadIfNeeded()

        // when
        await sut.skip(by: -20)

        // then — ten seconds back through the second segment, then ten more into the first
        #expect(sut.instant == at(3650))
    }

    @Test func `given a skip past the window end then the following window is fetched`() async {
        // given
        let repository = FakeCameraRecordingsRepository(.success(twoHours))
        let sut = makeViewModel(repository: repository, startingAt: at(7195))
        await sut.loadIfNeeded()

        // when
        await sut.skip(by: 10)

        // then
        #expect(repository.lastWindow == TimeRange(start: at(7200), end: at(10_800)))
        #expect(sut.instant == at(7200))
    }

    @Test func `given a skip before the window start then the preceding window is fetched`() async {
        // given — the hour before holds footage up to its final minute
        let repository = FakeCameraRecordingsRepository(.success([segment(from: 3300, to: 3600)]))
        let sut = makeViewModel(repository: repository, startingAt: at(3605))
        await sut.loadIfNeeded()

        // when
        await sut.skip(by: -10)

        // then — it opens the previous hour on its newest footage
        #expect(repository.lastWindow == TimeRange(start: at(0), end: at(3600)))
        #expect(sut.instant == at(3600))
    }

    @Test func `given a playhead at the newest footage when skipping forward then it stays put`() async {
        // given
        let sut = makeViewModel(segments: [segment(from: 7200, to: 7295)], startingAt: at(7295))
        await sut.loadIfNeeded()

        // when
        await sut.skip(by: 10)

        // then — nothing past it has been recorded yet
        #expect(sut.instant == at(7295))
    }

    @Test func `given a skip into another window then the speed and play state are carried over`() async throws {
        // given
        let repository = FakeCameraRecordingsRepository(.success(twoHours))
        let fixture = try #require(Bundle.module.url(forResource: "recording", withExtension: "mp4", subdirectory: "Fixtures"))
        let source = CameraStreamSource(url: fixture, headers: [:])
        repository.clipsForWindow = { window in
            let instant = window.contains(at(7195)) ? at(7195) : at(7200)
            return .success([
                RecordingClip(
                    source: source,
                    range: TimeRange(start: instant, end: instant.addingTimeInterval(2)),
                    sourceOffset: 0,
                    duration: 2
                ),
            ])
        }
        let sut = makeViewModel(repository: repository, startingAt: at(7195))
        await sut.loadIfNeeded()
        sut.select(.fourX)
        for _ in 0..<10_000 {
            if case let .ready(player) = sut.display, player.currentItem?.asset is AVComposition { break }
            await Task.yield()
        }
        sut.togglePlayPause()

        // when
        await sut.skip(by: 10)

        // then
        #expect(isReady(sut.display))
        #expect(sut.speed == .fourX)
        #expect(!sut.isPlaying)
    }

    // The in-progress hour fills up as the clock runs. A window whose identity moved with it would
    // make every skip a refetch — a torn-down player and a fresh stream load for a cheap seek.
    @Test func `given time has passed when skipping inside the live hour then no further window is fetched`() async {
        // given
        let clock = Clock(at(9005))
        let repository = FakeCameraRecordingsRepository(.success(footage(from: 7200, to: 9005)))
        let sut = makeViewModel(repository: repository, startingAt: at(9000), clock: clock)
        await sut.loadIfNeeded()

        // when — three seconds of wall clock pass, then the playhead is nudged back
        clock.instant = at(9008)
        await sut.skip(by: -10)

        // then
        #expect(repository.fetchCount == 1)
        #expect(sut.instant == at(8990))
    }

    @Test func `given a pause taken during a window load then it is not reverted when the load lands`() async {
        // given — the second fetch is held open and the transport is paused inside it
        let repository = FakeCameraRecordingsRepository(.success(twoHours))
        let sut = makeViewModel(repository: repository, startingAt: at(7195))
        await sut.loadIfNeeded()
        repository.onSegments = { [weak sut] call in
            guard call == 2 else { return }
            await sut?.togglePlayPause()
        }

        // when
        await sut.skip(by: 10)

        // then
        #expect(!sut.isPlaying)
    }

    // Two window loads can be in flight at once — rapid skips, or a skip racing the end-of-window
    // advance. Whichever the server answers last must not be the one that wins.
    @Test func `given a window load overtaken by a newer one then the stale load is discarded`() async {
        // given — the second fetch is held open while a newer skip is issued and completes inside it
        let repository = FakeCameraRecordingsRepository(.success(twoHours))
        let sut = makeViewModel(repository: repository, startingAt: at(7195))
        await sut.loadIfNeeded()
        repository.onSegments = { [weak sut] call in
            guard call == 2 else { return }
            await sut?.skip(by: -10)
        }

        // when — this skip leaves the window, so it fetches, and is overtaken mid-flight
        await sut.skip(by: 10)

        // then — the newer seek stands, not the stale window that landed after it
        #expect(sut.instant == at(7185))
    }

    // MARK: - Running past the window

    @Test func `when the window plays out then the following window is fetched and plays on`() async {
        // given
        let repository = FakeCameraRecordingsRepository(.success(twoHours))
        let sut = makeViewModel(repository: repository, startingAt: at(5000))
        await sut.loadIfNeeded()

        // when
        await sut.advanceToNextWindow()

        // then
        #expect(repository.lastWindow == TimeRange(start: at(7200), end: at(10_800)))
        #expect(sut.isPlaying)
    }

    // MARK: - The day timeline

    @Test func `given a camera when loading then its own overlays are fetched over the span`() async {
        // given
        let overlays = FakeCameraDayTimelineRepository(.success(activity))
        let sut = makeViewModel(segments: fullHour(from: 3600), overlays: overlays)

        // when
        await sut.loadIfNeeded()

        // then — scoped to this camera, one day-sized window at a time, live edge first
        #expect(overlays.queriedScopes.allSatisfy { $0 == .camera(CameraName("driveway")) })
        #expect(overlays.queriedRanges == [
            TimeRange(start: at(-79_100), end: now),
            TimeRange(start: at(7300 - 2 * 86_400), end: at(-79_100)),
        ])
        #expect(sut.dayTimeline == activity)
    }

    @Test func `given the overlays fail when loading then the recording still plays`() async {
        // given
        let sut = makeViewModel(
            segments: fullHour(from: 3600),
            overlays: FakeCameraDayTimelineRepository(.failure(.serverUnavailable))
        )

        // when
        await sut.loadIfNeeded()

        // then — the timeline panel degrades to empty rather than failing the screen
        #expect(isReady(sut.display))
        #expect(sut.dayTimeline == DayTimeline(markers: [], motion: [], gaps: []))
    }

    @Test func `when refreshing then the span is extended to the present and the overlays re-read`() async {
        // given
        let clock = Clock(now)
        let overlays = FakeCameraDayTimelineRepository(.success(activity))
        let sut = makeViewModel(segments: fullHour(from: 3600), overlays: overlays, clock: clock)
        await sut.loadIfNeeded()

        // when
        clock.instant = at(10_000)
        await sut.refreshOverlays()

        // then — the start is fixed for the screen's life; only the stretch since the last read
        // is re-queried, one bucket back for the seam
        #expect(sut.span == TimeRange(start: at(7300 - 2 * 86_400), end: at(10_000)))
        #expect(overlays.queriedRanges.last == TimeRange(start: at(7154), end: at(10_000)))
        #expect(overlays.queriedRanges.count == 3)
    }

    @Test func `given a failing refresh then the last good overlays are kept`() async {
        // given
        let overlays = FakeCameraDayTimelineRepository(.success(activity))
        let sut = makeViewModel(segments: fullHour(from: 3600), overlays: overlays)
        await sut.loadIfNeeded()

        // when
        overlays.result = .failure(.unreachable)
        await sut.refreshOverlays()

        // then
        #expect(sut.dayTimeline == activity)
    }

    @Test func `given overlays cut short when refreshing at the live edge then the walk resumes`() async {
        // given — every overlay window failed on load, so the track is bare
        let clock = Clock(now)
        let overlays = FakeCameraDayTimelineRepository(.failure(.unreachable))
        let sut = makeViewModel(segments: fullHour(from: 3600), overlays: overlays, startingAt: at(7000), clock: clock)
        await sut.loadIfNeeded()
        #expect(sut.dayTimeline == DayTimeline(markers: [], motion: [], gaps: []))
        #expect(overlays.queriedRanges.count == 1)
        overlays.result = .success(activity)
        clock.instant = at(7350)

        // when
        await sut.refreshOverlays()

        // then — the live-edge delta lands, then the whole span is back-filled day by day
        #expect(sut.dayTimeline == activity)
        #expect(sut.span.end == at(7350))
        #expect(Array(overlays.queriedRanges.dropFirst()) == [
            TimeRange(start: at(7154), end: at(7350)),
            TimeRange(start: at(-79_246), end: at(7154)),
            TimeRange(start: at(-165_500), end: at(-79_246)),
        ])
    }

    // MARK: - The refresh gate

    @Test func `given the playhead near the live edge then a periodic refresh is due`() async {
        let sut = makeViewModel(segments: fullHour(from: 3600), startingAt: at(7000))
        await sut.loadIfNeeded()
        #expect(sut.shouldRefreshNow)
    }

    @Test func `given the playhead browsing history then a periodic refresh is suppressed`() async {
        let sut = makeViewModel(segments: fullHour(from: 3600), startingAt: at(5000))
        await sut.loadIfNeeded()
        #expect(!sut.shouldRefreshNow)
    }

    // MARK: - Zoom

    @Test func `given the default zoom when selecting another then it is applied`() async {
        // given
        let sut = makeViewModel(segments: fullHour(from: 3600))

        // when
        sut.select(TimelineZoom.week)

        // then
        #expect(sut.zoom == .week)
    }

    // MARK: - Seeking

    @Test func `given an instant inside the loaded window when seeking then it moves without refetching`() async {
        // given
        let repository = FakeCameraRecordingsRepository(.success(fullHour(from: 3600)))
        let sut = makeViewModel(repository: repository, startingAt: at(5000))
        await sut.loadIfNeeded()

        // when
        await sut.seek(to: at(6000))

        // then
        #expect(sut.instant == at(6000))
        #expect(repository.fetchCount == 1)
    }

    @Test func `given an instant in another hour when seeking then that window is loaded`() async {
        // given
        let repository = FakeCameraRecordingsRepository(.success(twoHours))
        let sut = makeViewModel(repository: repository, startingAt: at(5000))
        await sut.loadIfNeeded()

        // when
        await sut.seek(to: at(7250))

        // then
        #expect(repository.lastWindow == TimeRange(start: at(7200), end: at(10_800)))
        #expect(sut.instant == at(7250))
    }

    @Test func `given an instant outside the span when seeking then it is clamped to it`() async {
        // given
        let sut = makeViewModel(segments: fullHour(from: 3600))
        await sut.loadIfNeeded()

        // when
        await sut.seek(to: at(999_999))

        // then
        #expect(sut.instant == now)
    }

    // The readout must say where the playhead actually is, so the hero can report the gap — the
    // stream collapses gaps away, so reading the instant back off the player would hide it.
    @Test func `given a gap when seeking into it then the readout holds the instant and reports no footage`() async {
        // given — footage only in the first five minutes of the hour
        let sut = makeViewModel(segments: [segment(from: 3600, to: 3900)], startingAt: at(3700))
        await sut.loadIfNeeded()

        // when
        await sut.seek(to: at(5000))

        // then
        #expect(sut.instant == at(5000))
        #expect(!sut.hasFootage)
    }

    // MARK: - Scrubbing the track

    @Test func `given a drag when scrubbing then the readout follows without loading a window`() async {
        // given
        let repository = FakeCameraRecordingsRepository(.success(twoHours))
        let sut = makeViewModel(repository: repository, startingAt: at(5000))
        await sut.loadIfNeeded()

        // when — a drag that runs into the next hour
        sut.scrub(to: at(6000))
        sut.scrub(to: at(7250))

        // then — the fetch waits for the finger to lift
        #expect(sut.instant == at(7250))
        #expect(repository.fetchCount == 1)
    }

    @Test func `given preview material when scrubbing then the low resolution preview is shown`() async {
        // given
        let preview = PreviewClip(
            camera: camera.name,
            range: TimeRange(start: at(3600), end: at(7200)),
            path: "/preview.mp4"
        )
        let previews = FakeCameraPreviewProvider(clips: [preview])
        let sut = makeViewModel(
            segments: fullHour(from: 3600),
            startingAt: at(5000),
            previews: previews
        )
        await sut.loadIfNeeded()

        // when
        sut.beginScrub()
        sut.scrub(to: at(6000))

        // then
        #expect(sut.isScrubbing)
        #expect(isPreviewClip(sut.scrubPreview.display))
    }

    @Test func `given a drag past the live edge when scrubbing then it is clamped to the span`() async {
        // given
        let sut = makeViewModel(segments: fullHour(from: 3600))
        await sut.loadIfNeeded()

        // when
        sut.scrub(to: at(999_999))

        // then
        #expect(sut.instant == now)
    }

    @Test func `when the drag ends then the window under the playhead is loaded`() async {
        // given
        let repository = FakeCameraRecordingsRepository(.success(twoHours))
        let sut = makeViewModel(repository: repository, startingAt: at(5000))
        await sut.loadIfNeeded()
        sut.scrub(to: at(7250))

        // when
        await sut.endScrub()

        // then
        #expect(repository.lastWindow == TimeRange(start: at(7200), end: at(10_800)))
        #expect(sut.instant == at(7250))
    }

    @Test func `given a playing recording when a drag starts then it pauses`() async {
        // given
        let sut = makeViewModel(segments: fullHour(from: 3600))
        await sut.loadIfNeeded()

        // when
        sut.beginScrub()

        // then — the drag and the transport would otherwise both drive the playhead
        #expect(!sut.isPlaying)
    }

    @Test func `given a playing recording when a drag settles then playback resumes`() async {
        // given
        let sut = makeViewModel(segments: fullHour(from: 3600))
        await sut.loadIfNeeded()
        sut.beginScrub()

        // when
        sut.scrub(to: at(6000))
        await sut.endScrub()

        // then — the pause was the drag's, not the user's; letting go hands playback back
        #expect(sut.isPlaying)
    }

    @Test func `given a paused recording when a drag settles then it stays paused`() async {
        // given
        let sut = makeViewModel(segments: fullHour(from: 3600))
        await sut.loadIfNeeded()
        sut.togglePlayPause()
        sut.beginScrub()

        // when
        sut.scrub(to: at(6000))
        await sut.endScrub()

        // then
        #expect(!sut.isPlaying)
    }

    @Test func `given a drag settling on an hour with no footage then playback is not resumed`() async {
        // given
        let repository = FakeCameraRecordingsRepository(.success(twoHours))
        let sut = makeViewModel(repository: repository, startingAt: at(5000))
        await sut.loadIfNeeded()
        sut.beginScrub()
        sut.scrub(to: at(7250))

        // when — the hour the drag settled on turns out to hold nothing playable
        repository.result = .success([])
        await sut.endScrub()

        // then
        #expect(!sut.isPlaying)
    }

    // The settle can suspend on an hour fetch; a user who grabs the track again during it owns
    // the playhead — the first settle must yield, and the resume intent must survive to the last.
    @Test func `given a new grab while a drag settles then the resume survives to the final settle`() async {
        // given — the drag's settle crosses into the next hour, and the fetch is held open while
        // the user grabs the track again
        let repository = FakeCameraRecordingsRepository(.success(twoHours))
        let sut = makeViewModel(repository: repository, startingAt: at(5000))
        await sut.loadIfNeeded()
        sut.beginScrub()
        sut.scrub(to: at(7250))
        repository.onSegments = { [weak sut] call in
            guard call == 2 else { return }
            await sut?.beginScrub()
            await sut?.scrub(to: at(6000))
        }

        // when — the first settle lands under the new grab, then that grab settles too
        await sut.endScrub()
        let pausedUnderTheNewGrab = sut.isPlaying
        await sut.endScrub()

        // then
        #expect(!pausedUnderTheNewGrab)
        #expect(sut.isPlaying)
    }

    @Test func `given play toggled twice during a drag then settling leaves it paused`() async {
        // given — the user pressed play and then pause mid-drag; that explicit intent wins
        let sut = makeViewModel(segments: fullHour(from: 3600))
        await sut.loadIfNeeded()
        sut.beginScrub()
        sut.togglePlayPause()
        sut.togglePlayPause()

        // when
        await sut.endScrub()

        // then
        #expect(!sut.isPlaying)
    }

    // MARK: - Jumping

    @Test func `given markers when jumping forward then the playhead lands on the next marker's start`() async {
        // given
        let sut = makeViewModel(
            segments: fullHour(from: 3600),
            overlays: FakeCameraDayTimelineRepository(.success(activity)),
            startingAt: at(4000)
        )
        await sut.loadIfNeeded()

        // when
        await sut.jumpToNextMarker()

        // then
        #expect(sut.instant == at(5000))
    }

    @Test func `given markers when jumping back then the playhead lands on the previous marker's start`() async {
        // given
        let sut = makeViewModel(
            segments: fullHour(from: 3600),
            overlays: FakeCameraDayTimelineRepository(.success(activity)),
            startingAt: at(5500)
        )
        await sut.loadIfNeeded()

        // when
        await sut.jumpToPreviousMarker()

        // then
        #expect(sut.instant == at(5000))
    }

    @Test func `given no marker in that direction when jumping then the playhead stays put`() async {
        // given
        let sut = makeViewModel(
            segments: fullHour(from: 3600),
            overlays: FakeCameraDayTimelineRepository(.success(activity)),
            startingAt: at(3700)
        )
        await sut.loadIfNeeded()

        // when
        await sut.jumpToPreviousMarker()

        // then
        #expect(sut.instant == at(3700))
    }

    @Test func `given an instant inside a marker then it is the active one`() async {
        // given
        let sut = makeViewModel(
            segments: fullHour(from: 3600),
            overlays: FakeCameraDayTimelineRepository(.success(activity)),
            startingAt: at(5010)
        )

        // when
        await sut.loadIfNeeded()

        // then
        #expect(sut.state.activeMarker?.severity == .alert)
    }

    // MARK: - Day stepping and the live edge

    @Test func `when stepping back a day then the playhead moves a day earlier`() async {
        // given
        let sut = makeViewModel(segments: fullHour(from: 3600), startingAt: at(90_000))
        await sut.loadIfNeeded()

        // when
        await sut.stepDay(by: -1)

        // then
        #expect(sut.instant == at(90_000 - 86_400))
    }

    @Test func `given the live edge when stepping forward a day then the playhead clamps to it`() async {
        // given
        let sut = makeViewModel(segments: fullHour(from: 3600), startingAt: at(5000))
        await sut.loadIfNeeded()

        // when
        await sut.stepDay(by: 1)

        // then
        #expect(sut.instant == now)
    }

    @Test func `given a playhead in the past when going live then it jumps to the newest footage`() async {
        // given
        let sut = makeViewModel(segments: twoHours, startingAt: at(5000))
        await sut.loadIfNeeded()
        #expect(!sut.state.isLive)

        // when
        await sut.goLive()

        // then
        #expect(sut.instant == now)
        #expect(sut.state.isLive)
    }

    @Test func `given a live stream when going live then it replaces the recording`() async {
        // given
        let source = CameraStreamSource(
            url: URL(fileURLWithPath: "/unused-live-stream.m3u8"),
            headers: [:]
        )
        let sut = makeViewModel(
            segments: footage(from: 3600, to: 7300),
            startingAt: at(5000),
            liveSource: source
        )
        await sut.loadIfNeeded()

        // when
        await sut.goLive()

        // then
        #expect(isLive(sut.display))
        #expect(sut.hasFootage)
    }

    @Test(arguments: [at(5000), now])
    func `given muted playback when seeking between live and history then the replacement player is muted`(
        startingAt: Date
    ) async {
        // given
        let source = CameraStreamSource(url: URL(fileURLWithPath: "/unused-live-stream.m3u8"), headers: [:])
        let sut = makeViewModel(segments: footage(from: 3600, to: 7300), startingAt: startingAt, liveSource: source)
        await sut.loadIfNeeded()
        sut.toggleMute()

        // when
        await sut.seek(to: startingAt == now ? at(5000) : now)

        // then
        switch sut.display {
        case .ready(let player), .live(let player):
            #expect(player.isMuted)
        case .loading, .noFootage, .failed:
            Issue.record("Expected a replacement player")
        }
    }

    @Test func `given the live stream when seeking into history then it restores the recording`() async {
        // given
        let source = CameraStreamSource(
            url: URL(fileURLWithPath: "/unused-live-stream.m3u8"),
            headers: [:]
        )
        let sut = makeViewModel(
            segments: footage(from: 3600, to: 7300),
            startingAt: now,
            liveSource: source
        )
        await sut.loadIfNeeded()
        guard case .live(let livePlayer) = sut.display else {
            Issue.record("Expected live playback")
            return
        }

        // when
        await sut.seek(to: at(7250))

        // then
        #expect(isReady(sut.display))
        #expect(!sut.state.isLive)
        #expect(livePlayer.currentItem == nil)
    }

    @Test func `given the live stream when skipping back then it restores the recording`() async {
        // given
        let source = CameraStreamSource(
            url: URL(fileURLWithPath: "/unused-live-stream.m3u8"),
            headers: [:]
        )
        let sut = makeViewModel(
            segments: footage(from: 7200, to: 7300),
            startingAt: now,
            liveSource: source
        )
        await sut.loadIfNeeded()

        // when
        await sut.skip(by: -10)

        // then
        #expect(isReady(sut.display))
        #expect(!sut.state.isLive)
    }

    // Driven by a *moving* clock: the in-progress hour grows while it plays, and the live-edge
    // check has to read "no later hour exists yet" rather than "the window looks different now" —
    // otherwise the end of the stream reloads the same hour and rewinds to the top of it.
    @Test func `given the live hour when the stream plays out then playback stops where it is`() async {
        // given
        let clock = Clock(at(9005))
        let repository = FakeCameraRecordingsRepository(.success(footage(from: 7200, to: 9005)))
        let sut = makeViewModel(repository: repository, startingAt: at(9000), clock: clock)
        await sut.loadIfNeeded()

        // when — the stream runs out a few seconds later, and the server has nothing newer yet
        clock.instant = at(9012)
        await sut.advanceToNextWindow()

        // then — one catch-up refetch of the growing hour, no rewind to the top of it, and the
        // playhead now reads as parked on the live edge
        #expect(!sut.isPlaying)
        #expect(sut.instant == at(9000))
        #expect(repository.fetchCount == 2)
        #expect(sut.state.isLive)
    }

    @Test func `given a live source when the newest recording runs out then playback switches to the live stream`() async throws {
        // given
        let clock = Clock(at(9005))
        let source = CameraStreamSource(url: URL(fileURLWithPath: "/unused-live-stream.m3u8"), headers: [:])
        let sut = makeViewModel(segments: footage(from: 7200, to: 9005), startingAt: at(9000), clock: clock, liveSource: source)
        await sut.loadIfNeeded()
        guard case let .ready(player) = sut.display else {
            Issue.record("Expected the newest recording before reaching the live edge")
            return
        }
        try #require(sut.isPlaying)

        // when
        clock.instant = at(9012)
        sut.playbackTimeChanged(to: 1805, from: player)
        await sut.advanceToNextWindow()

        // then
        #expect(sut.state.isLive)
        #expect(isLive(sut.display))
        #expect(sut.state.slot != .noFootage)
    }

    @Test func `given a live source when the recording ends as an empty current hour starts then playback switches to live`() async throws {
        // given
        let clock = Clock(at(7199))
        let repository = FakeCameraRecordingsRepository(.success(footage(from: 3600, to: 7198)))
        let source = CameraStreamSource(url: URL(fileURLWithPath: "/unused-live-stream.m3u8"), headers: [:])
        let sut = makeViewModel(repository: repository, startingAt: at(7195), clock: clock, liveSource: source)
        await sut.loadIfNeeded()
        try #require(isReady(sut.display))
        try #require(sut.isPlaying)

        // when
        clock.instant = at(7202)
        repository.result = .success([])
        await sut.advanceToNextWindow()

        // then
        #expect(repository.lastWindow == TimeRange(start: at(7200), end: at(10800)))
        #expect(sut.state.isLive)
        #expect(isLive(sut.display))
        #expect(sut.state.slot != .noFootage)
    }

    @Test func `given a live source when a recording ends before an empty historical hour then the gap stays visible`() async throws {
        // given
        let clock = Clock(at(10802))
        let repository = FakeCameraRecordingsRepository(.success(footage(from: 3600, to: 7198)))
        let source = CameraStreamSource(url: URL(fileURLWithPath: "/unused-live-stream.m3u8"), headers: [:])
        let sut = makeViewModel(repository: repository, startingAt: at(7195), clock: clock, liveSource: source)
        await sut.loadIfNeeded()
        try #require(isReady(sut.display))

        // when
        repository.result = .success([])
        await sut.advanceToNextWindow()

        // then
        #expect(sut.instant == at(7200))
        #expect(sut.state.slot == .noFootage)
        #expect(!sut.state.isLive)
    }

    @Test func `given new footage when the live hour plays out then playback continues into it`() async {
        // given
        let clock = Clock(at(9005))
        let repository = FakeCameraRecordingsRepository(.success(footage(from: 7200, to: 9005)))
        let sut = makeViewModel(repository: repository, startingAt: at(9000), clock: clock)
        await sut.loadIfNeeded()

        // when — by the time the stream runs out, the server has recorded on
        clock.instant = at(9040)
        repository.result = .success(footage(from: 7200, to: 9040))
        await sut.advanceToNextWindow()

        // then — the grown hour is refetched and playback carries on at the live edge
        #expect(sut.isPlaying)
        #expect(sut.state.isLive)
        #expect(repository.fetchCount == 2)
    }

    // The catch-up refetch suspends on the network; a scrub taken during it is newer intent, and
    // the refetch landing afterwards must neither re-mark the playhead live nor pause playback
    // the user just resumed.
    @Test func `given a scrub during the live hour's catch-up refetch then the newer intent wins`() async {
        // given — playback at the live edge runs out, and while the grown hour is refetched the
        // user drags back into history and lets go
        let clock = Clock(at(9005))
        let repository = FakeCameraRecordingsRepository(.success(footage(from: 7200, to: 9005)))
        let sut = makeViewModel(repository: repository, startingAt: at(9000), clock: clock)
        await sut.loadIfNeeded()
        repository.onSegments = { [weak sut] call in
            guard call == 2 else { return }
            await sut?.beginScrub()
            await sut?.scrub(to: at(8000))
            await sut?.endScrub()
        }

        // when
        clock.instant = at(9012)
        await sut.advanceToNextWindow()

        // then — the drag's position and its resumed playback stand
        #expect(sut.instant == at(8000))
        #expect(sut.isPlaying)
        #expect(!sut.state.isLive)
    }

    @Test func `given the live window failing to load when going live then the readout stays put`() async {
        // given
        let repository = FakeCameraRecordingsRepository(.success(fullHour(from: 3600)))
        let sut = makeViewModel(repository: repository, startingAt: at(5000))
        await sut.loadIfNeeded()

        // when — the live hour's fetch fails under goLive
        repository.result = .failure(.serverUnavailable)
        await sut.goLive()

        // then — no settle against the stale hour's footage: the readout holds where it was
        #expect(sut.instant == at(5000))
    }

    // MARK: - Following the live edge

    @Test func `given footage short of the present when going live then it parks on the newest footage`() async {
        // given — the live hour's footage stops well short of the wall clock
        let repository = FakeCameraRecordingsRepository(.success(footage(from: 7200, to: 7250)))
        let sut = makeViewModel(repository: repository, startingAt: at(5000))
        await sut.loadIfNeeded()

        // when
        await sut.goLive()

        // then — parked a hair inside the newest clip, so the readout matches the shown frame
        #expect(sut.instant == at(7249.5))
        #expect(sut.hasFootage)
        #expect(sut.state.isLive)
    }

    @Test func `given an empty new hour and no live source when tapping Live then the previous hour supplies the picture`() async throws {
        // given
        let clock = Clock(at(7202))
        let previousHour = TimeRange(start: at(3600), end: at(7200))
        let recentFootage = footage(from: 3600, to: 7198)
        let repository = FakeCameraRecordingsRepository(.success([]))
        repository.segmentsForWindow = { .success($0 == previousHour ? recentFootage : []) }
        let sut = makeViewModel(repository: repository, startingAt: at(5000), clock: clock)
        await sut.loadIfNeeded()
        try #require(!sut.state.isLive)

        // when
        await sut.goLive()

        // then
        #expect(sut.state.isLive)
        #expect(sut.state.slot == .footage)
        #expect(sut.instant == at(7197.5))
    }

    @Test func `given a recording opened at the live edge then it reads live from the start`() async {
        // given - when
        let sut = makeViewModel(segments: footage(from: 7200, to: 7300), startingAt: now)
        await sut.loadIfNeeded()

        // then
        #expect(sut.state.isLive)
    }

    @Test func `given a live playhead when a forward skip finds nothing newer then it stays live`() async {
        // given
        let sut = makeViewModel(segments: footage(from: 7200, to: 7295), startingAt: at(5000))
        await sut.loadIfNeeded()
        await sut.goLive()

        // when — nothing past the newest footage exists yet, so the skip is a no-op
        await sut.skip(by: 10)

        // then — a move that didn't happen must not demote the playhead to history
        #expect(sut.state.isLive)
    }

    @Test func `given a live playhead when skipping back then it reads as history`() async {
        // given
        let sut = makeViewModel(segments: footage(from: 3600, to: 7300), startingAt: at(5000))
        await sut.loadIfNeeded()
        await sut.goLive()

        // when
        await sut.skip(by: -10)

        // then
        #expect(!sut.state.isLive)
    }

    @Test func `given a drag ending at the span end then it reads live`() async {
        // given
        let sut = makeViewModel(segments: footage(from: 3600, to: 7300), startingAt: at(5000))
        await sut.loadIfNeeded()
        sut.beginScrub()

        // when
        sut.scrub(to: at(999_999))
        await sut.endScrub()

        // then
        #expect(sut.state.isLive)
    }

    @Test func `given an empty new hour and no live source when scrubbing to Live then the previous hour supplies the picture`() async throws {
        // given
        let clock = Clock(at(7202))
        let previousHour = TimeRange(start: at(3600), end: at(7200))
        let recentFootage = footage(from: 3600, to: 7198)
        let repository = FakeCameraRecordingsRepository(.success([]))
        repository.segmentsForWindow = { .success($0 == previousHour ? recentFootage : []) }
        let sut = makeViewModel(repository: repository, startingAt: at(5000), clock: clock)
        await sut.loadIfNeeded()
        try #require(!sut.state.isLive)

        // when
        sut.beginScrub()
        sut.scrub(to: sut.span.end)
        await sut.endScrub()

        // then
        #expect(sut.state.isLive)
        #expect(sut.state.slot == .footage)
        #expect(sut.instant == at(7197.5))
    }

    // MARK: - The video slot

    @Test(arguments: [true, false])
    func `given changed live play intent when returning to history then the recording preserves it`(
        wasPlaying: Bool
    ) async {
        // given
        let source = CameraStreamSource(url: URL(fileURLWithPath: "/unused-live-stream.m3u8"), headers: [:])
        let sut = makeViewModel(segments: footage(from: 3600, to: 7300), startingAt: at(5000), liveSource: source)
        await sut.loadIfNeeded()
        if !wasPlaying { sut.togglePlayPause() }
        await sut.goLive()
        sut.togglePlayPause()

        // when
        await sut.seek(to: at(7250))

        // then
        #expect(isReady(sut.display))
        #expect(sut.isPlaying == !wasPlaying)
    }

    @Test func `given a live stream failing during metadata load when the API refreshes then the failure remains`() async {
        // given
        let source = CameraStreamSource(url: URL(fileURLWithPath: "/unused-live-stream.m3u8"), headers: [:])
        let repository = FakeCameraRecordingsRepository(.success([]))
        let clock = Clock(now)
        let sut = makeViewModel(repository: repository, startingAt: now, clock: clock, liveSource: source)
        repository.onSegments = { [weak sut] _ in
            await MainActor.run {
                guard let sut, case .live(let player) = sut.display, let item = player.currentItem else {
                    Issue.record("Expected a live item before recording metadata loads")
                    return
                }
                NotificationCenter.default.post(name: AVPlayerItem.failedToPlayToEndTimeNotification, object: item)
            }
        }
        await sut.loadIfNeeded()
        #expect(sut.state.slot == .liveStreamFailed)
        clock.instant = at(7330)

        // when
        await sut.refreshOverlays()

        // then
        #expect(sut.state.slot == .liveStreamFailed)
        #expect(!sut.isPlaying)
        #expect(!sut.state.isPlayable)
    }

    @Test func `given live playback when the app returns from background then the detail refreshes its live item`() async throws {
        // given
        let source = CameraStreamSource(url: URL(fileURLWithPath: "/unused-live-stream.m3u8"), headers: [:])
        let sut = makeViewModel(segments: [], startingAt: now, liveSource: source)
        await sut.loadIfNeeded()
        guard case .live(let player) = sut.display else {
            Issue.record("Expected live playback")
            return
        }
        let original = try #require(player.currentItem)

        // when
        sut.handleScenePhase(.background)
        sut.handleScenePhase(.active)

        // then
        #expect(player.currentItem !== original)
        #expect(sut.state.slot == .loading)
        #expect(sut.isPlaying)
    }

    @Test func `given live playback when the screen closes and reopens then a fresh live item resumes`() async throws {
        // given
        let source = CameraStreamSource(url: URL(fileURLWithPath: "/unused-live-stream.m3u8"), headers: [:])
        let sut = makeViewModel(segments: [], startingAt: now, liveSource: source)
        await sut.loadIfNeeded()
        guard case .live(let player) = sut.display else {
            Issue.record("Expected live playback")
            return
        }
        let original = try #require(player.currentItem)

        // when
        sut.stopLivePlayback()
        let released = player.currentItem == nil
        await sut.loadIfNeeded()

        // then
        #expect(released)
        #expect(player.currentItem != nil)
        #expect(player.currentItem !== original)
        #expect(sut.state.slot == .loading)
        #expect(sut.isPlaying)
    }

    @Test func `given live playback when scrubbing begins then the live item is released`() async {
        // given
        let source = CameraStreamSource(url: URL(fileURLWithPath: "/unused-live-stream.m3u8"), headers: [:])
        let sut = makeViewModel(segments: [], startingAt: now, liveSource: source)
        await sut.loadIfNeeded()
        guard case .live(let player) = sut.display else {
            Issue.record("Expected live playback")
            return
        }

        // when
        sut.beginScrub()

        // then
        #expect(player.currentItem == nil)
        #expect(!sut.isPlaying)
    }

    @Test func `given live Picture in Picture when scrubbing begins then the floating stream keeps playing`() async throws {
        // given
        let source = CameraStreamSource(url: URL(fileURLWithPath: "/unused-live-stream.m3u8"), headers: [:])
        let sut = makeViewModel(segments: [], startingAt: now, liveSource: source)
        await sut.loadIfNeeded()
        let livePlayback = try #require(sut.livePlayback)
        livePlayback.setPictureInPictureActive(true)
        defer {
            livePlayback.setPictureInPictureActive(false)
            livePlayback.stop()
        }

        // when
        sut.beginScrub()

        // then
        #expect(sut.livePlayback == nil)
        #expect(livePlayback.isPlaying)
    }

    @Test func `given live Picture in Picture when a scrub settles at the live edge then inline playback rejoins the floating stream`() async throws {
        // given
        let source = CameraStreamSource(url: URL(fileURLWithPath: "/unused-live-stream.m3u8"), headers: [:])
        let sut = makeViewModel(segments: [], startingAt: now, liveSource: source)
        await sut.loadIfNeeded()
        let floatingPlayback = try #require(sut.livePlayback)
        floatingPlayback.setPictureInPictureActive(true)
        defer {
            floatingPlayback.setPictureInPictureActive(false)
            sut.stopLivePlayback()
        }

        // when
        sut.beginScrub()
        sut.scrub(to: now)
        await sut.endScrub()

        // then
        #expect(sut.livePlayback === floatingPlayback)
    }

    @Test func `given failed live playback when retrying through go live then a fresh item starts loading`() async throws {
        // given
        let source = CameraStreamSource(url: URL(fileURLWithPath: "/unused-live-stream.m3u8"), headers: [:])
        let sut = makeViewModel(segments: [], startingAt: now, liveSource: source)
        await sut.loadIfNeeded()
        guard case .live(let player) = sut.display else {
            Issue.record("Expected live playback")
            return
        }
        let failed = try #require(player.currentItem)
        NotificationCenter.default.post(name: AVPlayerItem.failedToPlayToEndTimeNotification, object: failed)

        // when
        await sut.goLive()

        // then
        #expect(player.currentItem !== failed)
        #expect(sut.state.slot == .loading)
        #expect(sut.isPlaying)
        #expect(sut.state.isPlayable)
    }

    @Test func `given live playback when paused and resumed then the owner follows both actions`() async throws {
        // given
        let fixture = try #require(Bundle.module.url(forResource: "recording", withExtension: "mp4", subdirectory: "Fixtures"))
        let source = CameraStreamSource(url: fixture, headers: [:])
        let sut = makeViewModel(segments: [], startingAt: now, liveSource: source)
        await sut.loadIfNeeded()
        try #require(sut.state.isLive)
        try #require(sut.isPlaying)

        // when
        sut.togglePlayPause()
        let wasPaused = !sut.isPlaying
        sut.togglePlayPause()

        // then
        #expect(wasPaused)
        #expect(sut.isPlaying)
        #expect(sut.state.slot == .loading)
    }

    @Test func `given live playback when its item fails then the detail reports a stopped unavailable stream`() async throws {
        // given
        let source = CameraStreamSource(url: URL(fileURLWithPath: "/unused-live-stream.m3u8"), headers: [:])
        let sut = makeViewModel(segments: [], startingAt: now, liveSource: source)
        await sut.loadIfNeeded()
        guard case .live(let player) = sut.display else {
            Issue.record("Expected live playback")
            return
        }
        let item = try #require(player.currentItem)

        // when
        NotificationCenter.default.post(name: AVPlayerItem.failedToPlayToEndTimeNotification, object: item)

        // then
        #expect(sut.state.slot == .liveStreamFailed)
        #expect(!sut.state.isPlaying)
        #expect(!sut.state.isPlayable)
    }

    @Test func `given nothing loaded yet then the slot is loading`() {
        // given - when
        let sut = makeViewModel(segments: fullHour(from: 3600))

        // then
        #expect(sut.state.slot == .loading)
    }

    @Test func `given footage when loading then the slot holds the picture`() async {
        // given
        let sut = makeViewModel(segments: fullHour(from: 3600))

        // when
        await sut.loadIfNeeded()

        // then
        #expect(sut.state.slot == .footage)
    }

    @Test func `given a live stream at the live edge when loading then the slot waits for playback`() async {
        // given
        let source = CameraStreamSource(url: URL(fileURLWithPath: "/unused-live-stream.m3u8"), headers: [:])
        let sut = makeViewModel(segments: [], startingAt: now, liveSource: source)

        // when
        await sut.loadIfNeeded()

        // then
        #expect(sut.state.slot == .loading)
    }

    @Test func `given a playhead inside a gap when loading then the slot holds no footage`() async {
        // given — the hour plays, but nothing was recorded under the playhead
        let sut = makeViewModel(segments: [segment(from: 3600, to: 3900)])

        // when
        await sut.loadIfNeeded()

        // then
        #expect(sut.state.slot == .noFootage)
    }

    @Test func `given a window with no footage when loading then the slot holds no footage`() async {
        // given
        let sut = makeViewModel(segments: [])

        // when
        await sut.loadIfNeeded()

        // then
        #expect(sut.state.slot == .noFootage)
    }

    @Test func `given a failing repository when loading then the slot reports the failure`() async {
        // given
        let sut = makeViewModel(repository: FakeCameraRecordingsRepository(.failure(.serverUnavailable)))

        // when
        await sut.loadIfNeeded()

        // then
        #expect(sut.state.slot == .failed)
    }

    @Test func `given preview material when scrubbing through a gap then the slot keeps the preview picture`() async {
        // given — footage only in the first five minutes, but a preview clip covers the whole hour
        let preview = PreviewClip(
            camera: camera.name,
            range: TimeRange(start: at(3600), end: at(7200)),
            path: "/preview.mp4"
        )
        let sut = makeViewModel(
            segments: [segment(from: 3600, to: 3900)],
            startingAt: at(3700),
            previews: FakeCameraPreviewProvider(clips: [preview])
        )
        await sut.loadIfNeeded()

        // when — the drag runs into the gap
        sut.beginScrub()
        sut.scrub(to: at(6000))

        // then — the low-resolution picture is up, so the card stays
        #expect(!sut.hasFootage)
        #expect(sut.state.slot == .footage)
    }
}

@MainActor
struct RecordingFastForwardAcceptanceTests {

    @Test func `given a paused recording when selecting four times speed then it opens a bounded window at the same instant and stays paused`() async {
        // given
        let scenario = Scenario(segments: fullHour(from: 3600), startingAt: at(5000))
        await scenario.sut.loadIfNeeded()
        scenario.sut.togglePlayPause()

        // when
        scenario.sut.select(.fourX)
        for _ in 0..<100 where scenario.recordings.fetchCount < 2 {
            await Task.yield()
        }

        // then
        #expect(scenario.recordings.fetchCount == 2)
        #expect(scenario.recordings.lastWindow == TimeRange(start: at(4920), end: at(5040)))
        #expect(scenario.sut.instant == at(5000))
        #expect(!scenario.sut.isPlaying)
    }

    @Test(arguments: [PlaybackSpeed.oneX, .twoX])
    func `given fast forward when selecting a low speed then the hour source is restored at the same instant`(speed: PlaybackSpeed) async throws {
        // given
        let scenario = Scenario(segments: fullHour(from: 3600), startingAt: at(5000))
        let fixture = try #require(Bundle.module.url(forResource: "recording", withExtension: "mp4", subdirectory: "Fixtures"))
        scenario.recordings.clipsResult = .success([
            RecordingClip(
                source: CameraStreamSource(url: fixture, headers: [:]),
                range: TimeRange(start: at(5000), end: at(5002)),
                sourceOffset: 0,
                duration: 2
            ),
        ])
        await scenario.sut.loadIfNeeded()
        scenario.sut.togglePlayPause()
        scenario.sut.select(.fourX)
        for _ in 0..<10_000 {
            if case let .ready(player) = scenario.sut.display, player.currentItem?.asset is AVComposition { break }
            await Task.yield()
        }

        // when
        scenario.sut.select(speed)
        for _ in 0..<10_000 {
            if scenario.recordings.fetchCount >= 3,
               case let .ready(player) = scenario.sut.display,
               (player.currentItem?.asset as? AVURLAsset)?.url == scenario.recordings.source.url { break }
            await Task.yield()
        }

        // then
        #expect(scenario.recordings.fetchCount == 3)
        #expect(scenario.recordings.lastWindow == TimeRange(start: at(3600), end: at(7200)))
        #expect(scenario.sut.instant == at(5000))
        #expect(!scenario.sut.isPlaying)
        guard case let .ready(player) = scenario.sut.display else {
            Issue.record("Expected the hour recording to be ready")
            return
        }
        let asset = try #require(player.currentItem?.asset as? AVURLAsset)
        #expect(asset.url == scenario.recordings.source.url)
    }

    @Test func `given a pending fast forward request when a newer low speed is selected then the late result cannot replace the hour source`() async throws {
        // given
        let scenario = Scenario(segments: fullHour(from: 3600), startingAt: at(5000))
        let fixture = try #require(Bundle.module.url(forResource: "recording", withExtension: "mp4", subdirectory: "Fixtures"))
        scenario.recordings.clipsResult = .success([
            RecordingClip(
                source: CameraStreamSource(url: fixture, headers: [:]),
                range: TimeRange(start: at(5000), end: at(5002)),
                sourceOffset: 0,
                duration: 2
            ),
        ])
        await scenario.sut.loadIfNeeded()
        scenario.sut.togglePlayPause()
        let gate = Gate()
        scenario.recordings.onSegments = { call in
            if call == 2 { await gate.wait() }
        }
        scenario.sut.select(.fourX)
        for _ in 0..<10_000 where scenario.recordings.fetchCount < 2 {
            await Task.yield()
        }

        // when
        scenario.sut.select(.twoX)
        await gate.open()
        for _ in 0..<10_000 { await Task.yield() }

        // then
        #expect(scenario.recordings.fetchCount >= 2)
        #expect(scenario.sut.speed == .twoX)
        #expect(scenario.sut.instant == at(5000))
        #expect(!scenario.sut.isPlaying)
        guard case let .ready(player) = scenario.sut.display else {
            Issue.record("Expected the hour recording to remain ready")
            return
        }
        let asset = try #require(player.currentItem?.asset as? AVURLAsset)
        #expect(asset.url == scenario.recordings.source.url)
    }

    @Test(.timeLimit(.minutes(1)))
    func `given loaded four times footage when selecting eight times speed then the same media item is reused`() async throws {
        // given
        let scenario = Scenario(segments: fullHour(from: 3600), startingAt: at(5000))
        let fixture = try #require(Bundle.module.url(forResource: "recording", withExtension: "mp4", subdirectory: "Fixtures"))
        scenario.recordings.clipsResult = .success([
            RecordingClip(
                source: CameraStreamSource(url: fixture, headers: [:]),
                range: TimeRange(start: at(5000), end: at(5002)),
                sourceOffset: 0,
                duration: 2
            ),
        ])
        await scenario.sut.loadIfNeeded()
        scenario.sut.togglePlayPause()
        scenario.sut.select(.fourX)
        try await waitForLoadingToFinish(scenario.sut)
        guard case let .ready(player) = scenario.sut.display else {
            Issue.record("Expected the fast forward recording to be ready")
            return
        }
        let item = try #require(player.currentItem)
        let fetches = scenario.recordings.fetchCount

        // when
        scenario.sut.select(.eightX)
        for _ in 0..<100 { await Task.yield() }

        // then
        #expect(item.asset is AVComposition)
        #expect(fetches == 2)
        #expect(scenario.recordings.fetchCount == fetches)
        #expect(scenario.sut.speed == .eightX)
        #expect(!scenario.sut.isPlaying)
        guard case let .ready(currentPlayer) = scenario.sut.display else {
            Issue.record("Expected the loaded recording to remain ready")
            return
        }
        #expect(currentPlayer.currentItem === item)
    }

    @Test func `given a pending fast forward source when seeking inside its window then it settles on the new instant with a ready composition`() async throws {
        // given
        let scenario = Scenario(segments: fullHour(from: 3600), startingAt: at(5000))
        let fixture = try #require(Bundle.module.url(forResource: "recording", withExtension: "mp4", subdirectory: "Fixtures"))
        let source = CameraStreamSource(url: fixture, headers: [:])
        scenario.recordings.clipsResult = .success([
            RecordingClip(source: source, range: TimeRange(start: at(5000), end: at(5002)), sourceOffset: 0, duration: 2),
            RecordingClip(source: source, range: TimeRange(start: at(5010), end: at(5012)), sourceOffset: 0, duration: 2),
        ])
        await scenario.sut.loadIfNeeded()
        let gate = Gate()
        scenario.recordings.onSegments = { call in
            if call == 2 { await gate.wait() }
        }
        scenario.sut.select(.fourX)
        for _ in 0..<10_000 where scenario.recordings.fetchCount < 2 {
            await Task.yield()
        }

        // when
        await scenario.sut.seek(to: at(5010))
        await gate.open()
        for _ in 0..<10_000 {
            if case let .ready(player) = scenario.sut.display, player.currentItem?.asset is AVComposition { break }
            await Task.yield()
        }

        // then
        #expect(scenario.sut.instant == at(5010))
        #expect(scenario.sut.speed == .fourX)
        guard case let .ready(player) = scenario.sut.display else {
            Issue.record("Expected the seek to settle on a ready fast forward recording")
            return
        }
        #expect(player.currentItem?.asset is AVComposition)
    }

    @Test func `given a paused playhead in a recording gap when switching to fast forward and back then the gap instant is preserved`() async throws {
        // given
        let scenario = Scenario(
            segments: [segment(from: 5000, to: 5002), segment(from: 5010, to: 5012)],
            startingAt: at(5000)
        )
        let fixture = try #require(Bundle.module.url(forResource: "recording", withExtension: "mp4", subdirectory: "Fixtures"))
        let source = CameraStreamSource(url: fixture, headers: [:])
        scenario.recordings.clipsResult = .success([
            RecordingClip(source: source, range: TimeRange(start: at(5000), end: at(5002)), sourceOffset: 0, duration: 2),
            RecordingClip(source: source, range: TimeRange(start: at(5010), end: at(5012)), sourceOffset: 0, duration: 2),
        ])
        await scenario.sut.loadIfNeeded()
        scenario.sut.togglePlayPause()
        await scenario.sut.seek(to: at(5005))

        // when
        scenario.sut.select(.fourX)
        for _ in 0..<10_000 {
            if case let .ready(player) = scenario.sut.display, player.currentItem?.asset is AVComposition { break }
            await Task.yield()
        }
        scenario.sut.select(.oneX)
        for _ in 0..<10_000 {
            if scenario.recordings.fetchCount >= 3,
               case let .ready(player) = scenario.sut.display,
               (player.currentItem?.asset as? AVURLAsset)?.url == scenario.recordings.source.url { break }
            await Task.yield()
        }

        // then
        #expect(scenario.recordings.fetchCount == 3)
        #expect(scenario.sut.instant == at(5005))
        #expect(!scenario.sut.hasFootage)
        #expect(!scenario.sut.isPlaying)
    }

    @Test func `given fast forward footage followed by empty windows when playback advances then it continues on the next recorded window`() async throws {
        // given
        let scenario = Scenario(segments: fullHour(from: 3600), startingAt: at(5000))
        let fixture = try #require(Bundle.module.url(forResource: "recording", withExtension: "mp4", subdirectory: "Fixtures"))
        let source = CameraStreamSource(url: fixture, headers: [:])
        scenario.recordings.clipsForWindow = { window in
            if window.contains(at(5000)) {
                return .success([
                    RecordingClip(source: source, range: TimeRange(start: at(5000), end: at(5002)), sourceOffset: 0, duration: 2),
                ])
            }
            if window.contains(at(5280)) {
                return .success([
                    RecordingClip(source: source, range: TimeRange(start: at(5280), end: at(5282)), sourceOffset: 0, duration: 2),
                ])
            }
            return .success([])
        }
        await scenario.sut.loadIfNeeded()
        scenario.sut.select(.fourX)
        for _ in 0..<10_000 {
            if case let .ready(player) = scenario.sut.display, player.currentItem?.asset is AVComposition { break }
            await Task.yield()
        }

        // when
        await scenario.sut.advanceToNextWindow()

        // then
        #expect(scenario.recordings.lastWindow == TimeRange(start: at(5280), end: at(5400)))
        #expect(scenario.sut.instant == at(5280))
        #expect(scenario.sut.isPlaying)
        guard case let .ready(player) = scenario.sut.display else {
            Issue.record("Expected playback to continue after the empty fast forward windows")
            return
        }
        #expect(player.currentItem?.asset is AVComposition)
    }

    @Test func `given continuous fast forward footage when playback approaches its end then the following window loads before the current footage ends`() async throws {
        // given
        let scenario = Scenario(segments: fullHour(from: 3600), startingAt: at(4920))
        let fixture = try #require(Bundle.module.url(forResource: "recording", withExtension: "mp4", subdirectory: "Fixtures"))
        let source = CameraStreamSource(url: fixture, headers: [:])
        scenario.recordings.clipsForWindow = { window in
            .success(stride(from: window.start.timeIntervalSince1970, to: window.end.timeIntervalSince1970, by: 2).map { start in
                RecordingClip(source: source, range: TimeRange(start: at(start), end: at(start + 2)), sourceOffset: 0, duration: 2)
            })
        }
        await scenario.sut.loadIfNeeded()
        scenario.sut.togglePlayPause()
        scenario.sut.select(.eightX)
        for _ in 0..<10_000 {
            if case let .ready(player) = scenario.sut.display, player.currentItem?.asset is AVComposition { break }
            await Task.yield()
        }
        guard case let .ready(player) = scenario.sut.display else {
            Issue.record("Expected the current fast forward composition")
            return
        }
        try #require(player.currentItem?.asset is AVComposition)
        let gate = Gate()
        scenario.recordings.onSegments = { call in
            if call == 3 { await gate.wait() }
        }
        scenario.sut.togglePlayPause()
        player.pause()

        // when
        scenario.sut.playbackTimeChanged(to: 119, from: player)
        for _ in 0..<10_000 where scenario.recordings.fetchCount < 3 { await Task.yield() }
        let requestedWindow = scenario.recordings.lastWindow
        scenario.sut.select(.oneX)
        await gate.open()

        // then
        #expect(requestedWindow == TimeRange(start: at(5040), end: at(5160)))
    }

    @Test func `given continuous fast forward footage with a pending following window when the item ends then the last frame stays visible`() async throws {
        // given
        let scenario = Scenario(segments: fullHour(from: 3600), startingAt: at(4920))
        let fixture = try #require(Bundle.module.url(forResource: "recording", withExtension: "mp4", subdirectory: "Fixtures"))
        let source = CameraStreamSource(url: fixture, headers: [:])
        scenario.recordings.clipsForWindow = { window in
            .success(stride(from: window.start.timeIntervalSince1970, to: window.end.timeIntervalSince1970, by: 2).map { start in
                RecordingClip(source: source, range: TimeRange(start: at(start), end: at(start + 2)), sourceOffset: 0, duration: 2)
            })
        }
        await scenario.sut.loadIfNeeded()
        scenario.sut.togglePlayPause()
        scenario.sut.select(.eightX)
        for _ in 0..<10_000 {
            if case let .ready(player) = scenario.sut.display, player.currentItem?.asset is AVComposition { break }
            await Task.yield()
        }
        guard case let .ready(player) = scenario.sut.display else {
            Issue.record("Expected the current fast forward composition")
            return
        }
        try #require(player.currentItem?.asset is AVComposition)
        let gate = Gate()
        scenario.recordings.onSegments = { call in
            if call == 3 { await gate.wait() }
        }
        scenario.sut.togglePlayPause()
        player.pause()
        scenario.sut.playbackTimeChanged(to: 119, from: player)
        for _ in 0..<10_000 where scenario.recordings.fetchCount < 3 { await Task.yield() }
        try #require(scenario.recordings.fetchCount == 3)

        // when
        scenario.sut.playbackTimeChanged(to: 120, from: player)
        let boundarySlot = scenario.sut.state.slot
        scenario.sut.select(.oneX)
        await gate.open()

        // then
        #expect(boundarySlot == .footage)
    }

    @Test func `given a growing following window when playback pauses and recordings arrive then resuming does not skip those recordings`() async throws {
        // given
        let clock = Clock(at(5041))
        let recordings = FakeCameraRecordingsRepository(.success(fullHour(from: 3600)))
        let sut = makeViewModel(repository: recordings, startingAt: at(4920), clock: clock)
        let fixture = try #require(Bundle.module.url(forResource: "recording", withExtension: "mp4", subdirectory: "Fixtures"))
        let source = CameraStreamSource(url: fixture, headers: [:])
        let currentClips = stride(from: 4920.0, to: 5040.0, by: 2).map { start in
            RecordingClip(source: source, range: TimeRange(start: at(start), end: at(start + 2)), sourceOffset: 0, duration: 2)
        }
        recordings.clipsForWindow = { window in .success(window.start == at(4920) ? currentClips : []) }
        await sut.loadIfNeeded()
        sut.togglePlayPause()
        sut.select(.eightX)
        for _ in 0..<10_000 {
            if case let .ready(player) = sut.display, player.currentItem?.asset is AVComposition { break }
            await Task.yield()
        }
        guard case let .ready(player) = sut.display else {
            Issue.record("Expected the current recording composition")
            return
        }
        try #require(player.currentItem?.asset is AVComposition)
        sut.togglePlayPause()
        player.pause()
        sut.playbackTimeChanged(to: 119, from: player)
        for _ in 0..<100 { await Task.yield() }
        sut.togglePlayPause()
        clock.instant = at(5161)
        recordings.clipsForWindow = { window in
            .success(window.start == at(5040) ? [
                RecordingClip(source: source, range: TimeRange(start: at(5040), end: at(5042)), sourceOffset: 0, duration: 2),
            ] : currentClips)
        }

        // when
        sut.togglePlayPause()
        await sut.advanceToNextWindow()

        // then
        #expect(sut.instant == at(5040))
    }

    @Test func `given a pending historical fast forward seek when going live then the late fetch preserves the live player and instant`() async throws {
        // given
        let scenario = Scenario(
            segments: fullHour(from: 3600),
            startingAt: at(5000),
            liveSource: CameraStreamSource(url: URL(filePath: "/unused-live-stream.m3u8"), headers: [:])
        )
        let fixture = try #require(Bundle.module.url(forResource: "recording", withExtension: "mp4", subdirectory: "Fixtures"))
        let source = CameraStreamSource(url: fixture, headers: [:])
        scenario.recordings.clipsResult = .success([
            RecordingClip(source: source, range: TimeRange(start: at(5000), end: at(5002)), sourceOffset: 0, duration: 2),
        ])
        await scenario.sut.loadIfNeeded()
        scenario.sut.togglePlayPause()
        scenario.sut.select(.fourX)
        for _ in 0..<10_000 {
            if case let .ready(player) = scenario.sut.display, player.currentItem?.asset is AVComposition { break }
            await Task.yield()
        }
        scenario.recordings.clipsResult = .success([
            RecordingClip(source: source, range: TimeRange(start: at(5200), end: at(5202)), sourceOffset: 0, duration: 2),
        ])
        let gate = Gate()
        scenario.recordings.onSegments = { call in
            if call == 3 { await gate.wait() }
        }
        let historicalSeek = Task { await scenario.sut.seek(to: at(5200)) }
        for _ in 0..<10_000 where scenario.recordings.fetchCount < 3 { await Task.yield() }

        // when
        await scenario.sut.goLive()
        guard case let .live(livePlayer) = scenario.sut.display else {
            await gate.open()
            await historicalSeek.value
            Issue.record("Expected the live stream before releasing the historical fetch")
            return
        }
        await gate.open()
        await historicalSeek.value

        // then
        #expect(scenario.sut.state.isLive)
        #expect(scenario.sut.instant == now)
        guard case let .live(currentPlayer) = scenario.sut.display else {
            Issue.record("Expected the late historical fetch to preserve live playback")
            return
        }
        #expect(currentPlayer === livePlayer)
        #expect(currentPlayer.currentItem != nil)
    }

    @Test func `given an empty fast forward window with a following fetch pending when scrubbing begins then the late window cannot move the drag instant`() async throws {
        // given
        let scenario = Scenario(segments: fullHour(from: 3600), startingAt: at(5000))
        let fixture = try #require(Bundle.module.url(forResource: "recording", withExtension: "mp4", subdirectory: "Fixtures"))
        let source = CameraStreamSource(url: fixture, headers: [:])
        scenario.recordings.clipsForWindow = { window in
            if window.contains(at(5000)) {
                return .success([
                    RecordingClip(source: source, range: TimeRange(start: at(5000), end: at(5002)), sourceOffset: 0, duration: 2),
                ])
            }
            if window.contains(at(5280)) {
                return .success([
                    RecordingClip(source: source, range: TimeRange(start: at(5280), end: at(5282)), sourceOffset: 0, duration: 2),
                ])
            }
            return .success([])
        }
        await scenario.sut.loadIfNeeded()
        scenario.sut.select(.fourX)
        for _ in 0..<10_000 {
            if case let .ready(player) = scenario.sut.display, player.currentItem?.asset is AVComposition { break }
            await Task.yield()
        }
        let gate = Gate()
        scenario.recordings.onSegments = { call in
            if call == 4 { await gate.wait() }
        }
        let rollover = Task { await scenario.sut.advanceToNextWindow() }
        for _ in 0..<10_000 where scenario.recordings.fetchCount < 4 { await Task.yield() }

        // when
        scenario.sut.beginScrub()
        scenario.sut.scrub(to: at(4900))
        await gate.open()
        await rollover.value

        // then
        #expect(scenario.recordings.fetchCount >= 4)
        #expect(scenario.sut.instant == at(4900))
        #expect(scenario.sut.isScrubbing)
        #expect(!scenario.sut.isPlaying)
    }

    @Test(.timeLimit(.minutes(1)))
    func `given empty fast forward windows behind the playhead when skipping backward then it reaches the preceding recorded window`() async throws {
        // given
        let scenario = Scenario(
            segments: [segment(from: 5038, to: 5040), segment(from: 5280, to: 5282)],
            startingAt: at(5280)
        )
        let fixture = try #require(Bundle.module.url(forResource: "recording", withExtension: "mp4", subdirectory: "Fixtures"))
        let source = CameraStreamSource(url: fixture, headers: [:])
        scenario.recordings.clipsForWindow = { window in
            if window.contains(at(5280)) {
                return .success([
                    RecordingClip(source: source, range: TimeRange(start: at(5280), end: at(5282)), sourceOffset: 0, duration: 2),
                ])
            }
            if window.contains(at(5038)) {
                return .success([
                    RecordingClip(source: source, range: TimeRange(start: at(5038), end: at(5040)), sourceOffset: 0, duration: 2),
                ])
            }
            return .success([])
        }
        await scenario.sut.loadIfNeeded()
        scenario.sut.togglePlayPause()
        scenario.sut.select(.fourX)
        try await waitForLoadingToFinish(scenario.sut)
        guard case let .ready(initialPlayer) = scenario.sut.display else {
            Issue.record("Expected the fast forward recording to be ready before skipping backward")
            return
        }
        try #require(initialPlayer.currentItem?.asset is AVComposition)

        // when
        await scenario.sut.skip(by: -10)

        // then
        #expect(scenario.recordings.lastWindow == TimeRange(start: at(4920), end: at(5040)))
        #expect(scenario.sut.instant == at(5040))
        #expect(scenario.sut.speed == .fourX)
        #expect(!scenario.sut.isPlaying)
        guard case let .ready(player) = scenario.sut.display else {
            Issue.record("Expected the backward skip to reach recorded footage")
            return
        }
        #expect(player.currentItem?.asset is AVComposition)
    }

    @Test func `given a pending fast forward speed fetch when scrubbing begins then the retained load preserves the active drag instant`() async throws {
        // given
        let scenario = Scenario(segments: fullHour(from: 3600), startingAt: at(5000))
        let fixture = try #require(Bundle.module.url(forResource: "recording", withExtension: "mp4", subdirectory: "Fixtures"))
        scenario.recordings.clipsResult = .success([
            RecordingClip(
                source: CameraStreamSource(url: fixture, headers: [:]),
                range: TimeRange(start: at(5000), end: at(5002)),
                sourceOffset: 0,
                duration: 2
            ),
        ])
        await scenario.sut.loadIfNeeded()
        let gate = Gate()
        scenario.recordings.onSegments = { call in
            if call == 2 { await gate.wait() }
        }
        scenario.sut.select(.fourX)
        for _ in 0..<10_000 where scenario.recordings.fetchCount < 2 { await Task.yield() }

        // when
        scenario.sut.beginScrub()
        scenario.sut.scrub(to: at(4900))
        await gate.open()
        for _ in 0..<10_000 {
            if case let .ready(player) = scenario.sut.display, player.currentItem?.asset is AVComposition { break }
            await Task.yield()
        }

        // then
        #expect(scenario.recordings.fetchCount == 2)
        #expect(scenario.sut.instant == at(4900))
        #expect(scenario.sut.isScrubbing)
        #expect(!scenario.sut.isPlaying)
    }

    private actor Gate {
        private var isOpen = false
        private var waiters: [CheckedContinuation<Void, Never>] = []

        func wait() async {
            if isOpen { return }
            await withCheckedContinuation { waiters.append($0) }
        }

        func open() {
            isOpen = true
            for waiter in waiters { waiter.resume() }
            waiters.removeAll()
        }
    }

    @MainActor
    private struct Scenario {
        let recordings: FakeCameraRecordingsRepository
        let sut: RecordingPlayerViewModel

        init(segments: [RecordingSegment], startingAt instant: Date, liveSource: CameraStreamSource? = nil) {
            recordings = FakeCameraRecordingsRepository(.success(segments))
            sut = makeViewModel(repository: recordings, startingAt: instant, liveSource: liveSource)
        }
    }
}

// MARK: - Helpers

@MainActor
private func waitForLoadingToFinish(_ sut: RecordingPlayerViewModel) async throws {
    let loading = Observations {
        switch sut.display {
        case .loading: true
        case .ready, .live, .noFootage, .failed: false
        }
    }
    for await isLoading in loading {
        try Task.checkCancellation()
        if !isLoading { return }
    }
    try Task.checkCancellation()
}

private func at(_ seconds: TimeInterval) -> Date { Date(timeIntervalSince1970: seconds) }

private let now = at(7300)

private let camera = Camera(name: CameraName("driveway"), friendlyName: "Driveway", isEnabled: true, streamNames: ["driveway"])

/// A clock a test can wind forward. Playback of the in-progress hour behaves differently as the
/// present moves, and a frozen clock hides that entirely — so anything touching the live edge
/// drives one of these instead of the fixed `now`.
@MainActor
private final class Clock {
    var instant: Date

    init(_ instant: Date) {
        self.instant = instant
    }
}

private func segment(from start: TimeInterval, to end: TimeInterval) -> RecordingSegment {
    RecordingSegment(range: TimeRange(start: at(start), end: at(end)), duration: end - start)
}

/// Unbroken footage in five-minute segments — short enough that the server would serve every one
/// of them (it drops anything reaching ten minutes), so the whole span is playable.
private func footage(from start: TimeInterval, to end: TimeInterval) -> [RecordingSegment] {
    stride(from: start, to: end, by: 300).map { segment(from: $0, to: min($0 + 300, end)) }
}

private func fullHour(from start: TimeInterval) -> [RecordingSegment] {
    footage(from: start, to: start + 3600)
}

/// Unbroken footage spanning both the window under test and the one after it, so a swap has
/// something to play on the other side.
private let twoHours = fullHour(from: 3600) + fullHour(from: 7200)

/// Two markers on the loaded hour — one alert, one detection — plus a little motion, so the jump
/// buttons and the active-marker badge have something to find.
private let activity = DayTimeline(
    markers: [
        ReviewMarker(camera: CameraName("driveway"), start: at(3800), end: at(3860), severity: .detection, label: "Motion"),
        ReviewMarker(camera: CameraName("driveway"), start: at(5000), end: at(5060), severity: .alert, label: "Alert"),
    ],
    motion: [MotionBucket(time: at(3800), intensity: 40)],
    gaps: []
)

@MainActor
private func makeViewModel(
    repository: FakeCameraRecordingsRepository,
    overlays: FakeCameraDayTimelineRepository = FakeCameraDayTimelineRepository(
        .success(DayTimeline(markers: [], motion: [], gaps: []))
    ),
    startingAt instant: Date = at(5000),
    clock: Clock? = nil,
    liveSource: CameraStreamSource? = nil,
    previews: FakeCameraPreviewProvider = FakeCameraPreviewProvider(),
    exports: FakeExportsRepository = FakeExportsRepository(.success([])),
    startMode: RecordingPlayerViewModel.StartMode = .automatic,
    playbackMute: PlaybackMute = PlaybackMute()
) -> RecordingPlayerViewModel {
    let getPreviews = GetCameraPreviews(provider: previews)
    return RecordingPlayerViewModel(
        camera: camera,
        recordings: GetCameraRecordings(repository: repository),
        getDayTimeline: GetDayTimeline(repository: overlays),
        createExport: CreateExport(repository: exports),
        getExport: GetExport(repository: exports),
        filmstrip: RecordingFilmstripStore(
            camera: camera.name,
            previews: getPreviews,
            imageLoader: FakePreviewImageLoader()
        ),
        scrubPreview: PreviewTileViewModel(
            camera: camera,
            previews: getPreviews,
            recordings: GetCameraRecordings(repository: repository),
            imageLoader: FakePreviewImageLoader()
        ),
        liveSource: liveSource,
        now: { clock?.instant ?? now },
        startingAt: instant,
        days: 2,
        startMode: startMode,
        playbackMute: playbackMute
    )
}

@MainActor
private func makeViewModel(
    segments: [RecordingSegment],
    overlays: FakeCameraDayTimelineRepository = FakeCameraDayTimelineRepository(
        .success(DayTimeline(markers: [], motion: [], gaps: []))
    ),
    startingAt instant: Date = at(5000),
    clock: Clock? = nil,
    liveSource: CameraStreamSource? = nil,
    previews: FakeCameraPreviewProvider = FakeCameraPreviewProvider()
) -> RecordingPlayerViewModel {
    makeViewModel(
        repository: FakeCameraRecordingsRepository(.success(segments)),
        overlays: overlays,
        startingAt: instant,
        clock: clock,
        liveSource: liveSource,
        previews: previews
    )
}

private func isReady(_ display: RecordingPlayerViewModel.Display) -> Bool {
    if case .ready = display { return true }
    return false
}

private func isNoFootage(_ display: RecordingPlayerViewModel.Display) -> Bool {
    if case .noFootage = display { return true }
    return false
}

private func isFailed(_ display: RecordingPlayerViewModel.Display) -> Bool {
    if case .failed = display { return true }
    return false
}

private func isLive(_ display: RecordingPlayerViewModel.Display) -> Bool {
    if case .live = display { return true }
    return false
}

private func isPreviewClip(_ display: PreviewTileViewModel.Display) -> Bool {
    if case .clip = display { return true }
    return false
}
