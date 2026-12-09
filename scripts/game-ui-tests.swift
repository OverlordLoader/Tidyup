import XCTest

final class GameFlowUITests: XCTestCase {
    private let app = XCUIApplication(bundleIdentifier: "app.tidyup.game")

    override func setUpWithError() throws {
        continueAfterFailure = false
        app.launchArguments = ["--ui-testing", "-tidyup.store.magicPour", "2"]
        app.launch()
    }

    private func ready(_ element: XCUIElement, seconds: Double = 15) {
        let wait = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == true AND enabled == true"), object: element)
        XCTAssertEqual(XCTWaiter.wait(for: [wait], timeout: seconds), .completed)
    }

    private func capture(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testPlayMagicUndoRelaunchWinNextAndLevels() throws {
        ready(app.buttons["Play"])
        // Package A: fresh home HUD shows the starting economy and level.
        XCTAssertEqual(app.staticTexts["coins-balance"].label, "Coins 0")
        XCTAssertEqual(app.staticTexts["gems-balance"].label, "Gems 0")
        XCTAssertEqual(app.staticTexts["player-level"].label, "Level 1")
        capture("home-hud")
        app.buttons["Play"].tap()
        ready(app.buttons["level-1"])
        app.buttons["level-1"].tap()
        let tube = app.buttons["tube-0"]
        ready(tube)
        capture("level-1-before")

        let originalDescription = tube.label
        let magic = app.buttons["Magic Pour"]
        ready(magic)
        XCTAssertEqual(magic.value as? String, "2 boosters")
        magic.tap()
        ready(app.buttons["Undo"])
        capture("magic-pour-completed")
        app.buttons["Undo"].tap()
        ready(tube)
        XCTAssertEqual(tube.label, originalDescription)
        XCTAssertEqual(magic.value as? String, "1 boosters")

        let board = LevelGenerator.generate(index: 0).tubes
        let solution = try XCTUnwrap(magicPourSolution(board))
        let first = try XCTUnwrap(solution.first)
        app.buttons["tube-\(first.from)"].tap()
        app.buttons["tube-\(first.to)"].tap()
        ready(app.buttons["Undo"])
        let savedSource = app.buttons["tube-\(first.from)"].label
        let savedDestination = app.buttons["tube-\(first.to)"].label
        app.terminate()
        app.launch()
        ready(app.buttons["Play"])
        app.buttons["Play"].tap()
        ready(app.buttons["level-1"])
        app.buttons["level-1"].tap()
        ready(tube)
        XCTAssertEqual(app.buttons["tube-\(first.from)"].label, savedSource)
        XCTAssertEqual(app.buttons["tube-\(first.to)"].label, savedDestination)
        XCTAssertTrue(app.buttons["Undo"].isEnabled)
        XCTAssertEqual(app.buttons["Magic Pour"].value as? String, "1 boosters")
        app.buttons["Undo"].tap()
        ready(tube)

        for move in solution {
            ready(app.buttons["tube-\(move.from)"])
            app.buttons["tube-\(move.from)"].tap()
            app.buttons["tube-\(move.to)"].tap()
        }
        ready(app.buttons["Next"])
        // Package A: first win pays 20 coins + 5 streak bonus, +100 XP,
        // which levels 1 -> 2 and pays 50 coins + 1 booster (75 total).
        XCTAssertEqual(app.staticTexts["win-reward"].label, "+25 coins, +100 XP")
        XCTAssertTrue(app.staticTexts["level-up-celebration"].exists)
        capture("level-up")
        capture("level-1-win")
        app.buttons["Next"].tap()
        ready(app.buttons["tube-0"])
        XCTAssertTrue(app.staticTexts["Level 2"].exists)
        app.buttons["Back to levels"].tap()
        ready(app.buttons["level-2"])
        // Leaving level 2 unwon ends the current streak (best kept), but
        // the 75 earned coins stay on the levels HUD.
        XCTAssertEqual(app.staticTexts["coins-balance"].label, "Coins 75")
        XCTAssertEqual(app.staticTexts["gems-balance"].label, "Gems 0")
        capture("levels-hud")
        XCTAssertFalse(app.staticTexts["Level Complete!"].exists)
        capture("levels-after-next")
        app.buttons["Settings"].tap()
        // Product lookup may report the real simulator's unavailable store.
        // Wait for that lookup to settle, then dismiss only its informational alert.
        let storeAlert = app.alerts["Store"]
        let lookupSettled = XCTNSPredicateExpectation(predicate: NSPredicate { [self] _, _ in
            app.buttons["Retry loading store"].exists || storeAlert.exists
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [lookupSettled], timeout: 30), .completed)
        if storeAlert.waitForExistence(timeout: 2) {
            capture("settings-store-feedback")
            storeAlert.buttons["OK"].tap()
        }
        ready(app.buttons["Retry loading store"])
        ready(app.buttons["Done"])
        capture("settings-appearance")
        app.buttons["Done"].tap()
        ready(app.buttons["level-2"])
        XCUIDevice.shared.press(.home)
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        if !springboard.icons["Tidy Up!"].waitForExistence(timeout: 5) { springboard.swipeLeft() }
        XCTAssertTrue(springboard.icons["Tidy Up!"].waitForExistence(timeout: 5))
        let icon = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        icon.name = "installed-icon-home-screen"
        icon.lifetime = .keepAlways
        add(icon)
    }

    func testRetentionEconomyAndStats() throws {
        // Runs after the journey test in the same simulator: level 1 cleared
        // (first win: 20 coins + 5 streak bonus + 50 level-up coins = 75),
        // player level 2, streak ended by leaving level 2 unwon (best kept).
        app.terminate()
        app.launch()
        ready(app.buttons["Play"])
        XCTAssertEqual(app.staticTexts["coins-balance"].label, "Coins 75")
        XCTAssertEqual(app.staticTexts["gems-balance"].label, "Gems 0")
        XCTAssertEqual(app.staticTexts["player-level"].label, "Level 2")
        app.buttons["Play"].tap()
        ready(app.buttons["level-2"])
        let starsText = app.staticTexts
            .matching(NSPredicate(format: "label CONTAINS '/ 150'")).firstMatch.label
        let totalStars = Int(starsText.split(separator: " ").first ?? "") ?? -1
        XCTAssertGreaterThanOrEqual(totalStars, 1)
        app.buttons["Stats"].tap()
        ready(app.buttons["Done"])
        XCTAssertEqual(app.staticTexts["stat-levels-cleared"].label, "1")
        XCTAssertEqual(app.staticTexts["stat-total-stars"].label, "\(totalStars)")
        XCTAssertEqual(app.staticTexts["stat-current-streak"].label, "0")
        XCTAssertEqual(app.staticTexts["stat-best-streak"].label, "1")
        XCTAssertEqual(app.staticTexts["stat-daily-streak"].label, "1")
        XCTAssertEqual(app.staticTexts["stat-chests-opened"].label, "0")
        XCTAssertEqual(app.staticTexts["stat-player-level"].label, "Level 2")
        XCTAssertTrue(app.staticTexts["stat-perfect-levels"].exists)
        capture("stats-page")
        app.buttons["Done"].tap()
        ready(app.buttons["level-2"])
    }

    func testFinalLevelLayoutAndTouchTargets() throws {
        app.terminate()
        app.launchArguments += ["-tidyup.unlocked", "50"]
        app.launch()
        ready(app.buttons["Play"])
        app.buttons["Play"].tap()
        if !app.buttons["level-50"].isHittable { app.swipeUp() }
        ready(app.buttons["level-50"])
        app.buttons["level-50"].tap()
        ready(app.buttons["tube-0"])
        XCTAssertTrue(app.staticTexts["Level 50"].exists)
        let count = LevelGenerator.generate(index: 49).tubes.count
        var frames: [CGRect] = []
        for index in 0..<count {
            let button = app.buttons["tube-\(index)"]
            XCTAssertTrue(button.isHittable)
            XCTAssertGreaterThanOrEqual(button.frame.width, 44)
            XCTAssertTrue(app.frame.contains(button.frame))
            for other in frames { XCTAssertFalse(other.intersects(button.frame)) }
            frames.append(button.frame)
        }
        capture("level-50-layout")
    }
}
