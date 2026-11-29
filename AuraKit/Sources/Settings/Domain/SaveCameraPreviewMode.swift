public struct SaveCameraPreviewMode: Sendable {
    private let repository: any SettingsRepository

    public init(repository: any SettingsRepository) {
        self.repository = repository
    }

    public func execute(_ mode: CameraPreviewMode) {
        repository.saveCameraPreviewMode(mode)
    }
}
