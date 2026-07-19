import Foundation

/// Client-side validation of synthesized atoms (spec §3): schema
/// completeness, tier 1–5, XP 10–50, non-empty title/evidencePrompt, and the
/// ≤12-per-response cap [E-decision]. Invalid atoms are dropped with a
/// visible count ("N suggestions didn't meet the bar and were discarded");
/// an all-invalid or empty response surfaces as a failure, never a silent
/// empty success. Titles are deduplicated defensively — within the response
/// and against the category's existing pool ([E-decision]: the prompt burden
/// of avoiding duplicates is the backend's; the client just refuses them).
///
/// Pure and deterministic: same input, same outcome, no clock, no randomness.
enum SynthesizedAtomValidator {
    /// Cap per response [E-decision ≤ 12].
    static let maxAtoms = 12
    /// The same bounds every manually authored atom satisfies
    /// (`AppStore.isValidUserAtom`): one rubric, whatever the author.
    static let tierRange = TreeAssembler.tierRange      // 1...5
    static let xpRange = XPEngine.dailyLogXPRange       // 10...50

    struct Outcome: Equatable {
        /// Valid, deduplicated atoms in response order, capped at `maxAtoms`.
        var accepted: [SynthesisAtomPayload]
        /// Proposals discarded (invalid + duplicate + over-cap) — shown in
        /// the review UI so dropping is never silent.
        var droppedCount: Int
    }

    enum Failure: Error, Equatable, LocalizedError {
        /// The backend answered with no atoms at all.
        case emptyResponse
        /// Every proposed atom was discarded.
        case allInvalid(dropped: Int)

        var errorDescription: String? {
            switch self {
            case .emptyResponse:
                return "The model returned no milestone suggestions."
            case .allInvalid(let dropped):
                return "None of the \(dropped) suggestions met the milestone bar."
            }
        }
    }

    /// Schema completeness collapses into bounds checks on purpose: the
    /// lenient payload decode turns missing fields into out-of-bounds
    /// sentinels (`""`, `0`), which fail here.
    static func isValid(_ atom: SynthesisAtomPayload) -> Bool {
        tierRange.contains(atom.tier)
            && xpRange.contains(atom.xp)
            && !atom.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !atom.evidencePrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// `existingTitles`: raw titles already in the category's effective pool
    /// (KB ∪ user atoms); matching is trimmed + case-insensitive.
    static func validate(
        _ atoms: [SynthesisAtomPayload],
        existingTitles: some Sequence<String> = []
    ) -> Result<Outcome, Failure> {
        guard !atoms.isEmpty else { return .failure(.emptyResponse) }
        var seenTitles = Set(existingTitles.map(normalizedTitle))
        var accepted: [SynthesisAtomPayload] = []
        var dropped = 0
        for atom in atoms {
            let key = normalizedTitle(atom.title)
            guard isValid(atom), !seenTitles.contains(key), accepted.count < maxAtoms else {
                dropped += 1
                continue
            }
            seenTitles.insert(key)
            accepted.append(atom)
        }
        guard !accepted.isEmpty else { return .failure(.allInvalid(dropped: dropped)) }
        return .success(Outcome(accepted: accepted, droppedCount: dropped))
    }

    static func normalizedTitle(_ title: String) -> String {
        title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
}
