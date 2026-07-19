import Foundation

enum SynthesisError: Error, Equatable, LocalizedError {
    case notConfigured
    case badStatus(Int)
    case undecodableResponse

    var errorDescription: String? {
        switch self {
        case .notConfigured:
            return "Cloud synthesis isn't configured on this build."
        case .badStatus(let code):
            return "The synthesis service answered with status \(code)."
        case .undecodableResponse:
            return "The synthesis service answered in an unexpected format."
        }
    }
}

/// The `POST /v1/synthesize` client (spec §3): encodes the request, attaches
/// the current App Store transaction JWS as the Bearer token (the proxy
/// verifies it server-side), and decodes atoms. Plain `URLSession` async; a
/// single request, no retry loop — synthesis is user-initiated and
/// latency-tolerant [E-decision]. `transport` is the one seam: unit tests
/// capture the URLRequest through it, and the DEBUG `MockSynthesisBackend`
/// (Task 4) plugs a fixture transport into it, so every path exercises the
/// same encode → transport → decode pipeline as production.
struct SynthesisClient {
    static let path = "v1/synthesize"

    /// Base service URL (from `SynthesisConfiguration`); the contract path
    /// is appended per request.
    var endpoint: URL
    /// The current Pro transaction JWS (`SubscriptionManager.transactionJWS`),
    /// read at request time so a mid-session renewal is picked up.
    var authToken: () -> String?
    var transport: (URLRequest) async throws -> (Data, URLResponse) = { request in
        try await URLSession.shared.data(for: request)
    }

    /// Canonical coding: sorted keys + ISO-8601 dates make request bodies
    /// byte-stable (pinned by the golden test).
    static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }

    static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    /// The exact URLRequest that goes on the wire — static and pure so the
    /// golden/JWS tests pin it without any networking.
    static func urlRequest(endpoint: URL, body: SynthesisRequest, jws: String?) throws -> URLRequest {
        var request = URLRequest(url: endpoint.appendingPathComponent(path))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let jws {
            request.setValue("Bearer \(jws)", forHTTPHeaderField: "Authorization")
        }
        request.httpBody = try encoder().encode(body)
        return request
    }

    func synthesize(_ body: SynthesisRequest) async throws -> SynthesisResponse {
        let request = try Self.urlRequest(endpoint: endpoint, body: body, jws: authToken())
        let (data, response) = try await transport(request)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw SynthesisError.badStatus(http.statusCode)
        }
        do {
            return try Self.decoder().decode(SynthesisResponse.self, from: data)
        } catch {
            throw SynthesisError.undecodableResponse
        }
    }
}
