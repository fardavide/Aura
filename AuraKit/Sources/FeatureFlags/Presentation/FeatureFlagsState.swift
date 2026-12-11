import Observation
import OSLog

import FeatureFlagsDomain

@MainActor @Observable
public final class FeatureFlagsState {
    private var flags = FeatureFlags(overrides: [:])
    private let loadFeatureFlags: LoadFeatureFlags
    private let refreshInterval: Duration
    private let sleep: @Sendable (Duration) async throws -> Void
    private let logger = Logger(subsystem: "fardavide.Aura", category: "FeatureFlags")
    @ObservationIgnored private var refreshTask: Task<Void, Never>?

    public convenience init(loadFeatureFlags: LoadFeatureFlags, refreshInterval: Duration) {
        self.init(loadFeatureFlags: loadFeatureFlags, refreshInterval: refreshInterval, sleep: { duration in
            try await Task.sleep(for: duration)
        })
    }

    init(
        loadFeatureFlags: LoadFeatureFlags,
        refreshInterval: Duration,
        sleep: @escaping @Sendable (Duration) async throws -> Void
    ) {
        self.loadFeatureFlags = loadFeatureFlags
        self.refreshInterval = refreshInterval
        self.sleep = sleep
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
        refreshTask = Task { [weak self, refreshInterval, sleep] in
            while !Task.isCancelled, self != nil {
                await self?.refresh()
                do {
                    try await sleep(refreshInterval)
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
