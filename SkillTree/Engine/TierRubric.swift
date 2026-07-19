import Foundation

/// GAMIFICATION §1.3: the Dreyfus rubric, one line per tier 1–5. Shown
/// inline in the atom editor's tier picker and sent verbatim as `tierRubric`
/// in synthesis requests (spec §3) so the backend calibrates atoms to the
/// same ladder the user authors against.
enum TierRubric {
    static let descriptions = [
        "Follow a recipe end-to-end; first contact with real materials.",
        "Recognize recurring situations; complete small unaided tasks.",
        "Plan and execute a multi-step project; troubleshoot deliberately.",
        "Fluent performance; teach others; handle novel situations.",
        "Recognized capability; original contribution; intuition over rules.",
    ]
}
