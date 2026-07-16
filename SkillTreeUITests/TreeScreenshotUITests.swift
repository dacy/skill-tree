import XCTest

/// Executor helper, not CI: navigates to a category's skill graph and saves
/// a screenshot to /tmp so tree-rendering changes are visually verifiable
/// without hand-driving the simulator. Runs only when the request file
/// exists (same convention as ModelProbeTests).
///
/// Request: /tmp/tree-screenshot-request.json {"category": "Music"}
final class TreeScreenshotUITests: XCTestCase {
    func testScreenshotCategoryGraph() throws {
        guard let data = FileManager.default.contents(atPath: "/tmp/tree-screenshot-request.json"),
              let request = try? JSONSerialization.jsonObject(with: data) as? [String: String],
              let category = request["category"]
        else { return }

        let app = XCUIApplication()
        app.launch()
        Thread.sleep(forTimeInterval: 2)

        app.buttons["Skills"].tap()
        Thread.sleep(forTimeInterval: 1)

        let card = app.staticTexts[category].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 5), "category card '\(category)' not found")
        card.tap()
        Thread.sleep(forTimeInterval: 2)   // graph fit animation

        let shot = XCUIScreen.main.screenshot()
        try shot.pngRepresentation.write(to: URL(fileURLWithPath: "/tmp/tree-screenshot.png"))
    }
}
