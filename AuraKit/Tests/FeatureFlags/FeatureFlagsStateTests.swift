import Foundation
import Observation
import Testing

import FeatureFlagsData
import FeatureFlagsDomain
import TestDoubles
@testable import FeatureFlagsPresentation

@MainActor
struct FeatureFlagsStateTests {
    @Test(.timeLimit(.minutes(1)))
    func `when the app becomes active then it reads and publishes website flags`() async throws {
        // given
        let body = Data(#"{"schemaVersion":1,"flags":{"example":true}}"#.utf8)
        let scenario = try Scenario(responses: [.response(status: 200, body: body)])
        let (changes, continuation) = AsyncStream<Void>.makeStream()
        withObservationTracking {
            _ = scenario.sut.isEnabled(scenario.flag)
        } onChange: {
            continuation.yield(())
        }

        // when
        scenario.sut.setActive(true)
        defer { scenario.sut.setActive(false) }
        var updates = changes.makeAsyncIterator()
        _ = await updates.next()

        // then
        #expect(scenario.sut.isEnabled(scenario.flag))
    }

    @Test(.timeLimit(.minutes(1)))
    func `given an active app when the refresh interval elapses then it fetches again`() async throws {
        // given
        let body = Data(#"{"schemaVersion":1,"flags":{}}"#.utf8)
        let scenario = try Scenario(responses: [.response(status: 200, body: body)])
        var waits = scenario.sleep.waits.makeAsyncIterator()
        scenario.sut.setActive(true)
        defer { scenario.sut.setActive(false) }
        let first = try #require(await waits.next())
        try #require(scenario.http.requestCount == 1)

        // when
        first.elapsed.finish()
        _ = try #require(await waits.next())

        // then
        #expect(first.duration == .seconds(300))
        #expect(scenario.http.requestCount == 2)
    }

    @Test(.timeLimit(.minutes(1)))
    func `when the app reports active again before deactivating then the original wait is cancelled`() async throws {
        // given
        let body = Data(#"{"schemaVersion":1,"flags":{}}"#.utf8)
        let scenario = try Scenario(responses: [.response(status: 200, body: body)])
        var waits = scenario.sleep.waits.makeAsyncIterator()
        var cancellations = scenario.sleep.cancellations.makeAsyncIterator()
        scenario.sut.setActive(true)
        _ = try #require(await waits.next())

        // when
        scenario.sut.setActive(true)
        scenario.sut.setActive(false)
        _ = try #require(await cancellations.next())

        // then
        #expect(scenario.http.requestCount == 1)
    }

    @Test(.timeLimit(.minutes(1)))
    func `given a cancelled wait when the app reactivates then it fetches without waiting`() async throws {
        // given
        let body = Data(#"{"schemaVersion":1,"flags":{}}"#.utf8)
        let scenario = try Scenario(responses: [.response(status: 200, body: body)])
        var waits = scenario.sleep.waits.makeAsyncIterator()
        var cancellations = scenario.sleep.cancellations.makeAsyncIterator()
        scenario.sut.setActive(true)
        _ = try #require(await waits.next())
        scenario.sut.setActive(false)

        // when
        scenario.sut.setActive(true)
        defer { scenario.sut.setActive(false) }
        _ = try #require(await cancellations.next())
        _ = try #require(await waits.next())

        // then
        #expect(scenario.http.requestCount == 2)
    }

    @Test
    func `given the first fetch fails when evaluating a flag then the app default applies`() async throws {
        // given
        let scenario = try Scenario(responses: [.failure(URLError(.notConnectedToInternet))])

        // when
        await scenario.sut.refresh()

        // then
        #expect(!scenario.sut.isEnabled(scenario.flag))
    }

    @Test
    func `given a valid flag when a refresh is invalid then the last valid value stays active`() async throws {
        // given
        let body = Data(#"{"schemaVersion":1,"flags":{"example":true}}"#.utf8)
        let scenario = try Scenario(responses: [
            .response(status: 200, body: body),
            .response(status: 200, body: Data("broken".utf8)),
        ])
        await scenario.sut.refresh()

        // when
        await scenario.sut.refresh()

        // then
        #expect(scenario.sut.isEnabled(scenario.flag))
    }

    @Test
    func `given an active override when the website removes it then the app default applies again`() async throws {
        // given
        let body = Data(#"{"schemaVersion":1,"flags":{"example":true}}"#.utf8)
        let scenario = try Scenario(responses: [
            .response(status: 200, body: body),
            .response(status: 200, body: Data(#"{"schemaVersion":1,"flags":{}}"#.utf8)),
        ])
        await scenario.sut.refresh()
        try #require(scenario.sut.isEnabled(scenario.flag))

        // when
        await scenario.sut.refresh()

        // then
        #expect(!scenario.sut.isEnabled(scenario.flag))
    }

    private struct Scenario {
        let flag = FeatureFlag(id: FeatureFlagId("example"), defaultValue: false)
        let http: FakeHttpClient
        let sleep = FakeFeatureFlagSleep()
        let sut: FeatureFlagsState

        @MainActor
        init(responses: [FakeHttpClient.Outcome]) throws {
            let endpoint = try #require(URL(string: "https://example.com/aura/feature-flags.json"))
            http = FakeHttpClient(sequence: responses)
            let repository = WebsiteFeatureFlagsRepository(endpoint: endpoint, httpClient: http)
            sut = FeatureFlagsState(
                loadFeatureFlags: LoadFeatureFlags(repository: repository),
                refreshInterval: .seconds(300),
                sleep: sleep.sleep
            )
        }
    }
}
