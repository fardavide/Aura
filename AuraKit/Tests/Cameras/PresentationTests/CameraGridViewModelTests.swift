import AVFoundation
import Foundation
import Testing

import CamerasDomain
import CamerasEntities
import SettingsDomain
import TestDoubles
@testable import CamerasPresentation
@testable import CommonPlayer

@MainActor
struct CameraGridViewModelTests {

    @Test func `given enabled cameras when loading then the state is loaded`() async {
        // given
        let sut = makeViewModel(.success([enabledCamera("driveway")]))

        // when
        await sut.load()

        // then
        #expect(sut.state == .loaded([enabledCamera("driveway")]))
    }

    @Test func `given no cameras when loading then the state is empty`() async {
        // given
        let sut = makeViewModel(.success([]))

        // when
        await sut.load()

        // then
        #expect(sut.state == .empty)
    }

    @Test func `given a failure when loading then the state carries the error`() async {
        // given
        let sut = makeViewModel(.failure(.notAuthorized))

        // when
        await sut.load()

        // then
        #expect(sut.state == .failed(.notAuthorized))
    }

    @Test func `given a loaded state when loading again then the fresh content is shown`() async {
        // given
        let repository = FakeCamerasRepository(.success([enabledCamera("driveway")]))
        let sut = makeViewModel(repository: repository)
        await sut.load()

        // when
        repository.result = .success([enabledCamera("garage")])
        await sut.load()

        // then
        #expect(sut.state == .loaded([enabledCamera("garage")]))
    }

    @Test func `given a loaded state when a refresh fails then the last good content is kept`() async {
        // given
        let repository = FakeCamerasRepository(.success([enabledCamera("driveway")]))
        let sut = makeViewModel(repository: repository)
        await sut.load()

        // when
        repository.result = .failure(.unreachable)
        await sut.load()

        // then
        #expect(sut.state == .loaded([enabledCamera("driveway")]))
    }

    @Test func `given loaded cameras when the order changes then the grid re-sorts`() async {
        // given
        let settings = FakeSettingsRepository()
        let sut = makeViewModel(
            .success([enabledCamera("attic"), enabledCamera("garage")]),
            settings: settings
        )
        await sut.load()

        // when
        settings.saveCameraOrder([CameraName("garage"), CameraName("attic")])

        // then
        let resorted: CameraGridViewModel.State = .loaded([enabledCamera("garage"), enabledCamera("attic")])
        for _ in 0..<100 where sut.state != resorted {
            await Task.yield()
        }
        #expect(sut.state == resorted)
    }

    @Test func `given reachable cameras when loading then their previews are loaded from the image loader`() async {
        // given
        let loader = FakeCameraImageLoader(image: Data([0x01]))
        let sut = makeViewModel(
            repository: FakeCamerasRepository(.success([enabledCamera("driveway")])), imageLoader: loader
        )

        // when
        await sut.load()

        // then
        #expect(sut.previewImage(for: enabledCamera("driveway")) == Data([0x01]))
        #expect(loader.requested == [CameraName("driveway")])
    }

    // MARK: Activity

    @Test func `given active review items when loading then the grid exposes each camera's activity`() async {
        // given
        let activity = CameraActivity(
            camera: CameraName("driveway"), label: "Person", severity: .alert,
            startedAt: Date(timeIntervalSince1970: 1)
        )
        let sut = makeViewModel(
            repository: FakeCamerasRepository(.success([enabledCamera("driveway")])),
            activity: FakeCameraActivityRepository(.success([activity]))
        )

        // when
        await sut.load()

        // then
        #expect(sut.activity(for: enabledCamera("driveway")) == activity)
    }

    @Test func `given the activity fetch fails when loading then the grid still loads without badges`() async {
        // given
        let sut = makeViewModel(
            repository: FakeCamerasRepository(.success([enabledCamera("driveway")])),
            activity: FakeCameraActivityRepository(.failure(.unreachable))
        )

        // when
        await sut.load()

        // then
        #expect(sut.state == .loaded([enabledCamera("driveway")]))
        #expect(sut.activity(for: enabledCamera("driveway")) == nil)
    }

    // MARK: Live / offline counts

    @Test func `given a preview resolves when loading then the camera is not offline`() async {
        // given
        let sut = makeViewModel(
            repository: FakeCamerasRepository(.success([enabledCamera("driveway")])),
            imageLoader: FakeCameraImageLoader(image: Data([0x01]))
        )

        // when
        await sut.load()

        // then
        #expect(sut.offlineCount == 0)
        #expect(sut.isOffline(enabledCamera("driveway")) == false)
    }

    @Test func `given a preview fails to load when loading then the camera is counted offline`() async {
        // given
        let sut = makeViewModel(
            repository: FakeCamerasRepository(.success([enabledCamera("driveway")])),
            imageLoader: FakeCameraImageLoader(image: nil)
        )

        // when
        await sut.load()

        // then
        #expect(sut.offlineCount == 1)
        #expect(sut.isOffline(enabledCamera("driveway")) == true)
    }

