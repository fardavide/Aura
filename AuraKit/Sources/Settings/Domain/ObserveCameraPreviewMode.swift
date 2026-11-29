public struct ObserveCameraPreviewMode: Sendable {
    private let repository: any SettingsRepository

    public init(repository: any SettingsRepository) {
        self.repository = repository
    }

    public func execute() -> AsyncStream<CameraPreviewMode> {
        repository.observeCameraPreviewMode()
    }
}
