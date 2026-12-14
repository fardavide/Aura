import Foundation
import Observation

import CamerasDomain
import CamerasEntities
import CommonPlayer
import SettingsDomain

@Observable
@MainActor
public final class CameraGridViewModel {
    static let fastPreviewInterval = Duration.milliseconds(500)

    public enum State: Equatable {
        case loading
        case loaded([Camera])
        case empty
        case failed(CamerasError)
    }

    enum PreviewStatus: Equatable {
        case still(Duration)
        case connecting
        case live
        case paused
        case unavailable
    }

    public private(set) var state: State = .loading
    public private(set) var previewMode: CameraPreviewMode = .automatic
    package var isPreviewPaused = false
    /// The activity Frigate is currently tracking, keyed by camera — empty when there is none or
    /// the (best-effort) fetch failed, so the grid still loads without badges.
    public private(set) var activity: [CameraName: CameraActivity] = [:]

    /// The user's camera groups (the filter chips) and the one currently selected (nil = All). All
    /// three summary fields below are best-effort and load-time only — a missing one just leaves its
    /// slot of the summary card blank; none of them are on the refresh loop.
    public private(set) var groups: [CameraGroup] = []
    public private(set) var selectedGroupName: String?
    /// Today's event tally (the summary card's TODAY column).
    public private(set) var todayEvents: EventCount?
    /// Recording-disk status (the summary card's RECORDING column).
    public private(set) var storage: RecordingStorage?

    private let observeCameras: ObserveCameras
    private let observeDynamicCameraOrder: ObserveDynamicCameraOrder
    private let observeCameraPreviewMode: ObserveCameraPreviewMode
    private let saveCameraPreviewMode: SaveCameraPreviewMode
    private let getCameraActivity: GetCameraActivity
    private let observeCameraGroups: ObserveCameraGroups
    private let getTodayEventCounts: GetTodayEventCounts
    private let observeRecordingStorage: ObserveRecordingStorage
    private let imageLoader: any CameraImageLoading
    private let streamProvider: any CameraStreamProviding
    private let observePreviewConnections: @Sendable () -> AsyncStream<CameraPreviewConnection>
    private var observation: Task<Void, Never>?
    private var groupsObservation: Task<Void, Never>?
    private var storageObservation: Task<Void, Never>?
    private var dynamicOrderObservation: Task<Void, Never>?
    private var previews: [CameraName: Data] = [:]
    private var offlineCameras: Set<CameraName> = []
    private var onscreenCameraIds: Set<CameraName> = []
    private var previewConnection: CameraPreviewConnection = .limited
    private var failedLivePreviews: Set<CameraName> = []
    private var readyLivePreviews: Set<CameraName> = []
    private var mountedLivePreviews: [CameraName: LivePlayerModel] = [:]
    private var detailLivePreview: (camera: CameraName, player: LivePlayerModel)?
    @ObservationIgnored private var previewReturnDeadline: Task<Void, Never>?
    private var automaticRetryAfter: ContinuousClock.Instant?
    /// The user's "Follow Activity" preference. Seeded from the observation `load()` starts; the
    /// shipped default until it arrives, so the first frame matches the first frame of an install
    /// that never opened Settings.
    private var usesDynamicOrder = true

    public init(
        observeCameras: ObserveCameras,
        observeDynamicCameraOrder: ObserveDynamicCameraOrder,
        observeCameraPreviewMode: ObserveCameraPreviewMode,
        saveCameraPreviewMode: SaveCameraPreviewMode,
        getCameraActivity: GetCameraActivity,
        observeCameraGroups: ObserveCameraGroups,
        getTodayEventCounts: GetTodayEventCounts,
        observeRecordingStorage: ObserveRecordingStorage,
        imageLoader: any CameraImageLoading,
        streamProvider: any CameraStreamProviding,
        observePreviewConnections: @escaping @Sendable () -> AsyncStream<CameraPreviewConnection>
    ) {
        self.observeCameras = observeCameras
        self.observeDynamicCameraOrder = observeDynamicCameraOrder
        self.observeCameraPreviewMode = observeCameraPreviewMode
        self.saveCameraPreviewMode = saveCameraPreviewMode
        self.getCameraActivity = getCameraActivity
        self.observeCameraGroups = observeCameraGroups
        self.getTodayEventCounts = getTodayEventCounts
        self.observeRecordingStorage = observeRecordingStorage
        self.imageLoader = imageLoader
        self.streamProvider = streamProvider
        self.observePreviewConnections = observePreviewConnections
    }

