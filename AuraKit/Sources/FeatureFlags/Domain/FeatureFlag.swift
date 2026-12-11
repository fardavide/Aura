public struct FeatureFlagId: Hashable, Sendable {
    public let rawValue: String

    public init(_ rawValue: String) {
        self.rawValue = rawValue
    }
}

public struct FeatureFlag: Sendable {
    public let id: FeatureFlagId
    public let defaultValue: Bool

    public init(id: FeatureFlagId, defaultValue: Bool) {
        self.id = id
        self.defaultValue = defaultValue
    }
}
