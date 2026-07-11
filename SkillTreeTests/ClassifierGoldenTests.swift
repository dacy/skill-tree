import Foundation
import Testing
@testable import SkillTree

/// Golden tests pinning the V1 keyword-classifier award math before the
/// category classifier reuses it. Expected values were computed from the
/// current implementation over the real content pack; if these break, the
/// award math changed — which must be a deliberate classifierVersion bump.
@Suite struct ClassifierGoldenTests {
    private func awards(_ text: String) -> [String: Int] {
        let result = Classifier.classify(text, content: ContentLibrary.shared, completedMilestoneIds: [])
        return Dictionary(uniqueKeysWithValues: result.awards.map { ($0.domainId, $0.xp) })
    }

    @Test func singleDomainPhraseAndWordHits() {
        // ai-engineering: prompt(+1) system prompt(+2.5) rag(+1) agent(+1)
        // hallucination(+1) = 6.5 -> xp 10 + Int(6.5*4) + 0 = 36
        let text = "Wrote a system prompt for our RAG agent and fixed a hallucination"
        #expect(awards(text) == ["ai-engineering": 36])
    }

    @Test func singleDomainMixedHits() {
        // software-engineering: pull request(+2.5) backend(+1) = 3.5 -> xp 24
        let text = "Refactored the backend and reviewed a pull request from my teammate"
        #expect(awards(text) == ["software-engineering": 24])
    }

    @Test func noMatchYieldsEmpty() {
        #expect(awards("Watered the plants and made a sandwich").isEmpty)
    }

    @Test func effortBonusAndXPCap() {
        // ai-infrastructure: model serving(+2.5) gpu(+1) gpu cluster(+2.5)
        // pytorch(+1) serving endpoint(+2.5) = 9.5; 16 unique tokens -> bonus 1
        // xp = min(50, 10 + 38 + 1) = 49. ai-engineering's transformer hit (1.0)
        // falls below the 0.35 * topScore threshold and is dropped.
        let text = "Fine-tuning a transformer on our gpu cluster with pytorch, then shipped the model serving endpoint"
        #expect(awards(text) == ["ai-infrastructure": 49])
    }

    @Test func multiDomainSplit() {
        // software-engineering: code review(+2.5) shipped a feature(+2.5)
        // codebase(+1) = 6.0 -> xp 10+24+1 = 35
        // ai-engineering: chatbot(+1) claude api(+2.5) = 3.5 -> xp 10+14+1 = 25
        let text = "Built a chatbot with the claude api and shipped a feature to the codebase after code review"
        #expect(awards(text) == ["software-engineering": 35, "ai-engineering": 25])
    }

    @Test func domainNamesAreNotV1Keywords() {
        // V1 has no name/alias matching; the category classifier adds it.
        // Pin the V1 behavior so the difference stays a documented upgrade.
        #expect(awards("spent an hour on ai engineering practice").isEmpty)
    }
}
