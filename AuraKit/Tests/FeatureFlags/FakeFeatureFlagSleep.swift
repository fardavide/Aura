final class FakeFeatureFlagSleep: Sendable {
    let waits: AsyncStream<Wait>
    let cancellations: AsyncStream<Void>

    private let waiting: AsyncStream<Wait>.Continuation
    private let cancelled: AsyncStream<Void>.Continuation

    init() {
        (waits, waiting) = AsyncStream.makeStream()
        (cancellations, cancelled) = AsyncStream.makeStream()
    }

    func sleep(for duration: Duration) async throws {
        let (ticks, elapsed) = AsyncStream<Void>.makeStream()
        try await withTaskCancellationHandler {
            waiting.yield(Wait(duration: duration, elapsed: elapsed))
            var iterator = ticks.makeAsyncIterator()
            _ = await iterator.next()
            try Task.checkCancellation()
        } onCancel: {
            cancelled.yield(())
        }
    }

    struct Wait: Sendable {
        let duration: Duration
        let elapsed: AsyncStream<Void>.Continuation
    }
}
