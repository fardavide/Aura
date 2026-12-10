import Foundation
import Testing

import FeatureFlagsData
import FeatureFlagsDomain
import TestDoubles

struct WebsiteFeatureFlagsRepositoryTests {
    @Test(arguments: [true, false])
    func `given a published override when loading flags then it wins over the app default`(overrideValue: Bool) async throws {
        // given
        let body = Data(#"{"schemaVersion":1,"flags":{"example":\#(overrideValue)}}"#.utf8)
        let scenario = try Scenario(status: 200, body: body)

        // when
        let flags = try await scenario.sut.featureFlags()

        // then
        #expect(flags.isEnabled(FeatureFlag(id: FeatureFlagId("example"), defaultValue: !overrideValue)) == overrideValue)
        #expect(scenario.http.lastRequest?.httpMethod == "GET")
        #expect(scenario.http.lastRequest?.url == scenario.endpoint)
        #expect(scenario.http.lastRequest?.value(forHTTPHeaderField: "Authorization") == nil)
    }

    @Test
    func `given a manifest without an override when loading flags then the app default applies`() async throws {
        // given
        let body = Data(#"{"schemaVersion":1,"flags":{}}"#.utf8)
        let scenario = try Scenario(status: 200, body: body)

        // when
        let flags = try await scenario.sut.featureFlags()

        // then
        #expect(flags.isEnabled(FeatureFlag(id: FeatureFlagId("example"), defaultValue: true)))
        #expect(!flags.isEnabled(FeatureFlag(id: FeatureFlagId("another"), defaultValue: false)))
    }

    @Test(arguments: [
        #"{"schemaVersion":2,"flags":{"example":true}}"#,
        #"{"schemaVersion":1,"flags":{"example":"true"}}"#,
        #"{"schemaVersion":1}"#,
    ])
    func `given an incompatible response when loading flags then the manifest is rejected`(response: String) async throws {
        // given
        let scenario = try Scenario(status: 200, body: Data(response.utf8))

        // when - then
        await #expect(throws: FeatureFlagsError.invalidManifest) {
            try await scenario.sut.featureFlags()
        }
    }

    @Test
    func `given an unsuccessful response when loading flags then the result is unavailable`() async throws {
        // given
        let body = Data(#"{"schemaVersion":1,"flags":{"example":true}}"#.utf8)
        let scenario = try Scenario(status: 503, body: body)

        // when - then
        await #expect(throws: FeatureFlagsError.unavailable) {
            try await scenario.sut.featureFlags()
        }
    }

    private struct Scenario {
        let endpoint: URL
        let http: FakeHttpClient
        let sut: WebsiteFeatureFlagsRepository

        init(status: Int, body: Data) throws {
            endpoint = try #require(URL(string: "https://example.com/aura/feature-flags.json"))
            http = FakeHttpClient(.response(status: status, body: body))
            sut = WebsiteFeatureFlagsRepository(endpoint: endpoint, httpClient: http)
        }
    }
}