    // MARK: Refresh

    @Test func `given loaded cameras when refreshing then the stills are re-fetched`() async {
        // given
        let loader = FakeCameraImageLoader(image: Data([0x01]))
        let sut = makeViewModel(
            repository: FakeCamerasRepository(.success([enabledCamera("driveway")])), imageLoader: loader
        )
        await sut.load()

        // when
        loader.image = Data([0x02])
        await sut.refresh()

        // then
        #expect(sut.previewImage(for: enabledCamera("driveway")) == Data([0x02]))
    }

    // MARK: Preview mode

    @Test func `given paused previews when the still timer ticks then the wall keeps its last image`() async {
        let camera = enabledCamera("driveway")
        let loader = FakeCameraImageLoader(image: Data([0x01]))
        let sut = makeViewModel(repository: FakeCamerasRepository(.success([camera])), imageLoader: loader)
        await sut.load()
        sut.updatePreviewEnvironment(visibleCameraIds: [camera.id], connection: .limited)
        sut.isPreviewPaused = true
        loader.image = Data([0x02])

        await sut.refreshVisiblePreviews(every: .seconds(2))

        #expect(sut.previewImage(for: camera) == Data([0x01]))
    }

    @Test func `given a limited connection when selecting Live then every onscreen camera is requested`() async {
        // given
        let cameras = ["front_door", "driveway", "garden"].map { name in
            Camera(name: CameraName(name), friendlyName: nil, isEnabled: true, streamNames: [name])
        }
        let visibleCameraIds: Set<CameraName> = [CameraName("front_door"), CameraName("driveway")]
        let sut = makeViewModel(.success(cameras))
        await sut.load()
        sut.updatePreviewEnvironment(visibleCameraIds: visibleCameraIds, connection: .limited)

        // when
        sut.selectPreviewMode(.live)

        // then
        #expect(sut.liveCameraIds == visibleCameraIds)
    }

    @Test func `given a limited connection when selecting half-second previews then stills update every half second`() async {
        // given
        let camera = Camera(name: CameraName("garage"), friendlyName: nil, isEnabled: true, streamNames: ["garage"])
        let sut = makeViewModel(.success([camera]))
        await sut.load()
        sut.updatePreviewEnvironment(visibleCameraIds: [camera.id], connection: .limited)

        // when
        sut.selectPreviewMode(.everyHalfSecond)

        // then
        #expect(sut.previewRefreshInterval == .milliseconds(500))
    }

    @Test func `given manual Live on a limited connection when a stream fails then only that camera falls back`() async {
        // given
        let backyard = Camera(name: CameraName("backyard"), friendlyName: nil, isEnabled: true, streamNames: ["backyard"])
        let garage = Camera(name: CameraName("garage"), friendlyName: nil, isEnabled: true, streamNames: ["garage"])
        let sut = makeViewModel(.success([backyard, garage]))
        await sut.load()
        sut.updatePreviewEnvironment(visibleCameraIds: [backyard.id, garage.id], connection: .limited)
        sut.selectPreviewMode(.live)

        // when
        sut.reportLivePreviewFailure(for: garage.id)

        // then
        #expect(sut.liveCameraIds == [backyard.id])
        #expect(sut.previewStatus(for: garage) == .unavailable)
    }

    @Test func `given a live and a failed stream when polling at half a second then only the failed camera fetches a still`() async {
        // given
        let backyard = Camera(name: CameraName("backyard"), friendlyName: nil, isEnabled: true, streamNames: ["backyard"])
        let garage = Camera(name: CameraName("garage"), friendlyName: nil, isEnabled: true, streamNames: ["garage"])
        let imageLoader = FakeCameraImageLoader(image: Data([0x01]))
        let sut = makeViewModel(repository: FakeCamerasRepository(.success([backyard, garage])), imageLoader: imageLoader)
        await sut.load()
        sut.updatePreviewEnvironment(visibleCameraIds: [backyard.id, garage.id], connection: .limited)
        sut.selectPreviewMode(.live)
        sut.reportLivePreviewReady(for: backyard.id)
        sut.reportLivePreviewFailure(for: garage.id)
        let initialRequestCount = imageLoader.requested.count

        // when
        await sut.refreshVisiblePreviews(every: .milliseconds(500))

        // then
        #expect(Array(imageLoader.requested.dropFirst(initialRequestCount)) == [garage.id])
    }

