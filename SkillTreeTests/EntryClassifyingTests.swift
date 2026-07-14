import Testing
@testable import SkillTree

@Suite struct EntryClassifyingTests {
    private let categories = KnowledgeBaseLibrary.shared.categories.map { CategoryDescriptor(kb: $0) }

    @Test func keywordWrapperMatchesCategoryClassifierAwards() async {
        let text = "Practiced a chord progression on guitar with a metronome"
        let expected = CategoryClassifier.awardMap(for: text, categories: categories)
        let result = await KeywordEntryClassifier().classifyWithReasons(text, categories: categories)
        #expect(result.awards == expected)
        #expect(!expected.isEmpty)
    }

    @Test func keywordWrapperCarriesMatchedKeywordsAsReasons() async {
        let result = await KeywordEntryClassifier()
            .classifyWithReasons("Practiced a chord progression on guitar", categories: categories)
        for categoryId in result.awards.keys {
            #expect(result.reasons[categoryId]?.hasPrefix("matched: ") == true)
        }
    }

    @Test func defaultClassifyReturnsAwardsOnly() async {
        let text = "Opened a pull request fixing the RAG retrieval bug"
        let classifier: any EntryClassifying = KeywordEntryClassifier()
        let awards = await classifier.classify(text, categories: categories)
        let detailed = await classifier.classifyWithReasons(text, categories: categories)
        #expect(awards == detailed.awards)
    }

    @Test func unmatchedTextIsEmpty() async {
        let result = await KeywordEntryClassifier()
            .classifyWithReasons("Had a quiet day and watched the rain", categories: categories)
        #expect(result.isEmpty)
        #expect(result.reasons.isEmpty)
    }
}
