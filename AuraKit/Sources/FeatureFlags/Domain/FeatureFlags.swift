public struct FeatureFlags: Sendable {
    private let overrides: [FeatureFlagId: Bool]

    public init(overrides: [FeatureFlagId: Bool]) {
        self.overrides = overrides
    }

    public func isEnabled(_ flag: FeatureFlag) -> Bool {
        overrides[flag.id] ?? flag.defaultValue
    }
}
