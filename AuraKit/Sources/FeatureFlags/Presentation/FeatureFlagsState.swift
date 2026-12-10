import Observation
import OSLog

import FeatureFlagsDomain

@MainActor @Observable
public final class FeatureFlagsState {
    private var flags = FeatureFlags(overrides: [:])
    private let loadFeatureFlags: LoadFeatureFlags
    private let refreshInterval: Duration
    private let logger = Logger(subsystem: "fardavide.Aura", category: "FeatureFlags")
    @ObservationIgnored private var refreshTask: Task<Void, Never>?

    public init(loadFeatureFlags: LoadFeatureFlags, refreshInterval: Duration) {
        self.loadFeatureFlags = loadFeatureFlags
        self.refreshInterval = refreshInterval
    }

    isolated deinit { refreshTask?.cancel() }

    public func isEnabled(_ flag: FeatureFlag) -> Bool {
        flags.isEnabled(flag)
    }

    public func setActive(_ isActive: Bool) {
        guard isActive else {
            refreshTask?.cancel()
            refreshTask = nil
            return
        }
        guard refreshTask == nil else { return }
        refreshTask = Task { [weak self, refreshInterval] in
            while !Task.isCancelled, self != nil {
                await self?.refresh()
                do {
                    try await Task.sleep(for: refreshInterval)
                } catch {
                    return
                }
            }
        }
    }

    func refresh() async {
        do {
            let updatedFlags = try await loadFeatureFlags.execute()
            guard !Task.isCancelled else { return }
            flags = updatedFlags
        } catch {
            guard !Task.isCancelled else { return }
            logger.info("Feature flag refresh failed: \(String(describing: error), privacy: .public)")
        }
    }
}