    @Test func `given a failed still when its live stream is ready then the camera is not counted offline`() async {
        // given
        let camera = Camera(name: CameraName("garage"), friendlyName: nil, isEnabled: true, streamNames: ["garage"])
        let sut = makeViewModel(
            repository: FakeCamerasRepository(.success([camera])),
            imageLoader: FakeCameraImageLoader(image: nil)
        )
        await sut.load()
        sut.updatePreviewEnvironment(visibleCameraIds: [camera.id], connection: .limited)
        sut.selectPreviewMode(.live)

        // when
        sut.reportLivePreviewReady(for: camera.id)

        // then
        #expect(sut.offlineCount == 0)
    }

    @Test(arguments: [
        (CameraPreviewConnection.limited, Set<CameraName>(), Duration.seconds(2)),
        (.moderate, Set([CameraName("backyard")]), .milliseconds(500)),
        (.strong, Set([CameraName("backyard")]), .milliseconds(500)),
    ])
    func `given Auto when the connection is assessed then the initial live requests and still cadence follow it`(
        expected: (connection: CameraPreviewConnection, liveCameraIds: Set<CameraName>, refreshInterval: Duration)
    ) async {
        // given
        let cameras = ["backyard", "driveway", "garage"].map { name in
            Camera(name: CameraName(name), friendlyName: nil, isEnabled: true, streamNames: [name])
        }
        let sut = makeViewModel(.success(cameras))
        await sut.load()
        sut.selectPreviewMode(.automatic)

        // when
        sut.updatePreviewEnvironment(visibleCameraIds: Set(cameras.map(\.id)), connection: expected.connection)

        // then
        #expect(sut.liveCameraIds == expected.liveCameraIds)
        #expect(sut.previewRefreshInterval == expected.refreshInterval)
    }

    @Test func `given Auto on a strong connection when the lead stream is ready then only the next stream is admitted`() async {
        // given
        let cameras = ["backyard", "driveway", "garage"].map { name in
            Camera(name: CameraName(name), friendlyName: nil, isEnabled: true, streamNames: [name])
        }
        let sut = makeViewModel(.success(cameras))
        await sut.load()
        sut.selectPreviewMode(.automatic)
        sut.updatePreviewEnvironment(visibleCameraIds: Set(cameras.map(\.id)), connection: .strong)

        // when
        sut.reportLivePreviewReady(for: CameraName("backyard"))

        // then
        #expect(sut.liveCameraIds == [CameraName("backyard"), CameraName("driveway")])
    }

    @Test(arguments: [false, true])
    func `given a connecting or paused preview when opening live detail then the stream survives tile unmount`(
        isPaused: Bool
    ) async throws {
        // given
        let camera = Camera(name: CameraName("garage"), friendlyName: nil, isEnabled: true, streamNames: ["garage"])
        let source = CameraStreamSource(
            url: try #require(URL(string: "aura-test://live/garage.m3u8")),
            headers: ["Authorization": "Basic YXVyYQ=="]
        )
        let sut = makeViewModel(repository: FakeCamerasRepository(.success([camera])), streamSource: source)
        await sut.load()
        sut.selectPreviewMode(.live)
        sut.updatePreviewEnvironment(visibleCameraIds: [camera.id], connection: .strong)
        let item = AVPlayerItem(asset: AVMutableComposition())
        let preview = sut.mountLivePreview(
            LivePlayerModel(
                url: source.url,
                headers: source.headers,
                playbackMute: PlaybackMute(isMuted: true),
                waitForPlayback: { try await Task.sleep(for: $0) },
                makeItem: { _, _ in item }
            ),
            for: camera
        )
        preview.start()
        defer { preview.stop() }
        if isPaused {
            preview.handlePlaybackStatus(.playing, for: item)
            sut.reportLivePreviewReady(for: camera.id)
            sut.isPreviewPaused = true
            preview.togglePlayPause()
        }
        try #require(sut.previewStatus(for: camera) == (isPaused ? .paused : .connecting))
        try #require(preview.state == (isPaused ? .paused : .loading))
        try #require(preview.player.currentItem === item)

        // when
        let borrowed = sut.takeLivePreview(for: camera)
        sut.unmountLivePreview(preview, for: camera.id)

        // then
        #expect(borrowed === preview)
        #expect(preview.player.currentItem === item)
        #expect(preview.isPlaying == !isPaused)
    }

