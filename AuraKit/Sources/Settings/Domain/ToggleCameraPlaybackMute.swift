public struct ToggleCameraPlaybackMute: Sendable {
    private let repository: any SettingsRepository

    public init(repository: any SettingsRepository) {
        self.repository = repository
    }

    @MainActor
    public func execute() {
        repository.toggleCameraPlaybackMute()
    }
}
