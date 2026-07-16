import XCTest

/// Phase C ship-gate, Task 10 Step 4: the 20-entry labeled accuracy eval,
/// driven through the real composer UI exactly as the executor checklist
/// describes — open composer, enter the text, wait for the ✦ refinement
/// (or 10 s), record the refined chips. Scoring happens outside the test
/// (tools/score_phasec_eval.py) from the JSON this writes.
///
/// This is an executor harness, not CI: it needs the model file installed
/// in the app container and takes several minutes. It lives in its own
/// scheme (SkillTreeUITests) so `xcodebuild test -scheme SkillTree` never
/// runs it.
final class PhaseCEvalUITests: XCTestCase {

    /// (entry text, expected primary category id, also-acceptable id) —
    /// verbatim from the plan's Task 10 Step 4 table.
    static let evalTable: [(text: String, expected: String, alsoOK: String?)] = [
        ("Pair-programmed the ETL migration and got the dashboard live", "data-science", "software-engineering"),
        ("Rehearsed my conference talk twice and tightened the opening", "public-speaking", nil),
        ("Ran 8k this morning, legs felt strong", "health-fitness", nil),
        ("Set up a Terraform module for our staging VPC", "cloud-architecture", nil),
        ("Practiced barre chords for 30 minutes", "music", nil),
        ("Wrote 800 words of the second chapter", "writing", nil),
        ("Had a 1:1 with my new direct report and set growth goals", "leadership-management", nil),
        ("Rebalanced my index funds and topped up the emergency fund", "personal-finance", nil),
        ("Finished an Anki session and shadowed a French podcast", "languages", nil),
        ("Sketched three thumbnail compositions for the poster", "visual-art-design", nil),
        ("Interviewed two customers about pricing and updated the pitch deck", "business-entrepreneurship", nil),
        ("Quantized the model and cut inference latency 40%", "ai-infrastructure", "ai-engineering"),
        ("Added function calling to our support chatbot", "ai-engineering", "software-engineering"),
        ("Cleaned the survey data and ran a cohort analysis in pandas", "data-science", nil),
        ("Refactored the auth module and added unit tests", "software-engineering", nil),
        ("Did meal prep for the week right after the gym", "health-fitness", nil),
        ("Moderated the panel and handled the audience Q&A", "public-speaking", "leadership-management"),
        ("Migrated our API to serverless and set up autoscaling", "cloud-architecture", "software-engineering"),
        ("Recorded a vocal take and mixed the track in Logic", "music", nil),
        ("Deployed the RAG evals pipeline on the GPU cluster", "ai-engineering", "ai-infrastructure"),
    ]

    /// Where the results JSON lands on the host (simulator processes share the
    /// Mac filesystem, so an absolute /tmp path is host-visible).
    static let reportPath = "/tmp/phasec-eval-results.json"