    @Test(arguments: [CameraName("driveway"), CameraName("garage")], [
        LivePlayerModel.State.loading, .playing, .paused,
    ])
    func `given Auto on a strong connection when a secondary stream returns from detail then the tile reuses it muted`(
        cameraId: CameraName,
        playbackState: LivePlayerModel.State
    ) async throws {
        // given
        let cameras = ["backyard", "driveway", "garage"].map { name in
            Camera(name: CameraName(name), friendlyName: nil, isEnabled: true, streamNames: [name])
        }
        let camera = try #require(cameras.first { $0.id == cameraId })
        let visibleCameraIds = Set(cameras.map(\.id))
        let source = CameraStreamSource(
            url: try #require(URL(string: "aura-test://live/\(cameraId.value).m3u8")),
            headers: ["Authorization": "Basic YXVyYQ=="]
        )
        let sut = makeViewModel(repository: FakeCamerasRepository(.success(cameras)), streamSource: source)
        await sut.load()
        sut.selectPreviewMode(.automatic)
        sut.updatePreviewEnvironment(visibleCameraIds: visibleCameraIds, connection: .strong)
        for precedingCamera in cameras.prefix(while: { $0.id != cameraId }) {
            sut.reportLivePreviewReady(for: precedingCamera.id)
        }
        let item = AVPlayerItem(asset: AVMutableComposition())
        let preview = sut.mountLivePreview(
            LivePlayerModel(
                url: source.url,
                headers: source.headers,
                playbackMute: PlaybackMute(isMuted: true),
                waitForPlayback: { try await Task.sleep(for: $0) },
                makeItem: { _, _ in item }
            ),
            for: camera
        )
        preview.start()
        defer { preview.stop() }
        if playbackState != .loading {
            preview.handlePlaybackStatus(.playing, for: item)
            sut.reportLivePreviewReady(for: cameraId)
        }
        if playbackState == .paused {
            sut.isPreviewPaused = true
            preview.togglePlayPause()
        }
        let borrowed = try #require(sut.takeLivePreview(for: camera))
        try #require(borrowed === preview)
        try #require(borrowed.useStartedPlayback(url: source.url, headers: source.headers, mute: PlaybackMute()))
        try #require(!borrowed.player.isMuted)

        // when
        sut.unmountLivePreview(preview, for: cameraId)
        sut.reportLivePreviewStopped(for: cameraId)
        sut.updatePreviewEnvironment(visibleCameraIds: [], connection: .strong)
        sut.finishLivePreviewHandoff()
        sut.updatePreviewEnvironment(visibleCameraIds: visibleCameraIds, connection: .strong)

        // then
        let returningSource = sut.livePreviewSource(for: camera)
        let resumedSource = try #require(returningSource, "The returning tile needs a live source to mount its player")
        let returned = sut.mountLivePreview(
            LivePlayerModel(url: resumedSource.url, headers: resumedSource.headers), for: camera
        )
        #expect(returned === borrowed)
        #expect(returned.player.currentItem === item)
        #expect(returned.player.isMuted)
        #expect(returned.state == playbackState)
        #expect(sut.livePreviewSource(for: camera) == source)
    }

    @Test func `given Auto on a strong connection when a secondary stream starts buffering then only the lead stays live`() async {
        // given
        let cameras = ["backyard", "driveway", "garage"].map { name in
            Camera(name: CameraName(name), friendlyName: nil, isEnabled: true, streamNames: [name])
        }
        let sut = makeViewModel(.success(cameras))
        await sut.load()
        sut.selectPreviewMode(.automatic)
        sut.updatePreviewEnvironment(visibleCameraIds: Set(cameras.map(\.id)), connection: .strong)
        sut.reportLivePreviewReady(for: CameraName("backyard"))
        sut.reportLivePreviewReady(for: CameraName("driveway"))

        // when
        sut.reportLivePreviewBuffering(for: CameraName("driveway"))

        // then
        #expect(sut.liveCameraIds == [CameraName("backyard")])
    }

    @Test func `given Auto backed off after a lead stream stalled when that stream fails then the next camera is requested`() async {
        // given
        let cameras = ["backyard", "driveway", "garage"].map { name in
            Camera(name: CameraName(name), friendlyName: nil, isEnabled: true, streamNames: [name])
        }
        let sut = makeViewModel(.success(cameras))
        await sut.load()
        sut.selectPreviewMode(.automatic)
        sut.updatePreviewEnvironment(visibleCameraIds: Set(cameras.map(\.id)), connection: .strong)
        sut.reportLivePreviewReady(for: CameraName("backyard"))
        sut.reportLivePreviewReady(for: CameraName("driveway"))
        sut.reportLivePreviewBuffering(for: CameraName("backyard"))

        // when
        sut.reportLivePreviewFailure(for: CameraName("backyard"))

        // then
        #expect(sut.liveCameraIds == [CameraName("driveway")])
    }

    // MARK: Groups & filtering

    @Test func `given groups when loading then they are exposed sorted by order`() async {
        // given
        let sut = makeViewModel(
            repository: FakeCamerasRepository(.success([enabledCamera("driveway")])),
            groups: FakeCameraGroupsRepository([
                group("Indoor", ["kitchen"], order: 1),
                group("Outdoor", ["driveway"], order: 0),
            ])
        )

        // when
        await sut.load()

        // then
        #expect(sut.groups.map(\.name) == ["Outdoor", "Indoor"])
    }