    isolated deinit {
        previewReturnDeadline?.cancel()
        detailLivePreview?.player.stop()
        observation?.cancel()
        groupsObservation?.cancel()
        storageObservation?.cancel()
        dynamicOrderObservation?.cancel()
    }

    /// A failed still indicates an offline camera until live playback proves it can be reached.
    public var offlineCount: Int {
        visibleCameras.filter { isOffline($0) }.count
    }

    /// The loaded cameras the selected group keeps — the full list when no group (or a stale one) is
    /// selected. What the grid actually renders.
    public var visibleCameras: [Camera] {
        guard case .loaded(let cameras) = state else { return [] }
        guard let name = selectedGroupName, let group = groups.first(where: { $0.name == name }) else {
            return cameras
        }
        return cameras.filter { group.contains($0.name) }
    }

    /// The wall's hero: the visible camera with the most recently started **alert** — never a mere
    /// detection, so the 2 s activity loop can't churn the layout for ordinary motion — else the
    /// first visible camera; nil when there is none to show.
    ///
    /// With "Follow Activity" off, the hero is always the first visible camera, so the wall keeps
    /// the user's saved order however the alerts move. The badges are untouched: the preference
    /// governs *position*, never what the screen reports.
    public var heroCamera: Camera? {
        guard usesDynamicOrder else { return visibleCameras.first }
        let alertedCameras = visibleCameras.compactMap { camera -> (Camera, Date)? in
            guard let activity = activity[camera.name], activity.severity == .alert else { return nil }
            return (camera, activity.startedAt)
        }
        if let mostRecent = alertedCameras.max(by: { $0.1 < $1.1 }) {
            return mostRecent.0
        }
        return visibleCameras.first
    }

    /// The wall's ordered source: the hero first, then every other visible camera keeping their
    /// existing order. The single list `CameraGridView`'s one `ForEach` iterates.
    public var wallCameras: [Camera] {
        guard let heroCamera else { return visibleCameras }
        return [heroCamera] + visibleCameras.filter { $0.id != heroCamera.id }
    }

    var liveCameraIds: Set<CameraName> {
        let candidates = livePreviewTargets.filter {
            !$0.streamNames.isEmpty && !failedLivePreviews.contains($0.id)
        }.map(\.id)
        if previewMode == .automatic && effectivePreviewConnection == .strong {
            var requested = readyLivePreviews.intersection(candidates)
            if isPreviewPaused {
                requested.formUnion(candidates.filter { mountedLivePreviews[$0]?.state == .paused })
            }
            // The returning stream already has a player, even if the departing wall cleared its readiness.
            if let preview = detailLivePreview, preview.player.state != .failed,
               !preview.player.isPictureInPictureInProgress, candidates.contains(preview.camera) {
                requested.insert(preview.camera)
                if preview.player.state == .loading { return requested }
            }
            // Let an existing connection settle before opening another stream in Auto.
            let waiting = candidates.first { camera in
                guard !requested.contains(camera), let player = mountedLivePreviews[camera] else { return false }
                return player.isPlaying && player.state != .failed
            }
            if let next = waiting ?? candidates.first(where: { !requested.contains($0) }) {
                requested.insert(next)
            }
            return requested
        }
        return Set(candidates)
    }