    func testTwentyEntryAccuracyEval() throws {
        let app = XCUIApplication()
        app.launch()

        // Let the launch sweep finish its re-attempts so the runtime actor
        // is idle before we measure composer refinement latencies.
        Thread.sleep(forTimeInterval: 20)
        dismissAlertIfPresent(app)

        // Warm-up generation (not scored): the first inference pays model
        // load + Metal shader compilation; on hardware that cost lands at
        // Download time, so the envelope is measured warm.
        runEntry(app, text: "Warmed up the model runtime", refinedTimeout: 90)

        var results: [[String: Any]] = []

        for (index, item) in Self.evalTable.enumerated() {
            if app.state != .runningForeground {
                NSLog("PHASEC_EVAL|app not running before entry %d — relaunching", index + 1)
                app.launch()
                Thread.sleep(forTimeInterval: 10)
            }
            dismissAlertIfPresent(app)

            // Open the composer from the Today tab.
            let composerButton = app.buttons.matching(
                NSPredicate(format: "label CONTAINS[c] 'accomplish'")
            ).firstMatch
            XCTAssertTrue(composerButton.waitForExistence(timeout: 10),
                          "Composer button not found for entry \(index + 1)")
            composerButton.tap()

            // The multiline TextField is exposed as a text view; it
            // autofocuses, but tap to be deterministic.
            let editor = app.textViews.firstMatch.exists
                ? app.textViews.firstMatch
                : app.textFields.firstMatch
            XCTAssertTrue(editor.waitForExistence(timeout: 5),
                          "Composer editor not found for entry \(index + 1)")
            editor.tap()
            editor.typeText(item.text)

            // Wait for the on-device refinement caption (10 s envelope,
            // +2 s grace so a 9.9 s landing isn't scored as a timeout).
            let refinedLabel = app.staticTexts["✦ Refined on-device"]
            let typedAt = Date()
            let refined = refinedLabel.waitForExistence(timeout: 12)
            let elapsed = Date().timeIntervalSince(typedAt)

            // Small settle so chips re-render from the refinement.
            if refined { Thread.sleep(forTimeInterval: 0.5) }

            // Chips carry accessibility labels "<Category Name>, <xp> points".
            let chipQuery = app.descendants(matching: .any).matching(
                NSPredicate(format: "label MATCHES %@", ".*, \\d+ points")
            )
            var chips: [String] = []
            for i in 0..<min(chipQuery.count, 8) {
                chips.append(chipQuery.element(boundBy: i).label)
            }

            let record: [String: Any] = [
                "index": index + 1,
                "text": item.text,
                "expected": item.expected,
                "alsoOK": item.alsoOK ?? "",
                "refined": refined,
                "waitSeconds": (elapsed * 10).rounded() / 10,
                "chips": chips,
            ]
            results.append(record)
            if let line = try? JSONSerialization.data(withJSONObject: record),
               let s = String(data: line, encoding: .utf8) {
                NSLog("PHASEC_EVAL|%@", s)
                appendLine(s, to: Self.reportPath + "l")   // .jsonl, crash-safe
            }

            app.buttons["Cancel"].tap()
            XCTAssertTrue(
                app.buttons["Log It"].waitForNonExistence(timeout: 5),
                "Composer sheet did not dismiss after entry \(index + 1)")
        }

        let data = try JSONSerialization.data(
            withJSONObject: results, options: [.prettyPrinted, .sortedKeys])
        try data.write(to: URL(fileURLWithPath: Self.reportPath))
        NSLog("PHASEC_EVAL_DONE|wrote %d records to %@", results.count, Self.reportPath)
    }

    /// Types one composer entry, waits for the ✦ refinement, cancels.
    /// Used for the unscored warm-up; scored entries inline the same flow
    /// so they can record chips and timing.
    private func runEntry(_ app: XCUIApplication, text: String, refinedTimeout: TimeInterval) {
        let composerButton = app.buttons.matching(
            NSPredicate(format: "label CONTAINS[c] 'accomplish'")
        ).firstMatch
        guard composerButton.waitForExistence(timeout: 10) else { return }
        composerButton.tap()
        let editor = app.textViews.firstMatch.exists
            ? app.textViews.firstMatch
            : app.textFields.firstMatch
        guard editor.waitForExistence(timeout: 5) else { return }
        editor.tap()
        editor.typeText(text)
        let refined = app.staticTexts["✦ Refined on-device"].waitForExistence(timeout: refinedTimeout)
        NSLog("PHASEC_EVAL|warmup refined=%d", refined ? 1 : 0)
        app.buttons["Cancel"].tap()
        _ = app.buttons["Log It"].waitForNonExistence(timeout: 5)
    }

    private func appendLine(_ line: String, to path: String) {
        let data = (line + "\n").data(using: .utf8)!
        if let handle = FileHandle(forWritingAtPath: path) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: data)
        } else {
            try? data.write(to: URL(fileURLWithPath: path))
        }
    }

    private func dismissAlertIfPresent(_ app: XCUIApplication) {
        let alert = app.alerts.firstMatch
        guard alert.exists else { return }
        NSLog("PHASEC_EVAL|dismissing alert: %@", alert.label)
        let ok = alert.buttons["OK"]
        if ok.exists { ok.tap() } else { alert.buttons.firstMatch.tap() }
        _ = alert.waitForNonExistence(timeout: 3)
    }
}