    @Test func `given a selected group when reading visible cameras then only its members show`() async {
        // given
        let sut = makeViewModel(
            repository: FakeCamerasRepository(.success([enabledCamera("driveway"), enabledCamera("kitchen")])),
            groups: FakeCameraGroupsRepository([group("Indoor", ["kitchen"])])
        )
        await sut.load()

        // when
        sut.selectGroup("Indoor")

        // then
        #expect(sut.visibleCameras.map(\.name) == [CameraName("kitchen")])
    }

    @Test func `given no group selected when reading visible cameras then all show`() async {
        // given
        let sut = makeViewModel(
            repository: FakeCamerasRepository(.success([enabledCamera("driveway"), enabledCamera("kitchen")]))
        )
        await sut.load()

        // then
        #expect(sut.visibleCameras.count == 2)
    }

    @Test func `given a selected group no longer present when reading visible cameras then all show`() async {
        // given
        let sut = makeViewModel(
            repository: FakeCamerasRepository(.success([enabledCamera("driveway"), enabledCamera("kitchen")]))
        )
        await sut.load()

        // when — a group that isn't in the loaded set
        sut.selectGroup("Removed")

        // then
        #expect(sut.visibleCameras.count == 2)
    }

    // MARK: Right Now

    @Test func `given an alert and a detection when reading right now then the alert wins`() async {
        // given
        let sut = makeViewModel(
            repository: FakeCamerasRepository(.success([enabledCamera("driveway"), enabledCamera("front_door")])),
            activity: FakeCameraActivityRepository(.success([
                activity("driveway", label: "Car", severity: .detection, startedAt: 200),
                activity("front_door", label: "Person", severity: .alert, startedAt: 100),
            ]))
        )

        // when
        await sut.load()

        // then
        #expect(sut.rightNow?.camera.name == CameraName("front_door"))
        #expect(sut.rightNow?.severity == .alert)
        #expect(sut.rightNow?.label == "Person")
    }

    @Test func `given two detections when reading right now then the most recent wins`() async {
        // given
        let sut = makeViewModel(
            repository: FakeCamerasRepository(.success([enabledCamera("driveway"), enabledCamera("garage")])),
            activity: FakeCameraActivityRepository(.success([
                activity("driveway", label: "Car", severity: .detection, startedAt: 100),
                activity("garage", label: "Dog", severity: .detection, startedAt: 200),
            ]))
        )

        // when
        await sut.load()

        // then
        #expect(sut.rightNow?.camera.name == CameraName("garage"))
    }

    @Test func `given no activity when reading right now then it is quiet`() async {
        // given
        let sut = makeViewModel(repository: FakeCamerasRepository(.success([enabledCamera("driveway")])))

        // when
        await sut.load()

        // then
        #expect(sut.rightNow == nil)
    }

    // MARK: Hero

    @Test func `given an alert and a detection when reading the hero camera then the alerting camera is the hero`() async {
        // given
        let sut = makeViewModel(
            repository: FakeCamerasRepository(.success([enabledCamera("driveway"), enabledCamera("front_door")])),
            activity: FakeCameraActivityRepository(.success([
                activity("driveway", label: "Car", severity: .detection, startedAt: 200),
                activity("front_door", label: "Person", severity: .alert, startedAt: 100),
            ]))
        )

        // when
        await sut.load()

        // then
        #expect(sut.heroCamera?.name == CameraName("front_door"))
    }

    @Test func `given only detections when reading the hero camera then the first camera is the hero`() async {
        // given
        let sut = makeViewModel(
            repository: FakeCamerasRepository(.success([enabledCamera("driveway"), enabledCamera("garage")])),
            activity: FakeCameraActivityRepository(.success([
                activity("garage", label: "Dog", severity: .detection, startedAt: 200),
            ]))
        )

        // when
        await sut.load()

        // then — pins the difference from `rightNow`, which *would* pick `garage` (its only activity)
        #expect(sut.heroCamera?.name == CameraName("driveway"))
    }

    @Test func `given no activity when reading the hero camera then the first camera is the hero`() async {
        // given
        let sut = makeViewModel(
            repository: FakeCamerasRepository(.success([enabledCamera("driveway"), enabledCamera("garage")]))
        )

        // when
        await sut.load()

        // then
        #expect(sut.heroCamera?.name == CameraName("driveway"))
    }

    @Test func `given two alerts when reading the hero camera then the most recent one wins`() async {
        // given
        let sut = makeViewModel(
            repository: FakeCamerasRepository(.success([enabledCamera("driveway"), enabledCamera("front_door")])),
            activity: FakeCameraActivityRepository(.success([
                activity("driveway", label: "Person", severity: .alert, startedAt: 100),
                activity("front_door", label: "Person", severity: .alert, startedAt: 200),
            ]))
        )

        // when
        await sut.load()

        // then
        #expect(sut.heroCamera?.name == CameraName("front_door"))
    }