    private var livePreviewTargets: [Camera] {
        switch previewMode {
        case .live:
            onscreenCameras
        case .automatic where effectivePreviewConnection == .strong:
            onscreenCameras
        case .automatic where effectivePreviewConnection == .moderate:
            Array(onscreenCameras.lazy.filter {
                !$0.streamNames.isEmpty && !self.failedLivePreviews.contains($0.id)
            }.prefix(1))
        case .automatic, .everyHalfSecond, .everyTwoSeconds:
            []
        }
    }

    var previewRefreshInterval: Duration {
        switch previewMode {
        case .everyHalfSecond: Self.fastPreviewInterval
        case .automatic where previewConnection != .limited: Self.fastPreviewInterval
        case .automatic, .live, .everyTwoSeconds: .seconds(2)
        }
    }

    private var onscreenCameras: [Camera] {
        wallCameras.filter { onscreenCameraIds.contains($0.id) }
    }

    private var effectivePreviewConnection: CameraPreviewConnection {
        if previewConnection == .strong && automaticRetryAfter != nil { return .moderate }
        return previewConnection
    }

    /// The single most significant thing happening now (the chip row's activity chip): an alert
    /// outranks a detection, ties break on recency. Nil when all is quiet. Carries the camera so the
    /// chip can navigate straight to it. Narrowed to `visibleCameras`: the chips describe exactly the
    /// cameras the wall shows.
    public var rightNow: RightNow? {
        let active = visibleCameras.compactMap { camera in activity[camera.name].map { (camera, $0) } }
        guard let best = active.max(by: { lhs, rhs in
            (rank(lhs.1.severity), lhs.1.startedAt) < (rank(rhs.1.severity), rhs.1.startedAt)
        }) else {
            return nil
        }
        return RightNow(camera: best.0, label: best.1.label, severity: best.1.severity)
    }

    /// The most significant current activity, resolved to the camera it's on.
    public struct RightNow: Equatable, Sendable {
        public let camera: Camera
        public let label: String
        public let severity: CameraActivity.Severity
    }

    private func rank(_ severity: CameraActivity.Severity) -> Int {
        switch severity {
        case .alert: 1
        case .detection: 0
        }
    }

    /// "N today" for the chip row's second chip; nil while the day's tally hasn't loaded.
    public var todayChipText: String? {
        guard let todayEvents else { return nil }
        return "\(todayEvents.total) today"
    }

    /// The two most frequent labels ("9 person · 5 car"), appended to the today chip on regular
    /// width; nil while the tally hasn't loaded or carries no breakdown.
    public var todayBreakdownText: String? {
        guard let todayEvents, !todayEvents.breakdown.isEmpty else { return nil }
        return todayEvents.breakdown.prefix(2).map { "\($0.count) \($0.label)" }.joined(separator: " · ")
    }

    /// "N day(s) kept", appended to the storage chip on regular width; nil without a retention figure.
    public var retentionChipText: String? {
        guard let days = storage?.retentionDays else { return nil }
        return "\(days) day\(days == 1 ? "" : "s") kept"
    }

    /// "N offline" for the chip row's fourth chip; nil while every visible camera is reachable.
    public var offlineChipText: String? {
        guard offlineCount > 0 else { return nil }
        return "\(offlineCount) offline"
    }

    /// Whether the chip row has anything to show — gates it so a quiet screen whose best-effort reads
    /// both failed never renders an empty `ScrollView` between two gaps.
    public var hasSummaryChips: Bool {
        rightNow != nil || todayChipText != nil || storage != nil || offlineChipText != nil
    }

    /// Picks the group to filter by; nil shows every camera.
    public func selectGroup(_ name: String?) {
        selectedGroupName = name
    }

