import XCTest

/// The reel on the phone, start to finish, with the sample day: PrePro cuts it, plays it, and makes the video.
final class ReelTests: XCTestCase {
    func testTheSampleReelPlaysAndBecomesAVideo() {
        let app = XCUIApplication()
        app.launch()
        let sample = app.buttons["sample-reel"]
        XCTAssertTrue(sample.waitForExistence(timeout: 20))
        sample.tap()
        let preview = app.buttons["reel-preview"]
        XCTAssertTrue(preview.waitForExistence(timeout: 900), "the sample reel should be cut and shown")
        preview.tap()                                            // play
        sleep(2)
        preview.tap()                                            // pause
        let make = app.buttons["export-reel"]
        XCTAssertTrue(make.waitForExistence(timeout: 60))
        make.tap()
        let done = app.staticTexts["export-done"]
        XCTAssertTrue(done.waitForExistence(timeout: 1200), "the video should be made")
        XCTAssertTrue(done.label.contains("1080×1920"), done.label)
        XCTAssertTrue(app.buttons["share-reel"].exists)
        XCTAssertTrue(app.buttons["save-reel"].exists)
    }
}

/// ✓/✕ on the phone: turning "photos move like a camera" off cuts the reel again with still photos, and back on.
final class ReviewTests: XCTestCase {
    func testADecisionTurnsOffAndBackOn() {
        let app = XCUIApplication()
        app.launch()
        let sample = app.buttons["sample-reel"]
        XCTAssertTrue(sample.waitForExistence(timeout: 20))
        sample.tap()
        let motion = app.buttons["decision-photomotion"]
        XCTAssertTrue(motion.waitForExistence(timeout: 900), "the sample reel's decisions should be listed")
        XCTAssertEqual(motion.value as? String, "on")
        motion.tap()
        let off = NSPredicate(format: "value == 'off'")
        expectation(for: off, evaluatedWith: app.buttons["decision-photomotion"])
        waitForExpectations(timeout: 300)
        app.buttons["decision-photomotion"].tap()
        let on = NSPredicate(format: "value == 'on'")
        expectation(for: on, evaluatedWith: app.buttons["decision-photomotion"])
        waitForExpectations(timeout: 300)
    }
}