    @Test func `given a selected group when reading the hero camera then an alert outside the group is ignored`() async {
        // given
        let sut = makeViewModel(
            repository: FakeCamerasRepository(.success([enabledCamera("driveway"), enabledCamera("front_door")])),
            activity: FakeCameraActivityRepository(.success([
                activity("front_door", label: "Person", severity: .alert, startedAt: 100),
            ])),
            groups: FakeCameraGroupsRepository([group("Outdoor", ["driveway"])])
        )
        await sut.load()

        // when
        sut.selectGroup("Outdoor")

        // then
        #expect(sut.heroCamera?.name == CameraName("driveway"))
    }

    @Test func `given no cameras when reading the hero camera then there is none`() async {
        // given
        let sut = makeViewModel(repository: FakeCamerasRepository(.success([])))

        // when
        await sut.load()

        // then
        #expect(sut.heroCamera == nil)
    }

    @Test func `given an alert when reading the wall cameras then the hero leads and the rest keep their order`() async {
        // given
        let sut = makeViewModel(
            repository: FakeCamerasRepository(.success([
                enabledCamera("driveway"), enabledCamera("front_door"), enabledCamera("garage"),
            ])),
            activity: FakeCameraActivityRepository(.success([
                activity("front_door", label: "Person", severity: .alert, startedAt: 100),
            ]))
        )

        // when
        await sut.load()

        // then
        #expect(sut.wallCameras.map(\.name) == [
            CameraName("front_door"), CameraName("driveway"), CameraName("garage"),
        ])
    }

    @Test func `given the dynamic order is off when an alert arrives then the first camera stays the hero`() async {
        // given
        let settings = FakeSettingsRepository()
        settings.savedDynamicCameraOrder = false
        let sut = makeViewModel(
            repository: FakeCamerasRepository(.success([enabledCamera("driveway"), enabledCamera("front_door")])),
            settings: settings,
            activity: FakeCameraActivityRepository(.success([
                activity("front_door", label: "Person", severity: .alert, startedAt: 100),
            ]))
        )

        // when
        await sut.load()

        // then
        #expect(sut.heroCamera?.name == CameraName("driveway"))
    }

    @Test func `given the dynamic order is off when an alert arrives then the wall keeps the saved order`() async {
        // given
        let settings = FakeSettingsRepository()
        settings.savedDynamicCameraOrder = false
        let sut = makeViewModel(
            repository: FakeCamerasRepository(.success([
                enabledCamera("driveway"), enabledCamera("front_door"), enabledCamera("garage"),
            ])),
            settings: settings,
            activity: FakeCameraActivityRepository(.success([
                activity("front_door", label: "Person", severity: .alert, startedAt: 100),
            ]))
        )

        // when
        await sut.load()

        // then
        #expect(sut.wallCameras.map(\.name) == [
            CameraName("driveway"), CameraName("front_door"), CameraName("garage"),
        ])
    }

    @Test func `given a loaded wall when the dynamic order is turned off then the hero returns to the first camera`() async {
        // given
        let settings = FakeSettingsRepository()
        let sut = makeViewModel(
            repository: FakeCamerasRepository(.success([enabledCamera("driveway"), enabledCamera("front_door")])),
            settings: settings,
            activity: FakeCameraActivityRepository(.success([
                activity("front_door", label: "Person", severity: .alert, startedAt: 100),
            ]))
        )
        await sut.load()
        #expect(sut.heroCamera?.name == CameraName("front_door"))

        // when
        settings.saveDynamicCameraOrder(false)

        // then
        for _ in 0..<100 where sut.heroCamera?.name != CameraName("driveway") {
            await Task.yield()
        }
        #expect(sut.heroCamera?.name == CameraName("driveway"))
    }

    @Test func `given the dynamic order is off when reading right now then the alert is still reported`() async {
        // given
        let settings = FakeSettingsRepository()
        settings.savedDynamicCameraOrder = false
        let sut = makeViewModel(
            repository: FakeCamerasRepository(.success([enabledCamera("driveway"), enabledCamera("front_door")])),
            settings: settings,
            activity: FakeCameraActivityRepository(.success([
                activity("front_door", label: "Person", severity: .alert, startedAt: 100),
            ]))
        )

        // when
        await sut.load()

        // then — the preference reorders the wall; it never hides what is happening
        #expect(sut.rightNow?.camera.name == CameraName("front_door"))
    }

    @Test func `given a selected group when reading the wall cameras then only its members are listed`() async {
        // given
        let sut = makeViewModel(
            repository: FakeCamerasRepository(.success([enabledCamera("driveway"), enabledCamera("kitchen")])),
            groups: FakeCameraGroupsRepository([group("Indoor", ["kitchen"])])
        )
        await sut.load()

        // when
        sut.selectGroup("Indoor")

        // then
        #expect(sut.wallCameras.map(\.name) == [CameraName("kitchen")])
    }

    // MARK: Chips

    @Test func `given today's events when reading the today chip then it counts them`() async {
        // given
        let sut = makeViewModel(
            repository: FakeCamerasRepository(.success([enabledCamera("driveway")])),
            today: FakeTodayEventsRepository(.success(
                Array(repeating: "person", count: 9) + Array(repeating: "car", count: 5)
            ))
        )

        // when
        await sut.load()

        // then
        #expect(sut.todayChipText == "14 today")
    }

    @Test func `given no tally when reading the today chip then there is none`() async {
        // given
        let sut = makeViewModel(
            repository: FakeCamerasRepository(.success([enabledCamera("driveway")])),
            today: FakeTodayEventsRepository(.failure(.unreachable))
        )

        // when
        await sut.load()

        // then
        #expect(sut.todayChipText == nil)
    }

    @Test func `given labelled events when reading the today breakdown then the two most frequent are listed`() async {
        // given
        let sut = makeViewModel(
            repository: FakeCamerasRepository(.success([enabledCamera("driveway")])),
            today: FakeTodayEventsRepository(.success(
                Array(repeating: "person", count: 9) + Array(repeating: "car", count: 5)
            ))
        )

        // when
        await sut.load()

        // then
        #expect(sut.todayBreakdownText == "9 person · 5 car")
    }

    @Test func `given no labelled events when reading the today breakdown then there is none`() async {
        // given
        let sut = makeViewModel(
            repository: FakeCamerasRepository(.success([enabledCamera("driveway")])),
            today: FakeTodayEventsRepository(.success([]))
        )

        // when
        await sut.load()

        // then
        #expect(sut.todayBreakdownText == nil)
    }

    @Test func `given a retention when reading the retention chip then it names the days kept`() async {
        // given
        let sut = makeViewModel(
            repository: FakeCamerasRepository(.success([enabledCamera("driveway")])),
            storage: FakeRecordingStorageRepository(
                RecordingStorage(freeBytes: 1_000, totalBytes: 2_000, retentionDays: 14)
            )
        )

        // when
        await sut.load()

        // then
        #expect(sut.retentionChipText == "14 days kept")
    }

    @Test func `given a one day retention when reading the retention chip then the day is singular`() async {
        // given
        let sut = makeViewModel(
            repository: FakeCamerasRepository(.success([enabledCamera("driveway")])),
            storage: FakeRecordingStorageRepository(
                RecordingStorage(freeBytes: 1_000, totalBytes: 2_000, retentionDays: 1)
            )
        )

        // when
        await sut.load()

        // then
        #expect(sut.retentionChipText == "1 day kept")
    }

    @Test func `given storage without a retention when reading the retention chip then there is none`() async {
        // given
        let sut = makeViewModel(
            repository: FakeCamerasRepository(.success([enabledCamera("driveway")])),
            storage: FakeRecordingStorageRepository(
                RecordingStorage(freeBytes: 1_000, totalBytes: 2_000, retentionDays: nil)
            )
        )

        // when
        await sut.load()

        // then
        #expect(sut.retentionChipText == nil)
    }

    @Test func `given an unreachable camera when reading the offline chip then it counts it`() async {
        // given
        let sut = makeViewModel(
            repository: FakeCamerasRepository(.success([enabledCamera("driveway")])),
            imageLoader: FakeCameraImageLoader(image: nil)
        )

        // when
        await sut.load()

        // then
        #expect(sut.offlineChipText == "1 offline")
    }

    @Test func `given every camera reachable when reading the offline chip then there is none`() async {
        // given
        let sut = makeViewModel(
            repository: FakeCamerasRepository(.success([enabledCamera("driveway")])),
            imageLoader: FakeCameraImageLoader(image: Data([0x01]))
        )

        // when
        await sut.load()

        // then
        #expect(sut.offlineChipText == nil)
    }

    @Test func `given a selected group when reading right now then activity outside the group is ignored`() async {
        // given
        let sut = makeViewModel(
            repository: FakeCamerasRepository(.success([enabledCamera("driveway"), enabledCamera("front_door")])),
            activity: FakeCameraActivityRepository(.success([
                activity("front_door", label: "Person", severity: .alert, startedAt: 100),
            ])),
            groups: FakeCameraGroupsRepository([group("Outdoor", ["driveway"])])
        )
        await sut.load()

        // when
        sut.selectGroup("Outdoor")

        // then
        #expect(sut.rightNow == nil)
    }

    @Test func `given a selected group when reading the offline chip then only its members are counted`() async {
        // given
        let sut = makeViewModel(
            repository: FakeCamerasRepository(.success([enabledCamera("driveway"), enabledCamera("kitchen")])),
            groups: FakeCameraGroupsRepository([group("Indoor", ["kitchen"])]),
            imageLoader: FakeCameraImageLoader(image: nil)
        )
        await sut.load()

        // when
        sut.selectGroup("Indoor")

        // then
        #expect(sut.offlineChipText == "1 offline")
    }

    @Test func `given no summary data when reading whether there are chips then there are none`() async {
        // given
        let sut = makeViewModel(
            repository: FakeCamerasRepository(.success([enabledCamera("driveway")])),
            today: FakeTodayEventsRepository(.failure(.unreachable)),
            storage: FakeRecordingStorageRepository(nil),
            imageLoader: FakeCameraImageLoader(image: Data([0x01]))
        )

        // when
        await sut.load()

        // then
        #expect(sut.hasSummaryChips == false)
    }

    // MARK: Summary card

    @Test func `given today's events when loading then the tally is exposed`() async {
        // given
        let sut = makeViewModel(
            repository: FakeCamerasRepository(.success([enabledCamera("driveway")])),
            today: FakeTodayEventsRepository(.success(["person", "car", "person"]))
        )

        // when
        await sut.load()

        // then
        #expect(sut.todayEvents?.total == 3)
        #expect(sut.todayEvents?.breakdown.first == EventCount.LabelCount(label: "person", count: 2))
    }

    @Test func `given storage when loading then it is exposed`() async {
        // given
        let storage = RecordingStorage(freeBytes: 1_000, totalBytes: 2_000, retentionDays: 14)
        let sut = makeViewModel(
            repository: FakeCamerasRepository(.success([enabledCamera("driveway")])),
            storage: FakeRecordingStorageRepository(storage)
        )

        // when
        await sut.load()

        // then
        #expect(sut.storage == storage)
    }

    @Test func `given the summary fetches fail when loading then the grid still loads`() async {
        // given
        let sut = makeViewModel(
            repository: FakeCamerasRepository(.success([enabledCamera("driveway")])),
            groups: FakeCameraGroupsRepository([]),
            today: FakeTodayEventsRepository(.failure(.unreachable)),
            storage: FakeRecordingStorageRepository(nil)
        )

        // when
        await sut.load()

        // then
        #expect(sut.state == .loaded([enabledCamera("driveway")]))
        #expect(sut.groups.isEmpty)
        #expect(sut.todayEvents == nil)
        #expect(sut.storage == nil)
    }
}

