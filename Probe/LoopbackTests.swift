import XCTest

final class LoopbackTests:XCTestCase {
    @MainActor func observe(_ mode:String, seconds:Double) -> (String,String) {
        if !mode.hasPrefix("session") {
            // Separate cold Safari launch and first-run UI from the timed callback attempt.
            let safari=XCUIApplication(bundleIdentifier:"com.apple.mobilesafari")
            safari.activate()
            let start=safari.buttons["Continue"].firstMatch
            if start.waitForExistence(timeout:4) && start.isHittable { start.tap() }
            XCUIDevice.shared.press(.home)
        }
        let app=XCUIApplication()
        app.launchEnvironment["LAB_MODE"]=mode
        app.launchArguments=["-AppleLanguages","(en)","-AppleLocale","en_US"]
        app.launch()
        XCTAssertTrue(app.buttons["Start"].waitForExistence(timeout:8))
        app.buttons["Start"].tap()
        if mode.hasPrefix("session") {
            let spring=XCUIApplication(bundleIdentifier:"com.apple.springboard")
            let allow=spring.alerts.buttons["Continue"].firstMatch
            if allow.waitForExistence(timeout:3) { allow.tap() }
            else if app.alerts.buttons["Continue"].firstMatch.exists { app.alerts.buttons["Continue"].firstMatch.tap() }
        } else {
            let safari=XCUIApplication(bundleIdentifier:"com.apple.mobilesafari")
            if safari.wait(for:.runningForeground,timeout:4) {
                print("LAB \(mode) system Safari foreground")
                let start=safari.buttons["Continue"].firstMatch
                if start.exists && start.isHittable { start.tap() }
            }
        }
        Thread.sleep(forTimeInterval:seconds)
        if !mode.hasPrefix("session") {
            let spring = XCUIApplication(bundleIdentifier:"com.apple.springboard")
            XCUIDevice.shared.press(.home)
            let icon = spring.icons["LoopbackLab"].firstMatch
            if icon.waitForExistence(timeout:5) && icon.isHittable {
                icon.tap()
                XCTAssertTrue(app.wait(for:.runningForeground,timeout:15))
            } else {
                app.activate()
            }
        }
        if mode=="cancel" { app.buttons["Cancel"].tap() }
        Thread.sleep(forTimeInterval:1.5)
        let result=app.staticTexts["result"]
        let completed = XCTNSPredicateExpectation(predicate:NSPredicate(format:"label != %@", "pending"),object:result)
        _ = XCTWaiter.wait(for:[completed],timeout:12)
        let outcome=result.label
        let events=app.staticTexts["events"].label
        print("LAB \(mode) outcome=\(outcome) events=\(events)")
        if outcome=="pending" && app.buttons["Cancel"].isHittable { app.buttons["Cancel"].tap() }
        app.terminate()
        return (outcome,events)
    }
    @MainActor func testSessionCancellation() {
        let (status,events)=observe("session-cancel",seconds:5)
        XCTAssertEqual(status,"cancelled")
        XCTAssertTrue(events.contains("browser-get") && events.contains("closed") && !events.contains("callback"))
    }
    @MainActor func testSessionExpiry() {
        let (status,events)=observe("session-timeout",seconds:17)
        XCTAssertEqual(status,"expired")
        XCTAssertTrue(events.contains("browser-get") && events.contains("closed") && !events.contains("callback"))
    }
    @MainActor func testExternalSafari() {
        let (status,events)=observe("fast",seconds:4)
        XCTAssertTrue(events.contains("browser-get"))
        XCTAssertTrue(events.contains("callback closed"))
        XCTAssertEqual(status,"received")
    }
    @MainActor func testCancel() {
        let (status,events)=observe("cancel",seconds:3)
        XCTAssertEqual(status,"cancelled")
        XCTAssertTrue(events.contains("browser-get") && events.contains("closed") && !events.contains("callback"))
    }
    @MainActor func testTimeout() {
        let (status,events)=observe("timeout",seconds:8)
        XCTAssertEqual(status,"expired")
        XCTAssertTrue(events.contains("browser-get") && events.contains("closed") && !events.contains("callback"))
    }
    @MainActor func testRejectDuplicateState() {
        let (status,events)=observe("bad-state",seconds:4)
        XCTAssertEqual(status,"rejected")
        XCTAssertTrue(events.contains("browser-get") && !events.contains("callback"))
    }
    @MainActor func testDelayedObservation() {
        let (status,events)=observe("delayed",seconds:17)
        XCTAssertTrue(events.contains("browser-get"))
        XCTAssertEqual(status,"received")
        XCTAssertTrue(events.contains("callback closed"))
    }
    @MainActor func testLongSystemSession() {
        let (status,events)=observe("session-delay",seconds:18)
        XCTAssertEqual(status,"received")
        XCTAssertTrue(events.contains("browser-get") && events.contains("callback closed"))
    }
    @MainActor func testSystemSessionObservation() {
        let (status,events)=observe("session",seconds:5)
        XCTAssertEqual(status,"received")
        XCTAssertTrue(events.contains("browser-get") && events.contains("callback closed"))
    }
}
