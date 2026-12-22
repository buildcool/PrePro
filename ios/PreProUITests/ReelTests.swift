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
        let smooth = expectation(for: NSPredicate(format: "value == 'smooth playback'"), evaluatedWith: preview)
        wait(for: [smooth], timeout: 900)                        // the small preview video, made in the background
        preview.tap()                                            // play it
        sleep(2)
        preview.tap()                                            // pause
        XCTAssertEqual(preview.label, "Play the reel")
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

/// ✓/✕ on the phone: turning "photos move like a camera" off cuts the reel again with still photos, and back on; then
/// a typed note. At a large accessibility text size, so every control must still be reachable and tappable.
final class ReviewTests: XCTestCase {
    func testADecisionTurnsOffAndBackOn() {
        let app = XCUIApplication()
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"]
        app.launch()
        let sample = app.buttons["sample-reel"]
        XCTAssertTrue(sample.waitForExistence(timeout: 20))
        sample.tap()
        let motion = app.buttons["decision-photomotion"]
        XCTAssertTrue(motion.waitForExistence(timeout: 900), "the sample reel's decisions should be listed")
        XCTAssertEqual(motion.value as? String, "on")
        flip(app, to: "off")
        flip(app, to: "on")
        note(app)
    }

    /// A typed note: "no music" turns the music off (its decision shows off), PrePro answers in a line, and deleting
    /// the note brings the music back.
    private func note(_ app: XCUIApplication) {
        let field = app.textFields["note-field"]
        for _ in 0..<16 where !field.isHittable { app.swipeUp() }
        XCTAssertTrue(field.waitForExistence(timeout: 60), "the note box should be under the decisions")
        let music = app.buttons["decision-music:reel"]
        let hadMusic = music.exists && (music.value as? String) == "on"
        field.tap()
        field.typeText("no music\n")
        let row = app.descendants(matching: .any)["note-c1"]
        XCTAssertTrue(row.waitForExistence(timeout: 300), "the note and PrePro's answer should be listed")
        guard hadMusic else { return }
        let off = expectation(for: NSPredicate(format: "value == 'off'"), evaluatedWith: music)
        wait(for: [off], timeout: 300)
        let delete = row.buttons["Delete this note"].exists ? row.buttons["Delete this note"] : app.buttons["Delete this note"]
        for _ in 0..<16 where !delete.isHittable { app.swipeUp() }
        let ready = expectation(for: NSPredicate(format: "isEnabled == true AND isHittable == true"), evaluatedWith: delete)
        wait(for: [ready], timeout: 120)
        delete.tap()
        let on = expectation(for: NSPredicate(format: "value == 'on'"), evaluatedWith: music)
        wait(for: [on], timeout: 300)
    }

    /// Brings the decision on screen, waits until it can be tapped (not while the reel is being cut), taps it and
    /// waits for its new value; on a miss, says what the app shows.
    private func flip(_ app: XCUIApplication, to value: String) {
        let motion = app.buttons["decision-photomotion"]
        for _ in 0..<16 where !motion.isHittable { app.swipeUp() }
        let ready = expectation(for: NSPredicate(format: "isEnabled == true AND isHittable == true"), evaluatedWith: motion)
        wait(for: [ready], timeout: 120)
        motion.tap()
        let deadline = Date().addingTimeInterval(300)
        while Date() < deadline {
            if (motion.value as? String) == value { return }
            if app.staticTexts["reel-failure"].exists { break }
            sleep(1)
        }
        let shown = app.staticTexts["reel-failure"].exists ? app.staticTexts["reel-failure"].label : "no failure shown"
        XCTFail("decision-photomotion should be \(value), is \(motion.value ?? "nil") (enabled \(motion.isEnabled), hittable \(motion.isHittable)); app says: \(shown)")
        print(app.debugDescription)
    }
}

/// A reel from videos on the phone, with the sample clips: a day in my life is cut, plays, and becomes a video.
final class VideoReelTests: XCTestCase {
    func testTheSampleDayOfClipsIsCutAndBecomesAVideo() {
        let app = XCUIApplication()
        app.launch()
        let sample = app.buttons["sample-video-reel"]
        for _ in 0..<8 where !(sample.exists && sample.isHittable) { app.swipeUp() }
        XCTAssertTrue(sample.waitForExistence(timeout: 20))
        sample.tap()
        let preview = app.buttons["reel-preview"]
        let failure = app.staticTexts["video-reel-failure"]
        let shown = preview.waitForExistence(timeout: 1200)
        XCTAssertTrue(shown, "the sample day should be cut and shown" + (failure.exists ? "; app says: \(failure.label)" : ""))
        guard shown else { return }
        preview.tap()
        sleep(2)
        preview.tap()
        let make = app.buttons["export-reel"]
        for _ in 0..<4 where !(make.exists && make.isHittable) { app.swipeUp() }
        XCTAssertTrue(make.waitForExistence(timeout: 60))
        make.tap()
        let done = app.staticTexts["export-done"]
        XCTAssertTrue(done.waitForExistence(timeout: 1800), "the video should be made")
        XCTAssertTrue(done.label.contains("1080×1920"), done.label)
    }
}
