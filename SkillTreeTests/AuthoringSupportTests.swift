import Testing
@testable import SkillTree

@Suite struct AuthoringSupportTests {
    @Test func keywordsParseCommaSeparatedNormalizedDeduplicated() {
        #expect(AuthoringSupport.keywords(from: " Wood, sawdust ,CHISEL, ,wood")
            == ["wood", "sawdust", "chisel"])
        #expect(AuthoringSupport.keywords(from: "") == [])
        #expect(AuthoringSupport.keywords(from: " , , ") == [])
    }

    @Test func palettesAreNonEmptyAndWellFormed() {
        #expect(!AuthoringSupport.symbolPalette.isEmpty)
        #expect(AuthoringSupport.colorPalette.allSatisfy { $0.hasPrefix("#") && $0.count == 7 })
    }
}
