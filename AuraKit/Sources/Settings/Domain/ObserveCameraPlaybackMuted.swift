public struct ObserveCameraPlaybackMuted: Sendable {
    private let repository: any SettingsRepository

    public init(repository: any SettingsRepository) {
        self.repository = repository
    }

    public func execute() -> AsyncStream<Bool> {
        repository.observeCameraPlaybackMuted()
    }
}
