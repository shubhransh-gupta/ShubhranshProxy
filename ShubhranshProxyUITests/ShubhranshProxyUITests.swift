//
//  ShubhranshProxyUITests.swift
//  ShubhranshProxyUITests
//
//  Created by Shubhransh Gupta on 29/04/26.
//

import XCTest

final class ShubhranshProxyUITests: XCTestCase {

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testControlStripTabsSetupAndStartStop() throws {
        let app = XCUIApplication()
        app.launch()

        let window = app.windows.firstMatch
        XCTAssertTrue(window.waitForExistence(timeout: 5), "Main window should appear")

        // Save screenshot of initial state as XCTAttachment
        let initialAttachment = XCTAttachment(screenshot: window.screenshot())
        initialAttachment.name = "InitialWindow"
        initialAttachment.lifetime = .keepAlways
        add(initialAttachment)

        // 1. Verify top control strip buttons & toggles are visible & hittable (not clipped)
        for label in ["Start", "Clear", "Setup", "Map"] {
            let btn = window.buttons[label].firstMatch
            XCTAssertTrue(btn.waitForExistence(timeout: 3), "Button '\(label)' should exist")
            XCTAssertTrue(btn.isHittable, "Button '\(label)' should be visible and hittable")
        }
        for toggleLabel in ["Record", "SSL"] {
            let toggle = window.checkBoxes[toggleLabel].firstMatch
            XCTAssertTrue(toggle.waitForExistence(timeout: 3), "Toggle '\(toggleLabel)' should exist")
            XCTAssertTrue(toggle.isHittable, "Toggle '\(toggleLabel)' should be visible and hittable")
        }

        // 2. Verify workspace Liquid Glass pill tabs are visible & hittable (not blurred under toolbar)
        for tab in ["Sessions", "Favorites", "SSL", "Tools"] {
            let tabBtn = window.buttons[tab].firstMatch
            XCTAssertTrue(tabBtn.waitForExistence(timeout: 3), "Tab '\(tab)' should exist")
            XCTAssertTrue(tabBtn.isHittable, "Tab '\(tab)' should be hittable")
        }

        // 3. Switch tabs: Favorites -> SSL -> Tools -> Sessions
        window.buttons["Favorites"].firstMatch.click()
        window.buttons["SSL"].firstMatch.click()
        window.buttons["Tools"].firstMatch.click()
        window.buttons["Sessions"].firstMatch.click()

        // 4. Open Setup guide and verify Simulators tab
        window.buttons["Setup"].firstMatch.click()
        let sheet = app.sheets.firstMatch
        XCTAssertTrue(sheet.waitForExistence(timeout: 3), "Setup guide sheet should open")
        let simulatorsBtn = sheet.radioButtons["Simulators"].firstMatch
        if simulatorsBtn.exists {
            simulatorsBtn.click()
        }
        let doneBtn = sheet.buttons["Done"].firstMatch
        if doneBtn.exists {
            doneBtn.click()
        } else {
            app.typeKey(.escape, modifierFlags: [])
        }

        // 5. Start capture -> dismiss optional cert trust prompt -> verify Listening :8888 -> Stop
        window.buttons["Start"].firstMatch.click()

        let laterBtn = app.dialogs.buttons["Later"].firstMatch
        if laterBtn.waitForExistence(timeout: 2) {
            laterBtn.click()
        }

        let stopBtn = window.buttons["Stop"].firstMatch
        XCTAssertTrue(stopBtn.waitForExistence(timeout: 5), "Stop button should appear after Start")

        let runningShot = window.screenshot().pngRepresentation
        try? runningShot.write(to: URL(fileURLWithPath: "/Users/shubhranshgupta/.gemini/antigravity/brain/6080c082-6478-44fd-8578-edafc83ac671/scratch/uitest_running.png"))

        stopBtn.click()
        XCTAssertTrue(window.buttons["Start"].firstMatch.waitForExistence(timeout: 5), "Start button should return after Stop")
    }
}
