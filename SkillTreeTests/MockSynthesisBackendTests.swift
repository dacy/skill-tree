import Foundation
import Testing
@testable import SkillTree

/// The DEBUG fixture mock must flow through the SAME client path as
/// production (design §4): these tests run the bundled fixture through
/// `SynthesisClient.synthesize` + `SynthesizedAtomValidator.validate`, the
/// exact pipeline the review flow uses.
@Suite struct MockSynthesisBackendTests {

    private func mockClient() -> SynthesisClient {
        SynthesisClient(
            endpoint: MockSynthesisBackend.mockEndpoint,
            authToken: { "jws" },
            transport: MockSynthesisBackend.transport(delay: .zero))
    }

    private func request(proposeCategory: Bool? = nil) -> SynthesisRequest {
        SynthesisRequest(
            category: .init(name: "Woodworking", description: "Hand-tool woodworking."),
            tierRubric: TierRubric.descriptions,
            claims: [], sampleEntries: ["Sharpened my chisels"], existingAtoms: [],
            proposeCategory: proposeCategory)
    }

    @Test func fixtureDecodesThroughTheProductionClientPath() async throws {
        let response = try await mockClient().synthesize(request())
        // The bundled fixture: 7 proposals, one invalid on purpose.
        #expect(response.atoms.count == 7)
        // No category proposal unless the request asked for one.
        #expect(response.category == nil)
        // And the production validator accepts 6, dropping the planted
        // out-of-band atom with a visible count — dev runs always exercise
        // the drop-count UI.
        let outcome = try SynthesizedAtomValidator.validate(response.atoms).get()
        #expect(outcome.accepted.count == 6)
        #expect(outcome.droppedCount == 1)
        #expect(outcome.accepted.allSatisfy { SynthesizedAtomValidator.isValid($0) })
        // Fixture spans the ladder and always offers a capstone path.
        #expect(Set(outcome.accepted.map(\.tier)) == [1, 2, 3, 4])
        #expect(outcome.accepted.contains { $0.capstoneEligible })
    }

    @Test func proposeCategoryRequestsGetTheFixtureProposal() async throws {
        let response = try await mockClient().synthesize(request(proposeCategory: true))
        let proposal = try #require(response.category)
        #expect(!proposal.name.isEmpty)
        #expect(!proposal.description.isEmpty)
        #expect(!proposal.keywords.isEmpty)
    }

    @Test func makeClientRoutesToTheMockWhenEnabled() throws {
        let name = "mock-backend-tests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        // Mock off + no endpoint: no client, feature hidden.
        #expect(SynthesisConfiguration.makeClient(
            authToken: { nil }, info: nil, defaults: defaults) == nil)
        // Mock on: a client exists even with no endpoint anywhere.
        defaults.set(true, forKey: SynthesisConfiguration.mockEnabledKey)
        let client = try #require(SynthesisConfiguration.makeClient(
            authToken: { nil }, info: nil, defaults: defaults))
        #expect(client.endpoint == MockSynthesisBackend.mockEndpoint)
    }
}
