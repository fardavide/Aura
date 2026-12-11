public enum FeatureFlagsError: Error, Equatable, Sendable {
    case unavailable
    case invalidManifest
}

public protocol FeatureFlagsRepository: Sendable {
    func featureFlags() async throws(FeatureFlagsError) -> FeatureFlags
}
