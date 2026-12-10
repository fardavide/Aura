import Foundation

import CommonNetwork
import FeatureFlagsDomain

public struct WebsiteFeatureFlagsRepository: FeatureFlagsRepository {
    private let endpoint: URL
    private let httpClient: any HttpClient

    public init(endpoint: URL, httpClient: any HttpClient) {
        self.endpoint = endpoint
        self.httpClient = httpClient
    }

    public func featureFlags() async throws(FeatureFlagsError) -> FeatureFlags {
        var request = URLRequest(url: endpoint, cachePolicy: .reloadIgnoringLocalCacheData)
        request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
        let body: Data
        do {
            let (data, response) = try await httpClient.data(for: request)
            guard response.statusCode == 200 else { throw FeatureFlagsError.unavailable }
            body = data
        } catch {
            throw .unavailable
        }

        do {
            let manifest = try JSONDecoder().decode(ManifestDto.self, from: body)
            guard manifest.schemaVersion == 1 else { throw FeatureFlagsError.invalidManifest }
            return FeatureFlags(overrides: Dictionary(uniqueKeysWithValues: manifest.flags.map { key, value in
                (FeatureFlagId(key), value)
            }))
        } catch {
            throw .invalidManifest
        }
    }
}

private struct ManifestDto: Decodable {
    let schemaVersion: Int
    let flags: [String: Bool]
}
