import Foundation
import Testing
@testable import SkillTree

@Suite struct SynthesizedAtomValidatorTests {

    private func atom(
        title: String = "Cut a dovetail joint",
        evidencePrompt: String = "Photo of the joint",
        tier: Int = 2,
        xp: Int = 30
    ) -> SynthesisAtomPayload {
        SynthesisAtomPayload(
            id: "server-id", title: title, detail: "d",
            evidencePrompt: evidencePrompt, tier: tier,
            capstoneEligible: false, xp: xp, suggestKeywords: [])
    }

    private func accepted(
        _ atoms: [SynthesisAtomPayload],
        existingTitles: [String] = []
    ) throws -> SynthesizedAtomValidator.Outcome {
        try SynthesizedAtomValidator.validate(atoms, existingTitles: existingTitles).get()
    }

    // MARK: Every bound

    @Test func boundsMatchTheManualAuthoringRubric() {
        // The exact bounds isValidUserAtom enforces — one rubric for all authors.
        #expect(SynthesizedAtomValidator.tierRange == TreeAssembler.tierRange)
        #expect(SynthesizedAtomValidator.xpRange == XPEngine.dailyLogXPRange)
        #expect(SynthesizedAtomValidator.maxAtoms == 12)
    }

    @Test func tierBoundsAreOneToFive() {
        #expect(!SynthesizedAtomValidator.isValid(atom(tier: 0)))
        #expect(!SynthesizedAtomValidator.isValid(atom(tier: 6)))
        #expect(SynthesizedAtomValidator.isValid(atom(tier: 1)))
        #expect(SynthesizedAtomValidator.isValid(atom(tier: 5)))
    }

    @Test func xpBoundsAreTenToFifty() {
        #expect(!SynthesizedAtomValidator.isValid(atom(xp: 9)))
        #expect(!SynthesizedAtomValidator.isValid(atom(xp: 51)))
        #expect(SynthesizedAtomValidator.isValid(atom(xp: 10)))
        #expect(SynthesizedAtomValidator.isValid(atom(xp: 50)))
    }

    @Test func emptyTitleAndEvidencePromptAreInvalid() {
        #expect(!SynthesizedAtomValidator.isValid(atom(title: "")))
        #expect(!SynthesizedAtomValidator.isValid(atom(title: "   ")))
        #expect(!SynthesizedAtomValidator.isValid(atom(evidencePrompt: "")))
        #expect(!SynthesizedAtomValidator.isValid(atom(evidencePrompt: "\n ")))
    }

    /// The lenient decode's sentinel atom (missing fields) must be invalid —
    /// this is how "schema completeness" is enforced end to end.
    @Test func sentinelDecodedAtomFailsValidation() throws {
        let response = try SynthesisClient.decoder().decode(
            SynthesisResponse.self, from: Data(#"{"atoms":[{"title":"Only a title"}]}"#.utf8))
        #expect(!SynthesizedAtomValidator.isValid(try #require(response.atoms.first)))
    }

    // MARK: Drop-count reporting

    @Test func invalidAtomsAreDroppedWithAVisibleCount() throws {
        let outcome = try accepted([
            atom(title: "Good one"),
            atom(title: "Bad tier", tier: 9),
            atom(title: "Good two"),
            atom(title: "Bad xp", xp: 500),
        ])
        #expect(outcome.accepted.map(\.title) == ["Good one", "Good two"])
        #expect(outcome.droppedCount == 2)
    }

    @Test func responseCapDropsAtomsBeyondTwelve() throws {
        let outcome = try accepted((1...15).map { atom(title: "Milestone \($0)") })
        #expect(outcome.accepted.count == 12)
        #expect(outcome.droppedCount == 3)
        #expect(outcome.accepted.first?.title == "Milestone 1")
        #expect(outcome.accepted.last?.title == "Milestone 12")
    }

    @Test func duplicateTitlesAreDroppedDefensively() throws {
        let outcome = try accepted(
            [atom(title: "Cut a joint"), atom(title: "  cut a JOINT "), atom(title: "New one")],
            existingTitles: ["Build a Box"])
        #expect(outcome.accepted.map(\.title) == ["Cut a joint", "New one"])
        #expect(outcome.droppedCount == 1)
        // Against the existing pool too, case- and whitespace-insensitively.
        let against = try accepted(
            [atom(title: "build a box"), atom(title: "Fresh")],
            existingTitles: ["Build a Box"])
        #expect(against.accepted.map(\.title) == ["Fresh"])
        #expect(against.droppedCount == 1)
    }

    // MARK: Failure, never silent empty success

    @Test func emptyResponseIsAFailure() {
        #expect(SynthesizedAtomValidator.validate([])
            == .failure(.emptyResponse))
    }

    @Test func allInvalidIsAFailureCarryingTheDropCount() {
        let result = SynthesizedAtomValidator.validate([
            atom(tier: 0), atom(xp: 9), atom(title: ""),
        ])
        #expect(result == .failure(.allInvalid(dropped: 3)))
    }

    @Test func allDuplicatesIsAFailureToo() {
        let result = SynthesizedAtomValidator.validate(
            [atom(title: "Build a box")], existingTitles: ["Build a box"])
        #expect(result == .failure(.allInvalid(dropped: 1)))
    }

    @Test func validationIsDeterministic() throws {
        let input = (1...20).map {
            atom(title: "Milestone \($0)", tier: $0 % 7, xp: 10 + $0)
        }
        let first = SynthesizedAtomValidator.validate(input)
        for _ in 0..<10 {
            #expect(SynthesizedAtomValidator.validate(input) == first)
        }
    }
}