    /// Fetches and replaces the content. Only the very first load shows the full-screen spinner: a
    /// re-appearance re-fetches behind the current content, and a failed refresh keeps the last good
    /// content. The view model owns preview and activity loading so the tiles stay pure — they never
    /// write back into it mid-render.
    public func load() async {
        await observeDynamicOrder()
        do {
            let cameras = try await observeCameras.execute()
            // A racing load() may have assigned a fresh observation while we were suspended
            // above — cancel it too, or it would leak and keep writing state forever.
            observation?.cancel()
            await withCheckedContinuation { continuation in
                observation = Task { [weak self] in
                    var firstEmission: CheckedContinuation<Void, Never>? = continuation
                    for await list in cameras {
                        self?.state = list.isEmpty ? .empty : .loaded(list)
                        firstEmission?.resume()
                        firstEmission = nil
                    }
                    firstEmission?.resume()
                }
            }
        } catch {
            if case .loaded = state { return }
            state = .failed(error)
            return
        }
        guard case .loaded(let cameras) = state else { return }
        await refreshContent(for: cameras)
        await loadSummary()
    }

    /// Re-pulls the stills and activity for the cameras already on screen — the grid drives this on
    /// a timer so the "LIVE" tiles and badges stay current without a manual pull-to-refresh. Cheaper
    /// than `load()`: it doesn't re-subscribe to the camera list, nor re-pull the (slow-moving)
    /// groups and summary card.
    public func refresh() async {
        guard case .loaded(let cameras) = state else { return }
        await refreshContent(for: cameras)
    }

    package func selectPreviewMode(_ mode: CameraPreviewMode) {
        applyPreviewMode(mode)
        saveCameraPreviewMode.execute(mode)
    }

    private func applyPreviewMode(_ mode: CameraPreviewMode) {
        previewMode = mode
        failedLivePreviews.removeAll()
        automaticRetryAfter = nil
        readyLivePreviews.formIntersection(liveCameraIds)
    }

    func updatePreviewEnvironment(visibleCameraIds: Set<CameraName>, connection: CameraPreviewConnection) {
        if previewConnection != connection && previewMode == .automatic {
            failedLivePreviews.removeAll()
            automaticRetryAfter = nil
        }
        onscreenCameraIds = visibleCameraIds
        previewConnection = connection
        readyLivePreviews.formIntersection(liveCameraIds)
    }

    func setPreviewVisibility(_ isVisible: Bool, for cameraId: CameraName) {
        var ids = onscreenCameraIds
        if isVisible {
            ids.insert(cameraId)
        } else {
            ids.remove(cameraId)
        }
        updatePreviewEnvironment(visibleCameraIds: ids, connection: previewConnection)
    }

    func updatePreviewConnection(_ connection: CameraPreviewConnection) {
        updatePreviewEnvironment(visibleCameraIds: onscreenCameraIds, connection: connection)
    }

    package func monitorWall() async {
        async let connection: Void = monitorPreviewConnection()
        async let mode: Void = monitorPreviewMode()
        async let activity: Void = pollActivity()
        async let fastStills: Void = pollPreviews(every: Self.fastPreviewInterval)
        async let slowStills: Void = pollPreviews(every: .seconds(2))
        _ = await (connection, mode, activity, fastStills, slowStills)
    }

    private func monitorPreviewConnection() async {
        for await connection in observePreviewConnections() {
            updatePreviewConnection(connection)
        }
    }

    private func monitorPreviewMode() async {
        for await mode in observeCameraPreviewMode.execute() where mode != previewMode {
            applyPreviewMode(mode)
        }
    }

    func reportLivePreviewReady(for cameraId: CameraName) {
        guard liveCameraIds.contains(cameraId) else { return }
        readyLivePreviews.insert(cameraId)
    }

    func reportLivePreviewBuffering(for cameraId: CameraName) {
        guard readyLivePreviews.remove(cameraId) != nil,
              previewMode == .automatic, previewConnection == .strong else { return }
        automaticRetryAfter = .now.advanced(by: .seconds(12))
        readyLivePreviews.formIntersection(liveCameraIds)
    }

    func reportLivePreviewStopped(for cameraId: CameraName) {
        readyLivePreviews.remove(cameraId)
    }

