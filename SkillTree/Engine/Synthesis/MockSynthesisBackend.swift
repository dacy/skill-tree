#if DEBUG
import Foundation

/// DEBUG-only fixture backend (design §2): a transport-shaped closure the
/// production `SynthesisClient` plugs in, so mock runs exercise the exact
/// encode → transport → decode → validate pipeline as production (design §4).
/// Returns the bundled fixture atoms after a short simulated delay; toggled
/// from the DEBUG synthesis settings card. Release builds compile this out.
enum MockSynthesisBackend {
    /// Stands in for a real base URL when only the mock is active.
    static let mockEndpoint = URL(string: "https://mock.synthesis.local")!
    static let fixtureResource = "SynthesisFixture"

    /// The transport: sleeps, then answers 200 with the fixture. Category
    /// proposals are included only when the request asked for one
    /// (`proposeCategory: true`), mirroring the contract.
    static func transport(
        delay: Duration = .seconds(1.2)
    ) -> (URLRequest) async throws -> (Data, URLResponse) {
        { request in
            try await Task.sleep(for: delay)
            let data = try responseData(forRequestBody: request.httpBody)
            let response = HTTPURLResponse(
                url: request.url ?? mockEndpoint, statusCode: 200,
                httpVersion: nil, headerFields: nil)!
            return (data, response)
        }
    }

    /// Fixture bytes, with the category proposal stripped unless the request
    /// asked for one. Internal (not private) so tests can reach it directly.
    static func responseData(forRequestBody body: Data?) throws -> Data {
        let fixture = try fixtureData()
        var json = try JSONSerialization.jsonObject(with: fixture) as? [String: Any] ?? [:]
        if !wantsCategoryProposal(requestBody: body) {
            json.removeValue(forKey: "category")
        }
        return try JSONSerialization.data(withJSONObject: json)
    }

    static func wantsCategoryProposal(requestBody: Data?) -> Bool {
        guard let requestBody,
              let request = try? JSONSerialization.jsonObject(with: requestBody) as? [String: Any]
        else { return false }
        return request["proposeCategory"] as? Bool == true
    }

    static func fixtureData() throws -> Data {
        guard let url = Bundle.main.url(forResource: fixtureResource, withExtension: "json") else {
            throw SynthesisError.notConfigured
        }
        return try Data(contentsOf: url)
    }
}
#endif
