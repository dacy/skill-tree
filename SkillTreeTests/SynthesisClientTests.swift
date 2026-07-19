import Foundation
import Testing
@testable import SkillTree

@Suite struct SynthesisClientTests {

    private func date(_ iso: String) -> Date {
        ISO8601DateFormatter().date(from: iso)!
    }

    private var sampleRequest: SynthesisRequest {
        SynthesisRequest(
            category: .init(
                name: "Woodworking",
                description: "Building furniture and objects from wood by hand."),
            tierRubric: ["t1", "t2"],
            claims: [SynthesisRequest.Claim(
                title: "Build a box", detail: "d", tier: 1, isCapstone: false, xp: 25,
                evidence: "photo", date: date("2026-06-01T12:00:00Z"))],
            sampleEntries: ["Sanded the tabletop"],
            existingAtoms: [SynthesisAtomPayload(
                id: "user-woodworking-build-a-box", title: "Build a box", detail: "d",
                evidencePrompt: "e", tier: 1, capstoneEligible: false, xp: 25,
                suggestKeywords: ["wood"])])
    }

    // MARK: Request encoding (contract golden)

    /// The exact bytes of the spec §3 contract, pinned: sorted keys, ISO-8601
    /// dates, `proposeCategory` absent unless set. If this test moves, the
    /// proxy contract moved — that is a cross-project event, never a refactor.
    @Test func requestEncodingMatchesContractGolden() throws {
        let data = try SynthesisClient.encoder().encode(sampleRequest)
        let json = String(decoding: data, as: UTF8.self)
        #expect(json == """
        {"category":{"description":"Building furniture and objects from wood by hand.","name":"Woodworking"},"claims":[{"date":"2026-06-01T12:00:00Z","detail":"d","evidence":"photo","isCapstone":false,"tier":1,"title":"Build a box","xp":25}],"existingAtoms":[{"capstoneEligible":false,"detail":"d","evidencePrompt":"e","id":"user-woodworking-build-a-box","suggestKeywords":["wood"],"tier":1,"title":"Build a box","xp":25}],"sampleEntries":["Sanded the tabletop"],"tierRubric":["t1","t2"]}
        """)
    }

    @Test func proposeCategoryFlagEncodesOnlyWhenSet() throws {
        var request = SynthesisRequest(
            category: .init(name: "", description: ""),
            tierRubric: [], claims: [], sampleEntries: ["a"], existingAtoms: [])
        let without = String(
            decoding: try SynthesisClient.encoder().encode(request), as: UTF8.self)
        #expect(!without.contains("proposeCategory"))
        request.proposeCategory = true
        let with = String(
            decoding: try SynthesisClient.encoder().encode(request), as: UTF8.self)
        #expect(with == """
        {"category":{"description":"","name":""},"claims":[],"existingAtoms":[],"proposeCategory":true,"sampleEntries":["a"],"tierRubric":[]}
        """)
    }

    // MARK: URLRequest shape (JWS header, path, method)

    @Test func urlRequestAttachesJWSBearerAndContractPath() throws {
        let request = try SynthesisClient.urlRequest(
            endpoint: URL(string: "https://proxy.example.com/api")!,
            body: sampleRequest,
            jws: "abc.def.ghi")
        #expect(request.url?.absoluteString == "https://proxy.example.com/api/v1/synthesize")
        #expect(request.httpMethod == "POST")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer abc.def.ghi")
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
        #expect(request.httpBody != nil)
    }

    @Test func urlRequestOmitsAuthorizationWithoutJWS() throws {
        let request = try SynthesisClient.urlRequest(
            endpoint: URL(string: "https://proxy.example.com")!,
            body: sampleRequest,
            jws: nil)
        #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
    }

    // MARK: Response decoding

    @Test func responseDecodesAtomsAndOptionalCategoryProposal() throws {
        let json = """
        {"atoms":[{"id":"srv-1","title":"Cut a dovetail joint","detail":"By hand",
          "evidencePrompt":"Photo of the joint","tier":2,"capstoneEligible":true,
          "xp":40,"suggestKeywords":["dovetail"]}],
         "category":{"name":"Woodworking","description":"Hand-tool woodworking.",
          "keywords":["wood","chisel"]}}
        """
        let response = try SynthesisClient.decoder()
            .decode(SynthesisResponse.self, from: Data(json.utf8))
        #expect(response.atoms.count == 1)
        #expect(response.atoms.first?.title == "Cut a dovetail joint")
        #expect(response.atoms.first?.tier == 2)
        #expect(response.atoms.first?.capstoneEligible == true)
        #expect(response.category?.name == "Woodworking")
        #expect(response.category?.keywords == ["wood", "chisel"])

        let bare = try SynthesisClient.decoder()
            .decode(SynthesisResponse.self, from: Data(#"{"atoms":[]}"#.utf8))
        #expect(bare.category == nil)
    }

    /// One malformed atom must degrade to sentinel values (the validator
    /// drops it with a visible count) — never fail the whole decode.
    @Test func malformedAtomsDecodeLenientlyToSentinels() throws {
        let json = """
        {"atoms":[{"title":"Only a title"},{"tier":"three","xp":null}]}
        """
        let response = try SynthesisClient.decoder()
            .decode(SynthesisResponse.self, from: Data(json.utf8))
        #expect(response.atoms.count == 2)
        #expect(response.atoms[0].title == "Only a title")
        #expect(response.atoms[0].xp == 0)
        #expect(response.atoms[0].tier == 0)
        #expect(response.atoms[1].title.isEmpty)
        #expect(response.atoms[1].suggestKeywords.isEmpty)
    }

    // MARK: Transport pipeline

    @Test func synthesizeSendsTheRequestAndDecodesTheAnswer() async throws {
        let captured = CapturedRequest()
        let answer = #"{"atoms":[{"title":"T","detail":"D","evidencePrompt":"E","tier":1,"capstoneEligible":false,"xp":25,"suggestKeywords":[]}]}"#
        let client = SynthesisClient(
            endpoint: URL(string: "https://proxy.example.com")!,
            authToken: { "jws-token" },
            transport: { request in
                await captured.set(request)
                return (Data(answer.utf8), HTTPURLResponse(
                    url: request.url!, statusCode: 200,
                    httpVersion: nil, headerFields: nil)!)
            })
        let response = try await client.synthesize(sampleRequest)
        #expect(response.atoms.map(\.title) == ["T"])
        let sent = await captured.request
        #expect(sent?.value(forHTTPHeaderField: "Authorization") == "Bearer jws-token")
        #expect(sent?.url?.absoluteString == "https://proxy.example.com/v1/synthesize")
    }

    @Test func nonSuccessStatusThrowsBadStatus() async throws {
        let client = SynthesisClient(
            endpoint: URL(string: "https://proxy.example.com")!,
            authToken: { nil },
            transport: { request in
                (Data(), HTTPURLResponse(
                    url: request.url!, statusCode: 402,
                    httpVersion: nil, headerFields: nil)!)
            })
        await #expect(throws: SynthesisError.badStatus(402)) {
            _ = try await client.synthesize(sampleRequest)
        }
    }

    @Test func garbageBodyThrowsUndecodableResponse() async throws {
        let client = SynthesisClient(
            endpoint: URL(string: "https://proxy.example.com")!,
            authToken: { nil },
            transport: { request in
                (Data("not json".utf8), HTTPURLResponse(
                    url: request.url!, statusCode: 200,
                    httpVersion: nil, headerFields: nil)!)
            })
        await #expect(throws: SynthesisError.undecodableResponse) {
            _ = try await client.synthesize(sampleRequest)
        }
    }
}

/// Concurrency-safe capture box for the transport closure.
private actor CapturedRequest {
    var request: URLRequest?
    func set(_ newValue: URLRequest) { request = newValue }
}