@MainActor
private func makeViewModel(
    _ result: Result<[Camera], CamerasError>,
    settings: FakeSettingsRepository = FakeSettingsRepository()
) -> CameraGridViewModel {
    makeViewModel(repository: FakeCamerasRepository(result), settings: settings)
}

@MainActor
private func makeViewModel(
    repository: FakeCamerasRepository,
    settings: FakeSettingsRepository = FakeSettingsRepository(),
    activity: FakeCameraActivityRepository = FakeCameraActivityRepository(.success([])),
    groups: FakeCameraGroupsRepository = FakeCameraGroupsRepository([]),
    today: FakeTodayEventsRepository = FakeTodayEventsRepository(.success([])),
    storage: FakeRecordingStorageRepository = FakeRecordingStorageRepository(),
    imageLoader: FakeCameraImageLoader = FakeCameraImageLoader(),
    streamSource: CameraStreamSource? = nil
) -> CameraGridViewModel {
    CameraGridViewModel(
        observeCameras: ObserveCameras(
            getCameras: GetCameras(repository: repository),
            observeCameraOrder: ObserveCameraOrder(repository: settings)
        ),
        observeDynamicCameraOrder: ObserveDynamicCameraOrder(repository: settings),
        observeCameraPreviewMode: ObserveCameraPreviewMode(repository: settings),
        saveCameraPreviewMode: SaveCameraPreviewMode(repository: settings),
        getCameraActivity: GetCameraActivity(repository: activity),
        observeCameraGroups: ObserveCameraGroups(repository: groups),
        getTodayEventCounts: GetTodayEventCounts(repository: today, now: { fixedNow }),
        observeRecordingStorage: ObserveRecordingStorage(repository: storage),
        imageLoader: imageLoader,
        streamProvider: FakeCameraStreamProvider(streamSource),
        observePreviewConnections: { AsyncStream { $0.finish() } }
    )
}

private let fixedNow = Date(timeIntervalSince1970: 1_000_000)

private func enabledCamera(_ name: String) -> Camera {
    Camera(name: CameraName(name), friendlyName: nil, isEnabled: true, streamNames: [])
}

private func group(_ name: String, _ cameras: [String], order: Int = 0) -> CameraGroup {
    CameraGroup(name: name, cameraNames: cameras.map(CameraName.init), order: order)
}

private func activity(
    _ camera: String, label: String, severity: CameraActivity.Severity, startedAt: TimeInterval
) -> CameraActivity {
    CameraActivity(
        camera: CameraName(camera), label: label, severity: severity,
        startedAt: Date(timeIntervalSince1970: startedAt)
    )
}
