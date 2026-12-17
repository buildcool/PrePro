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
