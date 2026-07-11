import Testing
@testable import SkillTree

@Suite struct SmokeTests {
    @Test func contentLoads() {
        #expect(ContentLibrary.shared.domains.count == 14)
    }
}
