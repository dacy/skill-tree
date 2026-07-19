import Foundation
import Testing
@testable import SkillTree

@Suite struct TagEditingTests {
    @Test func commitPendingTagFoldsTheFragmentInAndClearsIt() {
        var tags = ["work"]
        var fragment = "  Side-Project "
        TagEditorField.commitPendingTag(&fragment, into: &tags)
        #expect(tags == ["work", "side-project"])
        #expect(fragment.isEmpty)
    }

    @Test func commitPendingTagIgnoresEmptiesAndDuplicates() {
        var tags = ["work"]
        var empty = "   "
        TagEditorField.commitPendingTag(&empty, into: &tags)
        #expect(tags == ["work"])
        var duplicate = "WORK"
        TagEditorField.commitPendingTag(&duplicate, into: &tags)
        #expect(tags == ["work"])
    }

    @Test func claimTagsDefaultFromTheLensContext() {
        #expect(ClaimDetailView.defaultTags(for: Lens(tag: "work")) == ["work"])
        #expect(ClaimDetailView.defaultTags(for: .all) == [])
        #expect(ClaimDetailView.defaultTags(for: Lens(dateRange: .distantPast ... .distantFuture)) == [])
    }
}
