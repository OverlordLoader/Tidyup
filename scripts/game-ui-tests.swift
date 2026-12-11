import XCTest

/// The 10 color names in id order — the same table as ColorCatalog.
private let uiColorNames = ["Cherry", "Tangerine", "Lemon", "Lime", "Mint",
                            "Sky", "Blueberry", "Grape", "Bubblegum", "Lagoon"]

/// BFS over legal pours for a board with no solution within the engine's
/// dead-end budget (10,000 nodes, matching GameEngine.deadEndNodeLimit).
/// Returns the pour sequence, or nil when the board never dead-ends.
private func deadEndPath(from start: [TubeState], maxDepth: Int = 6) -> [PourMove]? {
    var seen: Set<[[Int]]> = [start.map(\.segments)]
    var queue: [(board: [TubeState], path: [PourMove])] = [(start, [])]
    var head = 0
    while head < queue.count, queue.count < 20_000 {
        let (board, path) = queue[head]; head += 1
        if !path.isEmpty, magicPourSolution(board, nodeLimit: 10_000) == nil {
            return path
        }
        guard path.count < maxDepth else { continue }
        for from in board.indices {
            for to in board.indices {
                guard let move = legalPour(tubes: board, from: from, to: to) else { continue }
                var next = board
                applyPour(tubes: &next, move: move)
                guard seen.insert(next.map(\.segments)).inserted else { continue }
                queue.append((next, path + [move]))
            }
        }
    }
    return nil
}

/// The VoiceOver label GameView builds for a tube (tubeDescription).
private func uiTubeLabel(_ tube: TubeState, index: Int) -> String {
    let colors = tube.segments.reversed().map { uiColorNames[$0] }.joined(separator: ", ")
    return "Tube \(index + 1), \(tube.isEmpty ? "empty" : "top to bottom: " + colors)\(tube.isComplete ? ", complete" : "")"
}

/// Parse a tube VoiceOver label back into segments (bottom -> top).
private func uiParseTubeLabel(_ label: String) -> TubeState {
    if label.contains(", empty") { return TubeState(segments: []) }
    var text = label
    if let range = text.range(of: ", complete") { text.removeSubrange(range) }
    guard let colon = text.range(of: "top to bottom: ") else { return TubeState(segments: []) }
    let topToBottom = text[colon.upperBound...].split(separator: ",")
        .map { $0.trimmingCharacters(in: .whitespaces) }
        .compactMap { uiColorNames.firstIndex(of: $0) }
    return TubeState(segments: topToBottom.reversed())
}

final class GameFlowUITests: XCTestCase {
    private let app = XCUIApplication(bundleIdentifier: "app.tidyup.game")

    override func setUpWithError() throws {
        continueAfterFailure = false
        app.launchArguments = ["--ui-testing", "-tidyup.store.magicPour", "2"]
        app.launch()
        // Landscape lane: the app locks to landscape; pin the simulator
        // there so every capture and frame assertion is landscape.
        XCUIDevice.shared.orientation = .landscapeLeft
    }

    private func ready(_ element: XCUIElement, seconds: Double = 15) {
        let wait = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == true AND enabled == true"), object: element)
        XCTAssertEqual(XCTWaiter.wait(for: [wait], timeout: seconds), .completed)
    }

    /// Scroll a List-backed sheet until a row exists. SwiftUI Lists
    /// virtualize off-screen rows, and in a short landscape sheet only
    /// the first few rows are in the accessibility tree — so a row must
    /// be revealed before it is read. Swipe-up only: a swipe down on a
    /// sheet dismisses it (run 48270804422: the swipe-down fallback
    /// closed the Stats sheet while hunting stat-player-level). Callers
    /// must assert rows in list order, top to bottom, so every next row
    /// is below the current scroll position.
    private func reveal(_ element: XCUIElement, attempts: Int = 8) {
        if element.exists { return }
        for _ in 0..<attempts {
            app.swipeUp()
            if element.exists { return }
        }
    }

