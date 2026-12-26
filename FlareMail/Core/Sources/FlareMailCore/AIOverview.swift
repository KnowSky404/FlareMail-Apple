#if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
import Foundation

/// Saved policy only. Nothing here establishes consent, reachability or a successful model call.
public struct AIOverview: Sendable {
    public enum Source: String, Decodable, Sendable { case server, workspace }
    public enum Strategy: String, Decodable, Sendable {
        case defaultOnly = "default-only", roundRobin = "round-robin"
    }

    public let source: Source
    public let enabled, classification: Bool
    public let providerCount, enabledCount: Int
    public let strategy: Strategy
    public let largestInput: Int?

    private struct Response: Decodable {
        let ok: Bool
        let data: Payload
    }

    private struct Payload: Decodable {
        struct Behavior: Decodable {
            let enabled, automaticClassification: Bool
        }
        struct Provider: Decodable {
            let id: String
            let enabled, hasApiKey: Bool
            let maxInputChars: Int
        }
        let settings: Behavior
        let providers: [Provider]
        let source: Source
        let strategy: Strategy
        let defaultProviderId: String?

        init(from decoder: Decoder) throws {
            enum Field: CodingKey { case settings, providers, source, strategy, defaultProviderId }
            let values = try decoder.container(keyedBy: Field.self)
            settings = try values.decode(Behavior.self, forKey: .settings)
            providers = try values.decode([Provider].self, forKey: .providers)
            source = try values.decode(Source.self, forKey: .source)
            strategy = try values.decode(Strategy.self, forKey: .strategy)
            defaultProviderId = try values.decode(String?.self, forKey: .defaultProviderId)
        }
    }

    static func parse(_ bytes: Data) throws -> Self {
        let response = try JSONDecoder().decode(Response.self, from: bytes)
        let data = response.data
        let rows = data.providers
        let enabled = rows.filter(\.enabled)
        let selected = enabled.first { $0.id == data.defaultProviderId }
        let invalid = PREPasswordSession.Failure.invalidResponse
        guard response.ok, rows.count <= 10, Set(rows.map(\.id)).count == rows.count,
              rows.allSatisfy({ row in
                  let validID = row.id == "legacy" || row.id == "server" ||
                      UUID(uuidString: row.id)?.uuidString.lowercased() == row.id
                  return validID && (256...32_000).contains(row.maxInputChars) && (!row.enabled || row.hasApiKey)
              }),
              enabled.isEmpty ? data.defaultProviderId == nil : selected != nil else { throw invalid }
        // Environment defaults can enable AI before a usable provider exists.
        if data.source == .server {
            guard data.strategy == .defaultOnly, !data.settings.automaticClassification,
                  rows.isEmpty || (rows.count == 1 && rows.first?.id == "server") else { throw invalid }
        }
        let largest = data.strategy == .defaultOnly ? selected?.maxInputChars : enabled.map(\.maxInputChars).max()
        return Self(source: data.source, enabled: data.settings.enabled,
                    classification: data.settings.automaticClassification,
                    providerCount: rows.count, enabledCount: enabled.count,
                    strategy: data.strategy, largestInput: largest)
    }
}
#endif
