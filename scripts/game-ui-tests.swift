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

    func testZDailyChallengeGiftAndWheel() throws {
        // Runs last (alphabetical): the journey test already won level 1
        // (75 coins, level 2, 100/200 XP) and the retention test verified it.
        app.terminate()
        app.launch()
        ready(app.buttons["Play"])
        XCTAssertEqual(app.staticTexts["coins-balance"].label, "Coins 75")
        XCTAssertEqual(app.staticTexts["gems-balance"].label, "Gems 0")
        XCTAssertEqual(app.staticTexts["player-level"].label, "Level 2")

        // The daily board is deterministic from the UTC-date seed — the same
        // seed DailyStore uses (dayNumber * golden ratio + 0xD411CAFE).
        let dayNumber = Int(Date().timeIntervalSince1970 / 86400)
        let seed = UInt64(dayNumber) &* 0x9E3779B97F4A7C15 &+ 0xD411_CAFE
        let def = LevelGenerator.generateDaily(seed: seed)
        XCTAssertEqual(def.tubes.count, 6)
        let solution = try XCTUnwrap(magicPourSolution(def.tubes, nodeLimit: 100_000, depthLimit: 128))

        app.buttons["daily-challenge"].tap()
        ready(app.buttons["tube-0"])
        XCTAssertTrue(app.staticTexts["daily-title"].exists)
        capture("daily-board-before")
        for (offset, move) in solution.enumerated() {
            ready(app.buttons["tube-\(move.from)"])
            app.buttons["tube-\(move.from)"].tap()
            app.buttons["tube-\(move.to)"].tap()
            if offset == 1 {
                // Realistic mid-run state for the fun check: dense, colorful,
                // several tubes part-filled — never a sparse empty board.
                capture("daily-board-midrun")
            }
        }
        XCTAssertTrue(app.staticTexts["Daily Complete!"].waitForExistence(timeout: 15))
        // Daily win pays 30 coins + 50 XP (no level-up at 100 -> 150/200 XP).
        XCTAssertEqual(app.staticTexts["win-reward"].label, "+30 coins, +50 XP")
        XCTAssertTrue(app.buttons["share-daily-result"].exists)
        capture("daily-win")
        app.buttons["Levels"].tap()
        ready(app.buttons["Play"])
        XCTAssertEqual(app.staticTexts["coins-balance"].label, "Coins 105")
        XCTAssertEqual(app.staticTexts["gems-balance"].label, "Gems 0")
        XCTAssertTrue(app.buttons["daily-challenge"].label.contains("completed"))

        // Replaying today's daily pays nothing the second time.
        app.buttons["daily-challenge"].tap()
        ready(app.buttons["tube-0"])
        for move in solution {
            ready(app.buttons["tube-\(move.from)"])
            app.buttons["tube-\(move.from)"].tap()
            app.buttons["tube-\(move.to)"].tap()
        }
        XCTAssertTrue(app.staticTexts["Daily Complete!"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.staticTexts["daily-replay-note"].exists)
        XCTAssertFalse(app.staticTexts["win-reward"].exists)
        app.buttons["Levels"].tap()
        ready(app.buttons["Play"])
        XCTAssertEqual(app.staticTexts["coins-balance"].label, "Coins 105")

        // Daily gift: day 1 pays 30 coins; a second claim the same day is refused.
        app.buttons["daily-gift"].tap()
        ready(app.buttons["claim-gift"])
        capture("daily-gift")
        app.buttons["claim-gift"].tap()
        XCTAssertTrue(app.staticTexts["gift-claimed"].waitForExistence(timeout: 5))
        app.buttons["Done"].tap()
        ready(app.buttons["Play"])
        XCTAssertEqual(app.staticTexts["coins-balance"].label, "Coins 135")
        app.buttons["daily-gift"].tap()
        ready(app.buttons["Done"])
        XCTAssertTrue(app.staticTexts["gift-claimed"].exists)
        XCTAssertFalse(app.buttons["claim-gift"].exists)
        capture("daily-gift-claimed")
        app.buttons["Done"].tap()
        ready(app.buttons["Play"])

        // Bonus wheel: streak is 1, so tier-0 prizes apply; every segment
        // pays coins, so the coin delta must be one of the tier-0 values.
        app.buttons["bonus-wheel"].tap()
        ready(app.buttons["spin-wheel"])
        capture("bonus-wheel")
        app.buttons["spin-wheel"].tap()
        XCTAssertTrue(app.staticTexts["wheel-result"].waitForExistence(timeout: 15))
        let resultLabel = app.staticTexts["wheel-result"].label
        let wonCoins = Int(resultLabel.split(separator: " ").first(where: { $0.hasPrefix("+") })?.dropFirst() ?? "") ?? -1
        XCTAssertTrue([20, 25, 30, 35, 40, 45, 50].contains(wonCoins), "wheel paid \(wonCoins)")
        capture("wheel-result")
        app.buttons["Done"].tap()
        ready(app.buttons["Play"])
        XCTAssertEqual(app.staticTexts["coins-balance"].label, "Coins \(135 + wonCoins)")
        // A second spin the same day is refused, including after relaunch.
        app.buttons["bonus-wheel"].tap()
        ready(app.buttons["Done"])
        XCTAssertFalse(app.buttons["spin-wheel"].isEnabled)
        XCTAssertTrue(app.staticTexts["wheel-spun-today"].exists)
        app.buttons["Done"].tap()
        app.terminate()
        app.launch()
        ready(app.buttons["Play"])
        XCTAssertEqual(app.staticTexts["coins-balance"].label, "Coins \(135 + wonCoins)")
        app.buttons["bonus-wheel"].tap()
        ready(app.buttons["Done"])
        XCTAssertFalse(app.buttons["spin-wheel"].isEnabled)
        XCTAssertTrue(app.staticTexts["wheel-spun-today"].exists)
        app.buttons["Done"].tap()

        // Stats carry the daily-challenge streak (own counter, distinct from
        // the ladder daily streak).
        ready(app.buttons["Play"])
        app.buttons["Stats"].tap()
        ready(app.buttons["Done"])
        XCTAssertEqual(app.staticTexts["stat-daily-challenge-streak"].label, "1")
        XCTAssertEqual(app.staticTexts["stat-best-daily-challenge-streak"].label, "1")
        XCTAssertEqual(app.staticTexts["stat-daily-streak"].label, "1")
        capture("stats-daily")
        app.buttons["Done"].tap()
        ready(app.buttons["Play"])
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