    /// Scroll a List by dragging the List element itself, slowly, with
    /// explicit start/end points in the List's own coordinate space.
    /// `app.swipeUp()` is unreliable on the Settings List in this
    /// rotated-landscape setup: the failure-time AX tree of run
    /// 48470915994 shows the List still at scroll offset 0 after 17
    /// swipes (DISPLAY header at y 379.7, picker just below the fold),
    /// while the passing run 48462841432 scrolled the same way — the
    /// flick's direction flips between runs. A slow drag on the
    /// CollectionView is explicit about where the touch starts and
    /// where it goes, so it scrolls the same way every run. One drag
    /// moves ~240pt, far more than the ~20–70pt the Display section
    /// needs; callers loop it and check after each drag.
    private func dragListDown(_ list: XCUIElement) {
        let start = list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.8))
        let end = list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2))
        start.press(forDuration: 0.3, thenDragTo: end)
    }

    /// Container lookup that does not assume an element type. A SwiftUI
    /// container with .accessibilityElement(children: .contain) is
    /// exposed as a Group, not an Other, so app.otherElements misses it
    /// (run 48270804422: side-panel never found). This finds it by
    /// identifier whatever its type is.
    private func container(_ id: String) -> XCUIElement {
        app.descendants(matching: .any)[id]
    }

    private func capture(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// Full-device-screen capture (XCUIScreen), not the app window.
    /// The XCTest app.screenshot() above returns only the app window —
    /// in landscape that is the left 1206x1206 square, so the side
    /// panel (dead-end banner, economy, boosters) is invisible in every
    /// app-window capture. XCUIScreen.main.screenshot() captures the
    /// whole device screen, which should be 2622x1206 with the panel
    /// visible. If it comes back 1206x1206 too, the probe has failed
    /// and no bigger harness workaround is built without coming back.
    /// NOTE: a full-device capture also includes the iPhone 16 Pro
    /// DYNAMIC ISLAND — the tall black pill at the left edge — and the
    /// home-indicator bar. That is system chrome, not an app defect
    /// (nothing in ContentView/CabinetHomeView draws a black capsule
    /// there; the app-window crops show no pill because they capture
    /// only the app window). simulator-smoke.py crops the island out
    /// of the published startup.png and keeps the uncropped frame as
    /// startup-raw.png; these probe shots are left uncropped.
    private func captureFullFrame(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testLandscapeGameplayLayout() throws {
        // Runs second (alphabetical), before the journey test wins level 1:
        // fresh economy (Coins 0, Level 1, starter stock). Nothing here
        // wins a level or spends coins or boosters, so the journey test's
        // expectations still hold afterward.
        app.terminate()
        app.launchArguments += ["-tidyup.unlocked", "50"]
        app.launch()
        XCUIDevice.shared.orientation = .landscapeLeft
        ready(app.buttons["Play"])
        XCTAssertGreaterThan(app.frame.width, app.frame.height)

        // Orientation lock: asking for portrait must not rotate the app.
        XCUIDevice.shared.orientation = .portrait
        Thread.sleep(forTimeInterval: 2)
        XCTAssertGreaterThan(app.frame.width, app.frame.height,
                             "portrait rotation must not take on a landscape-locked app")
        XCUIDevice.shared.orientation = .landscapeLeft
        ready(app.buttons["Play"])

        // Play goes straight to the next unplayed level (Claude #9);
        // this test wants level 1 on a 50-unlocked simulator, so it
        // enters through the demoted Levels control instead.
        app.buttons["levels"].tap()
        ready(app.buttons["level-1"])
        app.buttons["level-1"].tap()
        ready(app.buttons["tube-0"])

        // The side panel is live during play: economy, streak, level/XP,
        // next unlock, and the five stocked booster counts.
        let panel = container("side-panel")
        XCTAssertTrue(panel.exists)
        XCTAssertEqual(app.staticTexts["coins-balance"].label, "Coins 0")
        XCTAssertEqual(app.staticTexts["gems-balance"].label, "Gems 0")
        XCTAssertEqual(app.staticTexts["player-level"].label, "Apothecary Level 1")
        // Prose is expandable in the 168pt panel (r6): expand,
        // verify next-unlock, collapse so the card stays hittable.
        app.buttons["panel-details-toggle"].tap()
        XCTAssertTrue(app.staticTexts["next-unlock"].label.contains("Apothecary Level 2"))
        app.buttons["panel-details-toggle"].tap()
        XCTAssertEqual(app.buttons["booster-undo"].value as? String, "10 boosters")
        XCTAssertEqual(app.buttons["booster-hint"].value as? String, "5 boosters")
        XCTAssertEqual(app.buttons["booster-shuffle"].value as? String, "3 boosters")
        XCTAssertEqual(app.buttons["booster-extraBottle"].value as? String, "3 boosters")
        XCTAssertEqual(app.buttons["booster-magicPour"].value as? String, "2 boosters")

        // Step 2: the panel is 18-20% of the app width (168pt of 874, r6).
        // DIAGNOSTIC (run 48323781338): the ratio read 0.3455 (302pt)
        // twice despite the content-width cap, so print the frames and
        // find what is actually 302 wide before changing layout again.
        print("PANEL-DIAG app=\(app.frame) panel=\(panel.frame) tube0=\(app.buttons["tube-0"].frame) coins=\(app.staticTexts["coins-balance"].frame) undo=\(app.buttons["booster-undo"].frame) restoration=\(app.buttons["restoration-card"].frame)")
        // The panel reads 302 wide but its content ends at ~806: list
        // the panel's OWN descendants reaching past the content's right
        // edge (x > 812). If one reaches 874, the 302 is the union of
        // the descendants (the VStack itself may be 240); if none does,
        // the VStack itself is 302.
        for el in panel.descendants(matching: .any).allElementsBoundByIndex where el.frame.maxX > 812 {
            print("PANEL-CHILD-OVERFLOW id=\(el.identifier) frame=\(el.frame)")
        }
        let panelRatio = panel.frame.width / app.frame.width
        XCTAssertGreaterThanOrEqual(panelRatio, 0.18)
        XCTAssertLessThanOrEqual(panelRatio, 0.20)

        // The restoration card is live during play: real derived
        // progress (unlocked 50 = 49 completed = 7 of 10 pieces), on
        // screen, tapping through to the collection.
        let restorationCard = app.buttons["restoration-card"]
        XCTAssertTrue(restorationCard.exists)
        XCTAssertTrue(restorationCard.isHittable)
        // r6: the narrower panel must not push the restoration
        // card below the fold.
        XCTAssertLessThanOrEqual(restorationCard.frame.maxY,
                                 app.frame.height)
        XCTAssertTrue(restorationCard.label.contains("7 of 10 pieces restored"),
                      "unlocked-50 restoration reads 7 of 10: \(restorationCard.label)")

        // Every tube is tappable, inside the app, left of the panel, and
        // never overlapping another tube or the panel.
        let freshBoard = LevelGenerator.generate(index: 0).tubes
        var frames: [CGRect] = []
        for index in 0..<freshBoard.count {
            let button = app.buttons["tube-\(index)"]
            XCTAssertTrue(button.isHittable)
            XCTAssertGreaterThanOrEqual(button.frame.width, 44)
            XCTAssertTrue(app.frame.contains(button.frame))
            XCTAssertLessThanOrEqual(button.frame.maxX, panel.frame.minX)
            for other in frames { XCTAssertFalse(other.intersects(button.frame)) }
            frames.append(button.frame)
        }

        // Realistic mid-run state for the fun check: two pours in, board
        // dense and colorful, panel alive — then keep playing the
        // solver's line until a bottle completes, and capture it: one
        // uninterrupted volume of glossy liquid + cork (step 1). Then
        // Restart (free) returns the fresh board so the journey test
        // still starts clean.
        let solution = try XCTUnwrap(magicPourSolution(freshBoard))
        // One move: tap source, tap destination, then settle — the pour
        // is ~0.9s and the tube buttons are disabled while the engine
        // is busy, so tapping the next move too early drops it. The
        // first move also catches the stream mid-flight (step 1): lift
        // (0.12s) + move (0.18s) put the transfer at ~0.3-0.64s for a
        // 1-2 unit move — but app.screenshot() itself takes ~0.23s to
        // return and the pixel time lags the request by ~0.1-0.25s, so
        // the old 3-burst straddled the ~0.34s transfer window without
        // landing in it (early pixels: move phase, tilted bottle, no
        // stream; mid pixels: return phase, nearly upright, no stream).
        // The burst uses FULL-FRAME captures, not app-window ones:
        // round 2 proved the pour is in flight (stream-1 pixels
        // 0.41-0.57s after the tap, bottle at full 49 deg tilt at pour
        // position) but the stream itself was not in the visible frame
        // — zero orange pixels above y=1960 in the whole app-window
        // crop. The fixture's first move pours tube-1 -> tube-4, so
        // the source mouth and the short stream arc sit at the crop's
        // right edge (the target tube is cut off there). The full
        // 2622x1206 frame shows the whole board, so a rendering stream
        // cannot hide at the edge.
        // ROUND 3 LESSON (CI 48495349313): a burst started after
        // tap() returns STILL missed, because tap() blocks on XCTest's
        // app-idle wait and that wait returns anywhere 0.30-0.92s
        // after the tap event (round 2: 0.30s, mid-transfer — the
        // burst landed in the window by luck; round 3: 0.92s, after
        // the pour ended — full-1..5 show the bottle returning or
        // settled, full-3 fully settled). The stream burst therefore
        // runs on a background thread, dispatched immediately before
        // the DEST tap call: it sleeps 0.5s (tap-event lag 0.1-1.0s +
        // lift/move 0.30s puts the transfer at ~0.4-1.6s after the
        // call) and takes 8 full-frame captures back-to-back,
        // covering ~0.5-2.5s after the call. Round 3's full-1 mouth
        // zoom (both mouths fully in frame, 4 orange px between them)
        // proves nothing about rendering — that frame was
        // post-transfer. If the stream is absent in THESE stills,
        // with the whole board in frame during the transfer, the bug
        // is in PourAnimator, not the capture.
        // The second move is the fixture's completing move: catchGlow
        // captures the shelf glow at its peak (~0.9s after the dest
        // tap — pour ends ~0.6s, glow peaks 0.85-1.2s). The old
        // detection-time glow capture missed by ~2.8s: the burst +
        // sleeps + ready() + midrun/panel captures + anyComplete()
        // query put detection ~4.5s after the tap, while the glow is
        // gone by ~1.7s (measured: plank under the corked bottle 95.8
        // vs 94.8-97.6 under neighbours — no halo in the still).
        let playMove: (PourMove, Bool, Bool) -> Void = { [self] move, catchStream, catchGlow in
            self.ready(self.app.buttons["tube-\(move.from)"])
            self.app.buttons["tube-\(move.from)"].tap()
            if catchStream {
                // Background burst, anchored to the dest-tap call (see
                // comment above): tap() may not return until the pour
                // is over, so the captures cannot wait for it.
                let burst = DispatchWorkItem { [self] in
                    Thread.sleep(forTimeInterval: 0.5)
                    for i in 1...8 {
                        self.captureFullFrame("pour-stream-full-\(i)")
                    }
                }
                DispatchQueue.global(qos: .userInitiated).async(execute: burst)
                self.app.buttons["tube-\(move.to)"].tap()
                burst.wait()
                Thread.sleep(forTimeInterval: 0.5)
            } else {
                self.app.buttons["tube-\(move.to)"].tap()
                if catchGlow {
                    // Glow peak, not detection: the pour ends ~0.6s after
                    // the tap and the glow (fade 0.25s, hold 0.8s) is at
                    // full alpha 0.85-1.65s. Settle stays 1.2s total.
                    Thread.sleep(forTimeInterval: 0.9)
                    self.captureFullFrame("completed-bottle-glow-peak")
                    Thread.sleep(forTimeInterval: 0.3)
                } else {
                    Thread.sleep(forTimeInterval: 1.2)
                }
            }
        }
        // The engine commits at tap, so a tube's label reads complete
        // at once; the cork + sparkle land ~1.3s later, after the pour.
        let anyComplete: () -> Bool = { [self] in
            (0..<freshBoard.count).contains(where: {
                self.app.buttons["tube-\($0)"].label.contains(", complete")
            })
        }
        for (i, move) in solution.prefix(2).enumerated() { playMove(move, i == 0, i == 1) }
        ready(app.buttons["tube-0"])
        captureFullFrame("landscape-midrun")
        // Full-frame probe (Package C-L): the app-window capture above
        // is 1206x1206 with the side panel cut off; this one should be
        // the whole 2622x1206 screen with the panel visible.
        captureFullFrame("panel-fullframe")
        var completedBottle = false
        if anyComplete() {
            // The real glow proof is the peak capture inside playMove
            // (move 2, ~0.9s after the tap). This detection-time one
            // is best-effort only: detection lands ~4.5s after the tap
            // and the glow is gone by ~1.9s, so it will be a plain
            // corked bottle. The 2s wait below is for the cork +
            // seamless-liquid shot.
            captureFullFrame("completed-bottle-glow")
            Thread.sleep(forTimeInterval: 2)
            captureFullFrame("completed-bottle")
            captureFullFrame("completed-bottle-fullframe")
            // Completion neck-tag close state (r3 evidence gap:
            // no capture demonstrated the tag at the neck).
            captureFullFrame("neck-tag")
            completedBottle = true
        } else {
            for move in solution.dropFirst(2).prefix(8) {
                playMove(move, false, false)
                if anyComplete() {
                    captureFullFrame("completed-bottle-glow")
                    Thread.sleep(forTimeInterval: 2)
                    captureFullFrame("completed-bottle")
                    captureFullFrame("completed-bottle-fullframe")
                    captureFullFrame("neck-tag")
                    completedBottle = true
                    break
                }
            }
        }
        XCTAssertTrue(completedBottle,
                      "no bottle completed in the first 10 solver moves — the completed-bottle capture (seamless liquid + cork) has no subject")
        app.buttons["panel-restart"].tap()
        ready(app.buttons["tube-0"])
        XCTAssertEqual(app.buttons["tube-0"].label, uiTubeLabel(freshBoard[0], index: 0))

        // Booster sheet opens from the HUD and does NOT transact:
        // coming-soon state, owned stock, no buy buttons anywhere.
        app.buttons["boosters-button"].tap()
        XCTAssertTrue(app.staticTexts["shop-coming-soon"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["buy-undo-3"].exists)
        captureFullFrame("booster-shop-landscape")
        app.buttons["Done"].tap()
        ready(app.buttons["tube-0"])

        app.buttons["Back to levels"].tap()
        ready(app.buttons["level-2"])
    }

    func testPlayMagicUndoRelaunchWinNextAndLevels() throws {
        ready(app.buttons["Play"])
        // Package A: fresh home HUD shows the starting economy and level.
        XCTAssertEqual(app.staticTexts["coins-balance"].label, "Coins 0")
        XCTAssertEqual(app.staticTexts["gems-balance"].label, "Gems 0")
        XCTAssertEqual(app.staticTexts["player-level"].label, "Apothecary Level 1")
        captureFullFrame("home-hud")
        // Play goes straight to level 1 on a fresh simulator (Claude #9).
        app.buttons["Play"].tap()
        let tube = app.buttons["tube-0"]
        ready(tube)
        captureFullFrame("level-1-before")

        let originalDescription = tube.label
        let magic = app.buttons["Magic Pour"]
        ready(magic)
        XCTAssertEqual(magic.value as? String, "2 boosters")
        magic.tap()
        ready(app.buttons["Undo"])
        captureFullFrame("magic-pour-completed")
        // Package C: Undo is stocked now — generous starter stock (10),
        // one debit per undo, never a refund.
        XCTAssertEqual(app.buttons["Undo"].value as? String, "10 boosters")
        app.buttons["Undo"].tap()
        ready(tube)
        XCTAssertEqual(tube.label, originalDescription)
        XCTAssertEqual(magic.value as? String, "1 boosters")
        XCTAssertEqual(app.buttons["Undo"].value as? String, "9 boosters")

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
        ready(tube)
        XCTAssertEqual(app.buttons["tube-\(first.from)"].label, savedSource)
        XCTAssertEqual(app.buttons["tube-\(first.to)"].label, savedDestination)
        XCTAssertTrue(app.buttons["Undo"].isEnabled)
        XCTAssertEqual(app.buttons["Magic Pour"].value as? String, "1 boosters")
        XCTAssertEqual(app.buttons["Undo"].value as? String, "9 boosters")
        app.buttons["Undo"].tap()
        ready(tube)
        XCTAssertEqual(app.buttons["Undo"].value as? String, "8 boosters")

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
        captureFullFrame("level-up")
        captureFullFrame("level-1-win")
        app.buttons["Next"].tap()
        ready(app.buttons["tube-0"])
        XCTAssertTrue(app.staticTexts["Level 2"].exists)
        app.buttons["Back to levels"].tap()
        ready(app.buttons["level-2"])
        // Leaving level 2 unwon ends the current streak (best kept), but
        // the 75 earned coins stay on the levels HUD.
        XCTAssertEqual(app.staticTexts["coins-balance"].label, "Coins 75")
        XCTAssertEqual(app.staticTexts["gems-balance"].label, "Gems 0")
        captureFullFrame("levels-hud")
        XCTAssertFalse(app.staticTexts["Level Complete!"].exists)
        captureFullFrame("levels-after-next")
        app.buttons["Settings"].tap()
        // Product lookup may report the real simulator's unavailable store.
        // Wait for that lookup to settle, then dismiss only its informational alert.
        let storeAlert = app.alerts["Store"]
        let lookupSettled = XCTNSPredicateExpectation(predicate: NSPredicate { [self] _, _ in
            app.buttons["Retry loading store"].exists || storeAlert.exists
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [lookupSettled], timeout: 30), .completed)
        if storeAlert.waitForExistence(timeout: 2) {
            captureFullFrame("settings-store-feedback")
            storeAlert.buttons["OK"].tap()
        }
        ready(app.buttons["Retry loading store"])
        ready(app.buttons["Done"])
        captureFullFrame("settings-appearance")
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
        XCTAssertEqual(app.staticTexts["player-level"].label, "Apothecary Level 2")
        // The level grid lives behind the demoted Levels control now
        // (Claude #9); Play would go straight to level 2's game.
        app.buttons["levels"].tap()
        ready(app.buttons["level-2"])
        let starsText = app.staticTexts
            .matching(NSPredicate(format: "label CONTAINS '/ 300'")).firstMatch.label
        let totalStars = Int(starsText.split(separator: " ").first ?? "") ?? -1
        XCTAssertGreaterThanOrEqual(totalStars, 1)
        app.buttons["Stats"].tap()
        ready(app.buttons["Done"])
        // List order, top to bottom — reveal() only swipes up.
        reveal(app.staticTexts["stat-player-level"])
        XCTAssertEqual(app.staticTexts["stat-player-level"].label, "Level 2")
        reveal(app.staticTexts["stat-levels-cleared"])
        XCTAssertEqual(app.staticTexts["stat-levels-cleared"].label, "1")
        reveal(app.staticTexts["stat-total-stars"])
        XCTAssertEqual(app.staticTexts["stat-total-stars"].label, "\(totalStars)")
        reveal(app.staticTexts["stat-perfect-levels"])
        XCTAssertTrue(app.staticTexts["stat-perfect-levels"].exists)
        reveal(app.staticTexts["stat-current-streak"])
        XCTAssertEqual(app.staticTexts["stat-current-streak"].label, "0")
        reveal(app.staticTexts["stat-best-streak"])
        XCTAssertEqual(app.staticTexts["stat-best-streak"].label, "1")
        reveal(app.staticTexts["stat-daily-streak"])
        XCTAssertEqual(app.staticTexts["stat-daily-streak"].label, "1")
        reveal(app.staticTexts["stat-chests-opened"])
        XCTAssertEqual(app.staticTexts["stat-chests-opened"].label, "0")
        captureFullFrame("stats-page")
        app.buttons["Done"].tap()
        ready(app.buttons["level-2"])
    }

    private func stockValue(_ button: XCUIElement) -> Int {
        Int((button.value as? String ?? "").split(separator: " ").first ?? "") ?? -1
    }

    private func bannerGoneExpectation() -> XCTNSPredicateExpectation {
        XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == false"),
            object: app.staticTexts["dead-end-title"])
    }

    func testYBoosterPanelDeadEndAndSymbols() throws {
        // Runs after the journey + retention tests (alphabetical): level 1
        // won (75 coins, level 2), Undo stock 8 after the journey's two
        // undos. Nothing here wins a level or spends coins, so the daily
        // test's Coins 75 expectation still holds afterward.
        app.terminate()
        app.launchArguments += ["-tidyup.unlocked", "50"]
        app.launch()
        ready(app.buttons["Play"])
        XCTAssertEqual(app.staticTexts["coins-balance"].label, "Coins 75")

        // Dead-end witness, found at runtime from the real level boards.
        var witness: (level: Int, path: [PourMove])?
        for index in 28..<36 {
            let board = LevelGenerator.generate(index: index).tubes
            if let path = deadEndPath(from: board) { witness = (index, path); break }
        }
        guard let witness else { XCTFail("No dead-end witness found on levels 29-36"); return }
        let freshBoard = LevelGenerator.generate(index: witness.level).tubes
        let levelButton = "level-\(witness.level + 1)"
        // Enter through the demoted Levels control (Claude #9): Play
        // would go straight to level 50's game on this simulator.
        app.buttons["levels"].tap()
        if !app.buttons[levelButton].isHittable { app.swipeUp() }
        ready(app.buttons[levelButton])
        app.buttons[levelButton].tap()
        ready(app.buttons["tube-0"])

        // Play the witness into the dead board: the banner is a real UI
        // state, and its Undo out works (stock drops by exactly 1).
        for move in witness.path {
            ready(app.buttons["tube-\(move.from)"])
            app.buttons["tube-\(move.from)"].tap()
            app.buttons["tube-\(move.to)"].tap()
        }
        // The pours must actually land: the board after the witness must
        // match the witness applied to the fresh board. If a tap missed,
        // fail here with the board state instead of waiting on the banner.
        ready(app.buttons["tube-0"])
        captureFullFrame("dead-end-board")
        var expectedBoard = freshBoard
        for move in witness.path { applyPour(tubes: &expectedBoard, move: move) }
        for index in freshBoard.indices {
            let label = app.buttons["tube-\(index)"].label
            XCTAssertEqual(uiParseTubeLabel(label).segments,
                           expectedBoard[index].segments,
                           "tube \(index) after witness pours: \(label)")
        }
        if !app.staticTexts["dead-end-title"].waitForExistence(timeout: 15) {
            // Diagnostic, not a second assertion: dump what IS in the
            // tree so the next log shows whether the banner rendered at
            // all (and where the panel's children went).
            let texts = app.staticTexts.allElementsBoundByIndex
                .map { "\($0.identifier)=\($0.label)" }
            let buttons = app.buttons.allElementsBoundByIndex.map { $0.identifier }
            print("DEAD-END MISSING — staticTexts: \(texts)")
            print("DEAD-END MISSING — buttons: \(buttons)")
            XCTFail("dead-end banner did not appear after witness pours")
        }
        captureFullFrame("dead-end-banner")
        // Full-frame probe (Package C-L): the banner lives in the side
        // panel, invisible in the 1206x1206 app-window capture above;
        // this one should be the whole 2622x1206 screen with it visible.
        captureFullFrame("dead-end-fullframe")
        // Landscape: the banner lives in the side panel — inside its
        // frame, never over the board or another tube. The banner card
        // carries no container identifier (one would swallow its
        // children's), so its frame is the union of the title and the
        // three outs — every out individually addressable, every button
        // working.
        let panel = container("side-panel")
        let bannerFrame = app.staticTexts["dead-end-title"].frame
            .union(app.buttons["dead-end-extra-bottle"].frame)
            .union(app.buttons["dead-end-undo"].frame)
            .union(app.buttons["dead-end-restart"].frame)
        XCTAssertTrue(panel.exists)
        XCTAssertGreaterThanOrEqual(bannerFrame.minX, panel.frame.minX - 1)
        XCTAssertLessThanOrEqual(bannerFrame.maxX, panel.frame.maxX + 1)
        for index in 0..<freshBoard.count {
            XCTAssertFalse(bannerFrame.intersects(app.buttons["tube-\(index)"].frame))
        }
        let undoBefore = stockValue(app.buttons["booster-undo"])
        XCTAssertGreaterThan(undoBefore, 0)
        app.buttons["dead-end-undo"].tap()
        XCTAssertEqual(XCTWaiter.wait(for: [bannerGoneExpectation()], timeout: 5), .completed)
        XCTAssertEqual(stockValue(app.buttons["booster-undo"]), undoBefore - 1)

        // Replay into the dead board, then the free Restart out works and
        // the board comes back fresh.
        for move in witness.path {
            ready(app.buttons["tube-\(move.from)"])
            app.buttons["tube-\(move.from)"].tap()
            app.buttons["tube-\(move.to)"].tap()
        }
        XCTAssertTrue(app.staticTexts["dead-end-title"].waitForExistence(timeout: 15))
        app.buttons["dead-end-restart"].tap()
        XCTAssertEqual(XCTWaiter.wait(for: [bannerGoneExpectation()], timeout: 5), .completed)
        ready(app.buttons["tube-0"])
        XCTAssertEqual(app.buttons["tube-0"].label, uiTubeLabel(freshBoard[0], index: 0))

        // Hint: names a real color and destination, the pour is legal on
        // the fresh board, stock drops by exactly 1.
        let hintBefore = stockValue(app.buttons["booster-hint"])
        XCTAssertGreaterThan(hintBefore, 0)
        app.buttons["booster-hint"].tap()
        let hintText = app.staticTexts["hint-text"]
        XCTAssertTrue(hintText.waitForExistence(timeout: 5))
        let hint = hintText.label
        XCTAssertTrue(hint.hasPrefix("Pour "), "hint reads: \(hint)")
        var hintedColor: Int?
        for (id, name) in uiColorNames.enumerated() where hint.contains(name) { hintedColor = id }
        let tubeNumber = Int(hint.split(separator: " ").last ?? "") ?? -1
        XCTAssertNotNil(hintedColor)
        XCTAssertTrue((1...freshBoard.count).contains(tubeNumber))
        let dest = tubeNumber - 1
        let legal = freshBoard.indices.contains { from in
            freshBoard[from].topColor == hintedColor
                && legalPour(tubes: freshBoard, from: from, to: dest) != nil
        }
        XCTAssertTrue(legal, "hinted pour is legal on the fresh board: \(hint)")
        XCTAssertEqual(stockValue(app.buttons["booster-hint"]), hintBefore - 1)
        captureFullFrame("hint-shown")

        // Shuffle: the board changes, stays solvable (reconstructed from
        // the tube VoiceOver labels), stock drops by exactly 1.
        let labelsBefore = freshBoard.indices.map { app.buttons["tube-\($0)"].label }
        let shuffleBefore = stockValue(app.buttons["booster-shuffle"])
        XCTAssertGreaterThan(shuffleBefore, 0)
        app.buttons["booster-shuffle"].tap()
        let boardChanged = XCTNSPredicateExpectation(predicate: NSPredicate { [self] _, _ in
            freshBoard.indices.contains { self.app.buttons["tube-\($0)"].label != labelsBefore[$0] }
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [boardChanged], timeout: 5), .completed)
        XCTAssertEqual(stockValue(app.buttons["booster-shuffle"]), shuffleBefore - 1)
        let rebuilt = freshBoard.indices.map { uiParseTubeLabel(app.buttons["tube-\($0)"].label) }
        XCTAssertNotNil(magicPourSolution(rebuilt, nodeLimit: 10_000),
                        "shuffled board is solver-certified")
        captureFullFrame("shuffle-certified")

        // Extra Bottle: a usable spare tube appears; stock drops by 1.
        // The board is now 8 tubes of dense, colorful play — the mid-run
        // shot for the fun check, with symbols on every segment.
        let bottleBefore = stockValue(app.buttons["booster-extraBottle"])
        XCTAssertGreaterThan(bottleBefore, 0)
        app.buttons["booster-extraBottle"].tap()
        let spare = app.buttons["tube-\(freshBoard.count)"]
        XCTAssertTrue(spare.waitForExistence(timeout: 5))
        XCTAssertTrue(spare.isHittable)
        XCTAssertEqual(spare.label, "Tube \(freshBoard.count + 1), empty")
        XCTAssertEqual(stockValue(app.buttons["booster-extraBottle"]), bottleBefore - 1)
        captureFullFrame("extra-bottle-added")
        captureFullFrame("booster-panel-midrun")

        // Booster sheet: stock + coming-soon, no purchase path.
        app.buttons["boosters-button"].tap()
        XCTAssertTrue(app.staticTexts["shop-coming-soon"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["buy-undo-3"].exists)
        XCTAssertFalse(app.buttons["buy-undo-10"].exists)
        captureFullFrame("booster-shop")
        app.buttons["Done"].tap()
        ready(app.buttons["tube-0"])

        // Leaving unwon ends nothing (no streak banked) and pays nothing.
        app.buttons["Back to levels"].tap()
        ready(app.buttons["level-2"])
        XCTAssertFalse(app.staticTexts["Level Complete!"].exists)
    }

    func testZDailyChallengeGiftAndWheel() throws {
        // Runs last (alphabetical): the journey test already won level 1
        // (75 coins, level 2, 100/200 XP) and the retention test verified it.
        app.terminate()
        app.launch()
        ready(app.buttons["Play"])
        XCTAssertEqual(app.staticTexts["coins-balance"].label, "Coins 75")
        XCTAssertEqual(app.staticTexts["gems-balance"].label, "Gems 0")
        XCTAssertEqual(app.staticTexts["player-level"].label, "Apothecary Level 2")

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
        captureFullFrame("daily-board-before")
        for (offset, move) in solution.enumerated() {
            ready(app.buttons["tube-\(move.from)"])
            app.buttons["tube-\(move.from)"].tap()
            app.buttons["tube-\(move.to)"].tap()
            if offset == 1 {
                // Realistic mid-run state for the fun check: dense, colorful,
                // several tubes part-filled — never a sparse empty board.
                captureFullFrame("daily-board-midrun")
            }
        }
        XCTAssertTrue(app.staticTexts["Daily Complete!"].waitForExistence(timeout: 15))
        // Daily win pays 30 coins + 50 XP (no level-up at 100 -> 150/200 XP).
        XCTAssertEqual(app.staticTexts["win-reward"].label, "+30 coins, +50 XP")
        XCTAssertTrue(app.buttons["share-daily-result"].exists)
        captureFullFrame("daily-win")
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
        captureFullFrame("daily-gift")
        app.buttons["claim-gift"].tap()
        XCTAssertTrue(app.staticTexts["gift-claimed"].waitForExistence(timeout: 5))
        app.buttons["Done"].tap()
        ready(app.buttons["Play"])
        XCTAssertEqual(app.staticTexts["coins-balance"].label, "Coins 135")
        app.buttons["daily-gift"].tap()
        ready(app.buttons["Done"])
        XCTAssertTrue(app.staticTexts["gift-claimed"].exists)
        XCTAssertFalse(app.buttons["claim-gift"].exists)
        captureFullFrame("daily-gift-claimed")
        app.buttons["Done"].tap()
        ready(app.buttons["Play"])

        // Bonus wheel: streak is 1, so tier-0 prizes apply; every segment
        // pays coins, so the coin delta must be one of the tier-0 values.
        app.buttons["bonus-wheel"].tap()
        ready(app.buttons["spin-wheel"])
        captureFullFrame("bonus-wheel")
        app.buttons["spin-wheel"].tap()
        XCTAssertTrue(app.staticTexts["wheel-result"].waitForExistence(timeout: 15))
        let resultLabel = app.staticTexts["wheel-result"].label
        let wonCoins = Int(resultLabel.split(separator: " ").first(where: { $0.hasPrefix("+") })?.dropFirst() ?? "") ?? -1
        XCTAssertTrue([20, 25, 30, 35, 40, 45, 50].contains(wonCoins), "wheel paid \(wonCoins)")
        captureFullFrame("wheel-result")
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
        // List order, top to bottom — reveal() only swipes up.
        reveal(app.staticTexts["stat-daily-streak"])
        XCTAssertEqual(app.staticTexts["stat-daily-streak"].label, "1")
        reveal(app.staticTexts["stat-daily-challenge-streak"])
        XCTAssertEqual(app.staticTexts["stat-daily-challenge-streak"].label, "1")
        reveal(app.staticTexts["stat-best-daily-challenge-streak"])
        XCTAssertEqual(app.staticTexts["stat-best-daily-challenge-streak"].label, "1")
        captureFullFrame("stats-daily")
        app.buttons["Done"].tap()
        ready(app.buttons["Play"])
    }

    /// Cabinet collection + duplicate-color first contact: with 75
    /// levels unlocked (74 completed by sequential derivation), the
    /// collection lists restored pieces, and level 75 — the first
    /// duplicate-color board (index 74; level 74's config deals zero
    /// duplicates, r2 review D0) — shows the explanatory note on a
    /// board that actually has the twist (13 bottles).
    /// Nothing here wins or spends.
    func testCabinetCollectionAndDuplicateNote() throws {
        app.terminate()
        app.launchArguments += ["-tidyup.unlocked", "75"]
        app.launch()
        XCUIDevice.shared.orientation = .landscapeLeft
        ready(app.buttons["Play"])
        let collectionButton = app.buttons["collection-button"]
        XCTAssertTrue(collectionButton.waitForExistence(timeout: 5))
        collectionButton.tap()
        XCTAssertTrue(app.staticTexts["collection-progress"]
            .waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["collection-progress"].label
            .contains("pieces restored"))
        XCTAssertTrue(container("collection-piece-brass-knobs").exists)
        captureFullFrame("collection-screen")
        captureFullFrame("collection-screen-fullframe")
        app.buttons["Done"].tap()
        ready(app.buttons["Play"])
        app.buttons["levels"].tap()
        ready(app.buttons["level-2"])
        let grid = app.scrollViews.firstMatch
        for _ in 0..<30 where !app.buttons["level-75"].isHittable {
            if grid.exists { dragListDown(grid) } else { app.swipeUp() }
        }
        ready(app.buttons["level-75"])
        app.buttons["level-75"].tap()
        ready(app.buttons["tube-0"])
        XCTAssertTrue(app.staticTexts["Level 75"].exists)
        // The board under the note really is a duplicate board:
        // 13 bottles (10 colors + 1 duplicate + 2 empties), and the
        // dealt level carries a color with 8 segments.
        XCTAssertTrue(app.buttons["tube-12"].exists,
                      "level 75 deals 13 bottles")
        XCTAssertFalse(app.buttons["tube-13"].exists,
                       "level 75 deals EXACTLY 13 bottles, not 14+")
        let dealt = LevelGenerator.generate(index: 74).tubes
        let colorCounts = Dictionary(grouping: dealt.flatMap(\.segments), by: { $0 })
        XCTAssertTrue(colorCounts.values.contains { $0.count == 8 },
                      "level 75 contains a duplicated color (8 segments)")
        let note = app.staticTexts["duplicate-color-note"]
        XCTAssertTrue(note.waitForExistence(timeout: 5),
                      "level 75 first contact shows the duplicate-color note")
        XCTAssertTrue(note.label.contains("both must end full"))
        captureFullFrame("duplicate-color-note")
        captureFullFrame("duplicate-color-note-fullframe")
        app.buttons["duplicate-note-dismiss"].tap()
        XCTAssertFalse(app.staticTexts["duplicate-color-note"].exists)
        app.buttons["Back to levels"].tap()
        ready(app.buttons["level-2"])
    }

    /// Restoration before/after captures (r3 evidence gaps: the
    /// bare 0/10 cabinet and the 10/10 Master Cabinet were never
    /// captured). Seeded via the DEBUG-only
    /// -tidyup.uiCompletedLevels launch argument (in-memory,
    /// never saved); nothing here wins or spends, so later
    /// tests' fresh-economy expectations still hold.
    func testCabinetRestorationBeforeAfterCaptures() throws {
        for (completed, name) in [(0, "restoration-0of10"),
                                  (100, "restoration-10of10")] {
            app.terminate()
            app.launchArguments = ["--ui-testing",
                                   "-tidyup.store.magicPour", "2",
                                   "-tidyup.uiCompletedLevels", "\(completed)"]
            app.launch()
            XCUIDevice.shared.orientation = .landscapeLeft
            ready(app.buttons["Play"])
            app.buttons["levels"].tap()
            ready(app.buttons["level-1"])
            app.buttons["level-1"].tap()
            ready(app.buttons["tube-0"])
            let card = app.buttons["restoration-card"]
            XCTAssertTrue(card.waitForExistence(timeout: 5))
            let pieces = completed == 0 ? 0 : 10
            XCTAssertTrue(card.label.contains("\(pieces) of 10 pieces restored"),
                          "\(name) reads \(pieces)/10: \(card.label)")
            Thread.sleep(forTimeInterval: 1)
            captureFullFrame(name)
            app.buttons["Back to levels"].tap()
            ready(app.buttons["level-1"])
        }
    }

    func testCabinetStartupLayout() throws {
        // Runs first (alphabetical), on a fresh simulator: Coins 0,
        // Level 1. The cabinet rebuild (§4A): brass plaque, bottle shelf
        // with sliding doors, wooden-sign Play, sideboard with economy /
        // progress / daily / settings — all on screen at once, no dead
        // controls. Nothing here spends, wins, or navigates away, so the
        // later tests still start clean.
        app.terminate()
        app.launch()
        XCUIDevice.shared.orientation = .landscapeLeft
        ready(app.buttons["Play"])
        XCTAssertGreaterThan(app.frame.width, app.frame.height)

        // The cabinet: a small brass plaque, not a giant flat title.
        XCTAssertEqual(app.staticTexts["cabinet-plaque"].label, "Tidy Up!")
        // Economy lives in the corner chip now (Claude #10), progress
        // on the sideboard — both compact, upper area.
        XCTAssertEqual(app.staticTexts["coins-balance"].label, "Coins 0")
        XCTAssertEqual(app.staticTexts["gems-balance"].label, "Gems 0")
        XCTAssertEqual(app.staticTexts["player-level"].label, "Apothecary Level 1")
        // Play is the obvious primary action; daily cards + settings
        // row all exist with real destinations.
        let play = app.buttons["Play"]
        XCTAssertTrue(play.isHittable)
        XCTAssertTrue(app.buttons["daily-challenge"].exists)
        XCTAssertTrue(app.buttons["daily-gift"].exists)
        XCTAssertTrue(app.buttons["bonus-wheel"].exists)
        XCTAssertTrue(app.buttons["Stats"].exists)
        XCTAssertTrue(app.buttons["Settings"].exists)
        // Collection button exists now (cabinet restoration foundation).
        XCTAssertTrue(app.buttons["collection-button"].exists)

        // The bottle shelf: three half-filled bottles, visible with the
        // doors open by default, each wobbling when tapped.
        for index in 0..<3 {
            let bottle = app.buttons["cabinet-bottle-\(index)"]
            XCTAssertTrue(bottle.exists)
            XCTAssertTrue(bottle.isHittable)
        }
        app.buttons["cabinet-bottle-0"].tap()
        XCTAssertTrue(app.buttons["cabinet-bottle-0"].exists)

        // The sliding doors are real: they toggle open/closed over the
        // shelf, and never cover Play.
        XCTAssertTrue(app.buttons["Close cabinet doors"].firstMatch.exists)
        app.buttons["Close cabinet doors"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Open cabinet doors"].firstMatch
            .waitForExistence(timeout: 5))
        XCTAssertTrue(play.isHittable)
        app.buttons["Open cabinet doors"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Close cabinet doors"].firstMatch
            .waitForExistence(timeout: 5))
        for index in 0..<3 {
            XCTAssertTrue(app.buttons["cabinet-bottle-\(index)"].isHittable)
        }
        // Regression (run 48286900190): the parked doors overlapped the
        // sideboard by ~60pt — the right door's wood and knob sat under
        // the Daily/Gift cards. With the doors open, both must clear it.
        let sideboard = container("home-sideboard")
        XCTAssertTrue(sideboard.waitForExistence(timeout: 10))
        for door in app.buttons.matching(identifier: "cabinet-door")
            .allElementsBoundByIndex {
            XCTAssertLessThanOrEqual(door.frame.maxX, sideboard.frame.minX)
            XCTAssertGreaterThanOrEqual(door.frame.minX, 0)
        }
        captureFullFrame("cabinet-startup")
    }

    func testCLLandscapeScreens() throws {
        // Package C-L landscape re-layout: home cosmetics, gift sheet,
        // bonus wheel, level select, stats — all read-only. Runs on
        // fresh economy (Coins 0, Level 1): nothing here wins a level,
        // spends coins or boosters, claims a gift, or spins the wheel,
        // so the journey test still starts clean.
        app.terminate()
        app.launchArguments += ["-tidyup.unlocked", "50"]
        app.launch()
        XCUIDevice.shared.orientation = .landscapeLeft
        ready(app.buttons["Play"])

        // Home cosmetics: the Play sign hugs its content (no more
        // ~170pt of empty wood) and the XP text is a single line.
        let play = app.buttons["Play"]
        XCTAssertLessThan(play.frame.height, 140,
                          "Play sign height \(play.frame.height) — the brass-nail overlay fix should keep it under 140pt")
        let xp = app.staticTexts["xp-progress-text"]
        XCTAssertTrue(xp.exists)
        XCTAssertLessThan(xp.frame.height, 20,
                          "XP text height \(xp.frame.height) — it must be one line")
        // Display settings exist (step 1): Color Assistance picker +
        // Fast animations toggle. Read-only — nothing is toggled here.
        // The Display section sits at the bottom of the Settings List
        // (store rows stay on top), so the List is dragged down to it
        // before asserting — a List virtualizes off-screen rows.
        app.buttons["Settings"].tap()
        // Wait for the sheet to finish presenting before scrolling:
        // without this, the first scroll can land mid-animation and
        // get eaten (runs 48460083802 and 48449546586 attempt 1 both
        // failed here with the picker never appearing). Done exists
        // only while the sheet is open, same signal the gift sheet
        // uses below.
        ready(app.buttons["Done"])
        // Wait for the store request to finish before scrolling:
        // while products are loading, the List's rows change height
        // and the "Retry loading store" row appears, which re-renders
        // the List and resets the scroll offset — scrolls made during
        // the load never stick, so the Display section stays below
        // the fold (runs 48460083802, 48465385183).
        // "Retry loading store" shows only once loading is done.
        // Best-effort: if products load successfully it never appears
        // and we proceed after the timeout — the List is stable then
        // either way.
        _ = app.buttons["Retry loading store"].waitForExistence(timeout: 15)
        // Scroll the Settings List by dragging the List itself (see
        // dragListDown): app.swipeUp() leaves this List at offset 0
        // in failing runs, so reveal() can never reach the Display
        // section no matter how many attempts it gets. Drag until the
        // picker exists (max 8 drags — one drag moves ~240pt, the
        // picker needs only ~20–70pt, so this is margin, not a
        // workaround for a missing row). Same for the toggle one row
        // below it.
        let settingsList = app.collectionViews.firstMatch
        XCTAssertTrue(settingsList.waitForExistence(timeout: 5), "settings List missing")
        for _ in 0..<8 {
            if container("color-assistance-picker").exists { break }
            dragListDown(settingsList)
        }
        // waitForExistence, not a bare .exists: the row can exist
        // transiently while the List is still settling from the last
        // drag, then be virtualized away by the time a single-sampled
        // .exists is evaluated (run 48328709732 for the picker; run
        // 48462841432 for the toggle below, which reveal() saw and the
        // bare assertion then missed). Polling catches the row whenever
        // it is in the tree.
        XCTAssertTrue(container("color-assistance-picker").waitForExistence(timeout: 5),
                      "color-assistance-picker missing")
        for _ in 0..<4 {
            if app.switches["fast-animations-toggle"].exists { break }
            dragListDown(settingsList)
        }
        XCTAssertTrue(app.switches["fast-animations-toggle"].waitForExistence(timeout: 5),
                      "fast-animations-toggle missing")
        app.buttons["Done"].tap()
        ready(app.buttons["Play"])
        captureFullFrame("home-cosmetics")

        // Gift sheet: ONE ROW of all 7 day cells across the wide sheet.
        app.buttons["daily-gift"].tap()
        ready(app.buttons["Done"])
        var giftFrames: [CGRect] = []
        for day in 1...7 {
            let cell = container("gift-day-\(day)")
            XCTAssertTrue(cell.waitForExistence(timeout: 5), "gift day \(day) cell missing")
            giftFrames.append(cell.frame)
        }
        let giftY = giftFrames[0].midY
        for (index, frame) in giftFrames.enumerated() {
            XCTAssertEqual(frame.midY, giftY, accuracy: 1,
                           "gift day \(index + 1) is not in the single row")
            for other in giftFrames.prefix(index) {
                XCTAssertFalse(other.intersects(frame),
                               "gift day \(index + 1) overlaps another gift cell")
            }
        }
        XCTAssertEqual(Set(giftFrames.map { $0.midX }).count, 7,
                       "gift cells must have 7 distinct x positions")
        captureFullFrame("gift-landscape")
        app.buttons["Done"].tap()
        ready(app.buttons["Play"])

        // Bonus wheel: TWO COLUMNS — wheel left, Spin button to its
        // right, both hittable. No spin: the wheel is not spun here.
        app.buttons["bonus-wheel"].tap()
        ready(app.buttons["spin-wheel"])
        // The wheel container never surfaces as an AX element (see
        // bonus-wheel-hub), so the hub — the 64pt circle at the wheel's
        // centre — is the wheel's proxy: Spin sitting right of the hub
        // still proves the two-column layout.
        let wheel = container("bonus-wheel-hub")
        XCTAssertTrue(wheel.waitForExistence(timeout: 5))
        XCTAssertTrue(wheel.isHittable)
        let spin = app.buttons["spin-wheel"]
        XCTAssertTrue(spin.isHittable)
        XCTAssertGreaterThanOrEqual(spin.frame.minX, wheel.frame.maxX,
                                    "Spin button must sit to the right of the wheel")
        captureFullFrame("wheel-landscape")
        app.buttons["Done"].tap()
        ready(app.buttons["Play"])

        // Level select: 8 columns, all 50 levels, no cell overlaps.
        // Entered through the demoted Levels control (Claude #9).
        app.buttons["levels"].tap()
        ready(app.buttons["level-1"])
        captureFullFrame("level-select-landscape")
        // Back/Coins overlap (Package C-L follow-up): the header row
        // used to render under the translucent nav bar, so the system
        // back button sat on top of the Coins pill. The row must sit
        // below the bar, clear of it.
        let navBack = app.navigationBars.buttons.element(boundBy: 0)
        XCTAssertTrue(navBack.waitForExistence(timeout: 5), "nav back button missing")
        let coinsBalance = app.staticTexts["coins-balance"]
        XCTAssertTrue(coinsBalance.exists, "coins balance missing")
        // Frames in the message: if this ever fails again, the log
        // shows exactly which rects intersect instead of guessing.
        // Values are locals first — nested quotes inside \(...) broke
        // the build in 85b8a82 (unterminated string literal).
        let backFrame = navBack.frame
        let coinsFrame = coinsBalance.frame
        let navButtonCount = app.navigationBars.buttons.count
        let coinsMatches = app.staticTexts.matching(identifier: "coins-balance").count
        XCTAssertFalse(backFrame.intersects(coinsFrame),
                       "Back button overlaps the Coins pill — back \(backFrame), coins \(coinsFrame), nav-bar buttons: \(navButtonCount), coins-balance matches: \(coinsMatches)")
        var firstRow: [CGRect] = []
        for i in 1...8 {
            let button = app.buttons["level-\(i)"]
            XCTAssertTrue(button.exists, "level-\(i) missing")
            firstRow.append(button.frame)
        }
        let rowY = firstRow[0].midY
        for (index, frame) in firstRow.enumerated() {
            XCTAssertEqual(frame.midY, rowY, accuracy: 1,
                           "level \(index + 1) is not in the first row")
            for other in firstRow.prefix(index) {
                XCTAssertFalse(other.intersects(frame),
                               "level \(index + 1) overlaps another cell")
            }
        }
        // Every level exists: scroll through, revealing each row.
        for i in 9...50 {
            let button = app.buttons["level-\(i)"]
            if !button.exists { app.swipeUp() }
            XCTAssertTrue(button.waitForExistence(timeout: 5),
                          "level-\(i) missing after scroll")
        }
        // A later full row (41-48) also shares one y — 8 columns hold
        // past the first screenful.
        var lateRow: [CGRect] = []
        for i in 41...48 {
            let button = app.buttons["level-\(i)"]
            if !button.exists { app.swipeUp() }
            XCTAssertTrue(button.waitForExistence(timeout: 5), "level-\(i) missing")
            lateRow.append(button.frame)
        }
        let lateY = lateRow[0].midY
        for (index, frame) in lateRow.enumerated() {
            XCTAssertEqual(frame.midY, lateY, accuracy: 1,
                           "level \(41 + index) is not in its row")
            for other in lateRow.prefix(index) {
                XCTAssertFalse(other.intersects(frame),
                               "level \(41 + index) overlaps another cell")
            }
        }

        // Stats: two-column sheet, every identifier present, Done works.
        app.buttons["Stats"].tap()
        ready(app.buttons["Done"])
        for id in ["stat-player-level", "stat-levels-cleared", "stat-total-stars",
                   "stat-perfect-levels", "stat-current-streak", "stat-best-streak",
                   "stat-daily-streak", "stat-daily-challenge-streak",
                   "stat-best-daily-challenge-streak", "stat-chests-opened"] {
            XCTAssertTrue(app.staticTexts[id].exists, "\(id) missing from Stats")
        }
        captureFullFrame("stats-landscape")
        app.buttons["Done"].tap()
        ready(app.buttons["level-1"])
    }

    func testFinalLevelLayoutAndTouchTargets() throws {
        app.terminate()
        app.launchArguments += ["-tidyup.unlocked", "50"]
        app.launch()
        ready(app.buttons["Play"])
        // Entered through the demoted Levels control (Claude #9):
        // Play would go straight to level 50's game here, and this
        // test wants the grid to prove the level-50 button exists.
        app.buttons["levels"].tap()
        if !app.buttons["level-50"].isHittable { app.swipeUp() }
        ready(app.buttons["level-50"])
        app.buttons["level-50"].tap()
        ready(app.buttons["tube-0"])
        XCTAssertTrue(app.staticTexts["Level 50"].exists)
        let count = LevelGenerator.generate(index: 49).tubes.count
        var frames: [CGRect] = []
        let panel = container("side-panel")
        XCTAssertTrue(panel.exists)
        for index in 0..<count {
            let button = app.buttons["tube-\(index)"]
            XCTAssertTrue(button.isHittable)
            XCTAssertGreaterThanOrEqual(button.frame.width, 44)
            XCTAssertTrue(app.frame.contains(button.frame))
            // Landscape: every tube stays left of the side panel.
            XCTAssertLessThanOrEqual(button.frame.maxX, panel.frame.minX)
            for other in frames { XCTAssertFalse(other.intersects(button.frame)) }
            frames.append(button.frame)
        }
        captureFullFrame("level-50-layout")
    }

    /// Density decision (Dec 10): the ladder now runs to level 100,
    /// capping at 13 bottles (7+6, two shelves) with the 168pt panel
    /// permanently visible. Level 100 is the densest board: every tube
    /// hittable at 44pt+, inside the screen, left of the panel, no
    /// overlaps. Captures the 100-level grid and the dense board.
    func testDenseLevelLayoutAndTouchTargets() throws {
        app.terminate()
        app.launchArguments += ["-tidyup.unlocked", "100"]
        app.launch()
        XCUIDevice.shared.orientation = .landscapeLeft
        ready(app.buttons["Play"])
        app.buttons["levels"].tap()
        ready(app.buttons["level-2"])
        captureFullFrame("level-select-100")
        // LazyVGrid virtualizes: level-100 does not exist until scrolled
        // near. Coordinate-drag the scroll view (app.swipeUp() is
        // unreliable in landscape, see dragListDown) until it appears.
        let grid = app.scrollViews.firstMatch
        for _ in 0..<30 where !app.buttons["level-100"].isHittable {
            if grid.exists {
                dragListDown(grid)
            } else {
                app.swipeUp()
            }
        }
        ready(app.buttons["level-100"])
        app.buttons["level-100"].tap()
        ready(app.buttons["tube-0"])
        XCTAssertTrue(app.staticTexts["Level 100"].exists)
        let count = LevelGenerator.generate(index: 99).tubes.count
        XCTAssertEqual(count, 13, "Densest board is 13 bottles (7+6)")
        var frames: [CGRect] = []
        let panel = container("side-panel")
        XCTAssertTrue(panel.exists)
        for index in 0..<count {
            let button = app.buttons["tube-\(index)"]
            XCTAssertTrue(button.isHittable)
            XCTAssertGreaterThanOrEqual(button.frame.width, 44)
            XCTAssertTrue(app.frame.contains(button.frame))
            XCTAssertLessThanOrEqual(button.frame.maxX, panel.frame.minX)
            for other in frames { XCTAssertFalse(other.intersects(button.frame)) }
            frames.append(button.frame)
        }
        captureFullFrame("dense-level-layout")
        captureFullFrame("dense-level-fullframe")
    }

    func testZSymbolsModeGlyphs() throws {
        // Runs last (alphabetical, after the daily test): Symbols mode
        // is a persisted DisplaySetting, so this test owns both
        // directions — Symbols on for the capture, Standard restored
        // before it returns, so no later test ever inherits it.
        // The 11pt glyph floor is asserted by a passing check
        // (BottleNode.addSymbol: max(11, ...)) but has never been
        // observed in a still; level 50 is the proof case (tubeW 45,
        // smallest units, smallest glyphs).
        app.terminate()
        app.launchArguments += ["-tidyup.unlocked", "50"]
        app.launch()
        XCUIDevice.shared.orientation = .landscapeLeft
        ready(app.buttons["Play"])
        setColorAssistance("Symbols")
        app.buttons["levels"].tap()
        if !app.buttons["level-50"].isHittable { app.swipeUp() }
        ready(app.buttons["level-50"])
        app.buttons["level-50"].tap()
        ready(app.buttons["tube-0"])
        XCTAssertTrue(app.staticTexts["Level 50"].exists)
        captureFullFrame("symbols-mode-level-50")
        captureFullFrame("symbols-mode-level-50-fullframe")
        app.buttons["Back to levels"].tap()
        ready(app.buttons["level-2"])
        setColorAssistance("Standard")
        ready(app.buttons["level-2"])
    }

    /// Open Settings, drag to the Display section, and tap one Color
    /// Assistance segment. Same dance as the C-L test: wait for the
    /// sheet, let the store load settle, drag the List itself.
    private func setColorAssistance(_ mode: String) {
        app.buttons["Settings"].tap()
        ready(app.buttons["Done"])
        _ = app.buttons["Retry loading store"].waitForExistence(timeout: 15)
        let settingsList = app.collectionViews.firstMatch
        XCTAssertTrue(settingsList.waitForExistence(timeout: 5), "settings List missing")
        for _ in 0..<8 {
            if container("color-assistance-picker").exists { break }
            dragListDown(settingsList)
        }
        XCTAssertTrue(container("color-assistance-picker").waitForExistence(timeout: 5),
                      "color-assistance-picker missing")
        let segment = container("color-assistance-picker").buttons[mode]
        XCTAssertTrue(segment.waitForExistence(timeout: 5), "\(mode) segment missing")
        segment.tap()
        app.buttons["Done"].tap()
    }
}
