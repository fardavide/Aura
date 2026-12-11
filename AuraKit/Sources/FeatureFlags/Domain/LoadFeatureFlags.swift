public struct LoadFeatureFlags: Sendable {
    private let repository: any FeatureFlagsRepository

    public init(repository: any FeatureFlagsRepository) {
        self.repository = repository
    }

    public func execute() async throws(FeatureFlagsError) -> FeatureFlags {
        try await repository.featureFlags()
    }
}