    func reportLivePreviewFailure(for cameraId: CameraName) {
        guard liveCameraIds.contains(cameraId) else { return }
        failedLivePreviews.insert(cameraId)
        readyLivePreviews.remove(cameraId)
    }

    func previewStatus(for camera: Camera) -> PreviewStatus {
        if isPreviewPaused { return .paused }
        if failedLivePreviews.contains(camera.id)
            || (camera.streamNames.isEmpty && livePreviewTargets.contains(camera)) {
            return .unavailable
        }
        guard liveCameraIds.contains(camera.id) else { return .still(previewRefreshInterval) }
        return readyLivePreviews.contains(camera.id) ? .live : .connecting
    }

    func livePreviewSource(for camera: Camera) -> CameraStreamSource? {
        guard liveCameraIds.contains(camera.id) else { return nil }
        return streamProvider.streamSource(for: camera)
    }

    package func takeLivePreview(for camera: Camera) -> LivePlayerModel? {
        discardLivePreviewHandoff()
        guard livePreviewSource(for: camera) != nil,
              let player = mountedLivePreviews[camera.id], player.state != .failed,
              !player.isPictureInPictureInProgress else { return nil }
        detailLivePreview = (camera.id, player)
        return player
    }

    package func finishLivePreviewHandoff() {
        guard let preview = detailLivePreview, preview.player.state != .failed,
              isPreviewPaused || preview.player.isPlaying,
              !preview.player.isPictureInPictureInProgress else {
            discardLivePreviewHandoff()
            return
        }
        // The returning wall can mount after navigation finishes. Release the player if its
        // camera is now offscreen or the wall's current preview policy uses a still.
        previewReturnDeadline?.cancel()
        previewReturnDeadline = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(1)) } catch { return }
            self?.discardLivePreviewHandoff()
        }
    }

    package func discardLivePreviewHandoff() {
        previewReturnDeadline?.cancel()
        previewReturnDeadline = nil
        detailLivePreview?.player.stop()
        detailLivePreview = nil
    }

    package func ownsLivePreview(_ player: LivePlayerModel, for camera: CameraName) -> Bool {
        detailLivePreview?.player === player || mountedLivePreviews[camera] === player
    }

    func mountLivePreview(_ fresh: LivePlayerModel, for camera: Camera) -> LivePlayerModel {
        if let reclaimed = reclaimLivePreview(for: camera) { return reclaimed }
        mountedLivePreviews[camera.id] = fresh
        return fresh
    }

    func reclaimLivePreview(for camera: Camera) -> LivePlayerModel? {
        guard let preview = detailLivePreview, preview.camera == camera.id,
              isPreviewPaused || preview.player.isPlaying, let source = livePreviewSource(for: camera),
              preview.player.useAsPreview(url: source.url, headers: source.headers) else { return nil }
        previewReturnDeadline?.cancel()
        previewReturnDeadline = nil
        if preview.player.state == .playing { reportLivePreviewReady(for: camera.id) }
        detailLivePreview = nil
        mountedLivePreviews[camera.id] = preview.player
        return preview.player
    }

    func unmountLivePreview(_ player: LivePlayerModel, for camera: CameraName) {
        if mountedLivePreviews[camera] === player { mountedLivePreviews[camera] = nil }
        if detailLivePreview?.player !== player { player.stop() }
    }

    private func pollActivity() async {
        while !Task.isCancelled {
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
            await refreshActivity()
        }
    }

    private func pollPreviews(every interval: Duration) async {
        while !Task.isCancelled {
            do { try await Task.sleep(for: interval) } catch { return }
            await refreshVisiblePreviews(every: interval)
        }
    }

    func refreshVisiblePreviews(every interval: Duration) async {
        if let retryAfter = automaticRetryAfter, retryAfter <= .now,
           !readyLivePreviews.isDisjoint(with: liveCameraIds) {
            automaticRetryAfter = nil
        }
        let cameras = onscreenCameras.filter { camera in
            switch previewStatus(for: camera) {
            case .still(let cadence): cadence == interval
            case .connecting: previewRefreshInterval == interval
            case .unavailable: interval == Self.fastPreviewInterval
            case .live, .paused: false
            }
        }
        await loadPreviews(for: cameras)
    }

    private func refreshActivity() async {
        guard case .loaded = state else { return }
        let refreshedActivity = (try? await getCameraActivity.execute()) ?? [:]
        guard !Task.isCancelled else { return }
        activity = refreshedActivity
    }

    public func activity(for camera: Camera) -> CameraActivity? {
        activity[camera.name]
    }

    public func previewImage(for camera: Camera) -> Data? {
        previews[camera.name]
    }

    public func isOffline(_ camera: Camera) -> Bool {
        offlineCameras.contains(camera.name) && previewStatus(for: camera) != .live
    }

    private func refreshContent(for cameras: [Camera]) async {
        // Best-effort: a missing badge must never fail the grid.
        async let activity: Void = refreshActivity()
        async let previews: Void = loadPreviews(for: cameras)
        _ = await (activity, previews)
    }

    /// The grid's chrome — filter chips + the summary card. Every piece is best-effort: a slot that
    /// fails to load just stays blank, never failing the grid.
    ///
    /// Groups and storage are *observed*: both are read out of the shared server config, which
    /// re-reads itself periodically, so they keep up on their own instead of only at load time.
    /// Each observation still awaits its first value here, so a settled `load()` means a settled
    /// screen — what the snapshot suite and the pull-to-refresh spinner both expect.
    private func loadSummary() async {
        await observeGroups()
        todayEvents = try? await getTodayEventCounts.execute()
        await observeStorage()
    }

    private func observeDynamicOrder() async {
        guard dynamicOrderObservation == nil else { return }
        let stream = observeDynamicCameraOrder.execute()
        await withCheckedContinuation { continuation in
            dynamicOrderObservation = Task { [weak self] in
                var firstEmission: CheckedContinuation<Void, Never>? = continuation
                for await isEnabled in stream {
                    self?.usesDynamicOrder = isEnabled
                    firstEmission?.resume()
                    firstEmission = nil
                }
                firstEmission?.resume()
                // Cleared so a later load() re-subscribes if the stream ended.
                self?.dynamicOrderObservation = nil
            }
        }
    }

    private func observeGroups() async {
        guard groupsObservation == nil else { return }
        let stream = observeCameraGroups.execute()
        await withCheckedContinuation { continuation in
            groupsObservation = Task { [weak self] in
                var firstEmission: CheckedContinuation<Void, Never>? = continuation
                for await list in stream {
                    self?.groups = list
                    firstEmission?.resume()
                    firstEmission = nil
                }
                firstEmission?.resume()
                // Cleared so a later load() re-subscribes if the stream ended.
                self?.groupsObservation = nil
            }
        }
    }

    private func observeStorage() async {
        guard storageObservation == nil else { return }
        let stream = observeRecordingStorage.execute()
        await withCheckedContinuation { continuation in
            storageObservation = Task { [weak self] in
                var firstEmission: CheckedContinuation<Void, Never>? = continuation
                for await value in stream {
                    self?.storage = value
                    firstEmission?.resume()
                    firstEmission = nil
                }
                firstEmission?.resume()
                self?.storageObservation = nil
            }
        }
    }

    private func loadPreviews(for cameras: [Camera]) async {
        guard !isPreviewPaused else { return }
        await withTaskGroup(of: (CameraName, Data?).self) { group in
            for camera in cameras {
                group.addTask { [imageLoader] in
                    (camera.name, await imageLoader.previewImage(for: camera.name))
                }
            }
            for await (name, data) in group {
                guard !Task.isCancelled, !isPreviewPaused else { return }
                if let data {
                    previews[name] = data
                    offlineCameras.remove(name)
                } else {
                    offlineCameras.insert(name)
                }
            }
        }
    }
}
