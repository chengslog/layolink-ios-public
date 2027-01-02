import XCTest
import UIKit

final class ChaoXiUITests: XCTestCase {
    @MainActor private func boot(extraArguments: [String] = [], dark: Bool = false) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        let storage = UUID().uuidString
        app.launchArguments = [
            "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", "-ChaoXiScreens", "-TestStorage",
            storage,
        ]
        if dark { app.launchArguments += ["-test.assistant." + storage, "深色"] }
        app.launchArguments += extraArguments
        app.launch()
        _ = find(app, "tab.today")
        return app
    }
    @MainActor private func capture(_ name: String, delay: Double = 0.36) {
        Thread.sleep(forTimeInterval: delay)
        let picture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        picture.name = name
        picture.lifetime = .keepAlways
        add(picture)
    }
    // Only these synthetic screenshots are eligible for the public scene artefact.
    @MainActor private func layoutEvidence(_ name: String) {
        Thread.sleep(forTimeInterval: 0.45)
        let screen = XCUIScreen.main.screenshot()
        let png = XCTAttachment(data: screen.pngRepresentation, uniformTypeIdentifier: "public.png")
        png.name = "Layout49-" + name + ".png"
        png.lifetime = .keepAlways
        add(png)
    }
    // Toolbar accessibility frames often describe the glyph inside the system glass.
    // Measure the rendered circle separately from the label's bounding rectangle.
    @MainActor private func checkToolbarCircle(
        _ app: XCUIApplication, _ element: XCUIElement, name: String, expected: Int = 44
    ) {
        let frame = settledFrame(element)
        XCTAssertTrue(element.isHittable, name)
        let (diameter, contrast) = Pixels(app).rim(frame, radii: expected == 56 ? 22...33 : 18...29)
        print("D50 CIRCLE \(name) label=\(frame) rendered=\(diameter) edge=\(contrast)")
        XCTAssertGreaterThan(contrast, 0)
        XCTAssertEqual(CGFloat(diameter), CGFloat(expected), accuracy: 2, name)
    }

    @MainActor private func checkDock(_ app: XCUIApplication, frames: [CGRect], narrow: Bool, left: Bool) {
        let tabs = Array(frames.prefix(3))
        let ai = frames[3], add = frames[4]
        let height: CGFloat = narrow ? 48 : 54
        let width: CGFloat = narrow ? 320 : app.frame.width
        let margin: CGFloat = narrow ? 16 : 20
        let origin = (app.frame.width - width) / 2
        let capsule = tabs.reduce(CGRect.null) { $0.union($1) }
            .insetBy(dx: -4, dy: -(height - tabs[0].height) / 2)
        let firstGap = left ? capsule.minX - ai.maxX : ai.minX - capsule.maxX
        let secondGap = left ? ai.minX - add.maxX : add.minX - ai.maxX
        let bottom = app.frame.maxY - add.maxY
        print("D50 DOCK width=\(width) capsule=\(capsule) ai=\(ai) add=\(add) gaps=\(firstGap),\(secondGap) bottom=\(bottom)")
        for rect in [ai, add] {
            XCTAssertEqual(rect.width, height, accuracy: 0.5)
            XCTAssertEqual(rect.height, height, accuracy: 0.5)
            XCTAssertEqual(rect.midY, capsule.midY, accuracy: 0.5)
        }
        for tab in tabs {
            XCTAssertEqual(tab.width, (width - margin * 2 - height * 2 - 16 - 8) / 3, accuracy: 0.5)
            XCTAssertEqual(tab.height, narrow ? 44 : 46, accuracy: 0.5)
            XCTAssertEqual(tab.midY, add.midY, accuracy: 0.5)
        }
        XCTAssertEqual(firstGap, 8, accuracy: 0.5)
        XCTAssertEqual(secondGap, 8, accuracy: 0.5)
        XCTAssertEqual(min(capsule.minX, add.minX) - origin, margin, accuracy: 0.5)
        XCTAssertEqual(origin + width - max(capsule.maxX, add.maxX), margin, accuracy: 0.5)
        XCTAssertEqual(bottom, 21, accuracy: 0.5)
        // The reference indicator's top is 13pt from the edge. Simulator screenshots
        // omit the indicator itself, so only the physical bottom inset is measured here.
        XCTAssertEqual(bottom - 13, 8, accuracy: 0.5)
    }

    @MainActor private func checkHomeEnd(_ app: XCUIApplication, page: String, dock: CGRect, width: CGFloat) {
        // The fixtures have a known last button in the final card. Its own inset
        // is separate from the requested 16pt gap from the card to the dock.
        let id: String
        let inside: CGFloat
        switch page {
        case "today": (id, inside) = ("stock.stock-2", 8)
        case "tasks": (id, inside) = ("folder.tag.tag-6", 5)
        case "journal": (id, inside) = ("records", 14)
        default: XCTFail("Unrecognized page"); return
        }
        let last = find(app, id)
        let frame = settledFrame(last)
        let gap = dock.minY - frame.maxY - inside
        print("D50 HOME_END \(page) width=\(width) last=\(frame) dock=\(dock) inside=\(inside) gap=\(gap)")
        XCTAssertTrue(last.isHittable)
        XCTAssertEqual(gap, 16, accuracy: 1)
        XCTAssertEqual(app.frame.maxY - frame.maxY - inside, width <= 360 ? 85 : 91, accuracy: 1)
    }

    @MainActor func testStableNavigation49() {
        let app = boot(extraArguments: ["-Scene49", "today"])
        let ids = ["tab.today", "tab.tasks", "tab.journal", "assistant.open", "add"]
        for (tab, name) in [("tab.today","today"),("tab.tasks","tasks"),("tab.journal","journal")] {
            if name != "today" { tap(app, tab) }
            Thread.sleep(forTimeInterval: 0.5)
            let targets = ids.map { find(app, $0) }
            let initial = targets.map(\.frame)
            checkDock(app, frames: initial, narrow: false, left: false)
            for (index, frame) in initial.enumerated() {
                print("D49 \(ids[index]) \(frame)")
                XCTAssertGreaterThanOrEqual(frame.width, 43.9)
                XCTAssertGreaterThanOrEqual(frame.height, 43.9)
            }
            // Verify unified 54pt dock equal height, 8pt uniform spacing, 20pt side inset and 21pt Home Indicator bottom clearance.
            let aiFrame = initial[3]
            let addFrame = initial[4]
            XCTAssertEqual(aiFrame.width, 54, accuracy: 1)
            XCTAssertEqual(aiFrame.height, 54, accuracy: 1)
            XCTAssertEqual(addFrame.size.width, aiFrame.size.width, accuracy: 0.5)
            XCTAssertEqual(addFrame.size.height, aiFrame.size.height, accuracy: 0.5)
            XCTAssertEqual(addFrame.midY, aiFrame.midY, accuracy: 0.5)
            XCTAssertEqual(initial[0].midY, aiFrame.midY, accuracy: 0.5)
            XCTAssertEqual(addFrame.minX - aiFrame.maxX, 8, accuracy: 1)
            XCTAssertEqual(app.frame.maxX - addFrame.maxX, 20, accuracy: 1)
            XCTAssertEqual(app.frame.maxY - addFrame.maxY, 21, accuracy: 1.5)
            layoutEvidence(name + "-rest")
            let title = name == "today" ? "今天" : name == "tasks" ? "待办" : "投资手记"
            let heading = homeHeading(app, title)
            print("D49 REST \(title) \(heading.frame)")
            XCTAssertGreaterThanOrEqual(heading.frame.height, 27)
            XCTAssertLessThan(heading.frame.minY, 150)
            let logo = find(app, "settings")
            let restingMark = settledFrame(logo)
            XCTAssertEqual(heading.frame.midY, restingMark.midY, accuracy: 1)
            XCTAssertEqual(app.frame.maxX - restingMark.maxX, 20, accuracy: 1)
            checkToolbarCircle(app, logo, name: name + "-settings", expected: 56)
            XCTAssertTrue(logo.isHittable)
            XCTAssertEqual(logo.frame.width, 56, accuracy: 1)
            XCTAssertEqual(logo.frame.height, 56, accuracy: 1)
            XCTAssertEqual(logo.frame.maxY - heading.frame.maxY, (56 - heading.frame.height) / 2, accuracy: 1)
            for up in [true, false] {
                if up { app.swipeUp() } else { app.swipeDown() }
                Thread.sleep(forTimeInterval: 0.65)
                for i in targets.indices {
                    let current = targets[i].frame
                    XCTAssertEqual(current.width, initial[i].width, accuracy: 0.5)
                    XCTAssertEqual(current.height, initial[i].height, accuracy: 0.5)
                    XCTAssertEqual(current.minX, initial[i].minX, accuracy: 0.5)
                    XCTAssertEqual(current.minY, initial[i].minY, accuracy: 0.5)
                    XCTAssertTrue(targets[i].isHittable)
                }
                if up {
                    layoutEvidence(name + "-scroll")
                    checkHomeEnd(app, page: name, dock: addFrame, width: app.frame.width)
                    let compact = homeHeading(app, title)
                    print("D49 SCROLL \(title) \(compact.frame)")
                    XCTAssertLessThan(compact.frame.minY, 125)
                    XCTAssertLessThanOrEqual(compact.frame.height, 48)
                    XCTAssertTrue(logo.isHittable)
                    XCTAssertEqual(logo.frame.maxX, restingMark.maxX, accuracy: 0.5)
                    XCTAssertEqual(logo.frame.minY, restingMark.minY, accuracy: 0.5)
                    XCTAssertEqual(logo.frame.midY, compact.frame.midY, accuracy: 1)
                    XCTAssertEqual(logo.frame.width, 44, accuracy: 1)
                    XCTAssertEqual(logo.frame.height, 44, accuracy: 1)
                    XCTAssertFalse(app.staticTexts["home.subtitle"].exists)
                    XCTAssertEqual(app.staticTexts.matching(identifier: "home.title").count, 1)
                } else {
                    XCTAssertEqual(settledFrame(logo), restingMark)
                }
            }
        }
        let mark = find(app,"settings")
        XCTAssertEqual(mark.frame.width, 56, accuracy: 1)
        XCTAssertEqual(mark.frame.height, 56, accuracy: 1)
        tap(app, "settings")
        let entry = find(app, "settings.外观与主题")
        let layout = find(app, "settings.文字与布局")
        layoutEvidence("settings")
        for forbidden in ["柔雾 · 浅", "柔雾 · 深", "晨雾 · 浅", "晨雾 · 深"] {
            XCTAssertFalse(app.staticTexts[forbidden].exists, "Theme badge must be removed: " + forbidden)
        }
        let section = app.staticTexts["外观与显示"].firstMatch
        XCTAssertTrue(section.waitForExistence(timeout: 4))
        let height = layout.frame.maxY - min(section.frame.minY, entry.frame.minY)
        // Count the section heading and reserve the home indicator, too.
        let available = app.frame.maxY - find(app, "back").frame.maxY - 34
        print("D49 SETTINGS \(height) / \(available) = \(height / available)")
        XCTAssertGreaterThan(height, 2 * 44)
        XCTAssertLessThan(height / available, 0.25)
        XCTAssertTrue(find(app,"settings.同步与数据").isHittable)
        XCTAssertTrue(find(app,"switch.今日进度").isHittable)
        XCTAssertTrue(find(app,"switch.隐藏金额").isHittable)
        XCTAssertFalse(app.buttons["theme.air_glass"].exists)
        tap(app, "settings.外观与主题")
        XCTAssertTrue(find(app,"theme.air_glass").isHittable)
        XCTAssertTrue(find(app,"theme.soft_monolith").isHittable)
        for forbidden in ["柔雾 · 浅", "柔雾 · 深", "晨雾 · 浅", "晨雾 · 深"] {
            XCTAssertFalse(app.staticTexts[forbidden].exists, "Theme badge must be removed on appearance: " + forbidden)
        }
        layoutEvidence("appearance")
        tap(app, "back")
        let brand = find(app, "settings.brand")
        for _ in 0..<5 where !brand.isHittable || brand.frame.maxY > app.frame.maxY - 20 {
            app.swipeUp()
        }
        XCTAssertTrue(brand.isHittable)
        XCTAssertTrue(brand.label.contains("0.9.16 (53)"))
        let update = find(app, "updates.check")
        XCTAssertFalse(update.label.contains("0.9.16"))
        XCTAssertNil((update.value as? String)?.range(of: #"\d+\.\d+\.\d+"#, options: .regularExpression))
        layoutEvidence("settings-brand")
    }

    @MainActor func testCompactColumns49() {
        let app = XCUIApplication()
        let store = UUID().uuidString
        app.launchArguments = [
            "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", "-ChaoXiScreens", "-TestStorage", store,
            "-Scene49", "today", "-CompactFixture", "-OpaqueFixture", "-LeftFixture", "-test.assistant." + store, "深色",
        ]
        app.launch()
        let left = (app.frame.width - 320) / 2
        let ids = ["tab.today", "tab.tasks", "tab.journal"]
        for (name, title) in [("today","今天"),("tasks","待办"),("journal","投资手记")] {
            if name != "today" { tap(app, "tab." + name) }
            let hint = settledFrame(find(app, "home.subtitle"))
            let heading = homeHeading(app, title).frame
            let add = find(app, "add").frame
            let ai = find(app, "assistant.open").frame
            print("D49 COMPACT \(title) \(left) \(heading) \(hint) \(add) \(ai)")
            XCTAssertEqual(hint.minX - left, 12, accuracy: 1)
            XCTAssertGreaterThanOrEqual(heading.minX, left + 10)
            XCTAssertEqual(heading.minX, hint.minX, accuracy: 6)
            XCTAssertEqual(add.minX - left, 16, accuracy: 1)
            XCTAssertEqual(add.width, 48, accuracy: 1)
            XCTAssertEqual(add.height, 48, accuracy: 1)
            XCTAssertEqual(add.size, ai.size)
            XCTAssertEqual(ai.minX - add.maxX, 8, accuracy: 1)
            var frames: [CGRect] = []
            for id in ids {
                let tab = find(app, id)
                frames.append(tab.frame)
                XCTAssertTrue(tab.isHittable)
                XCTAssertEqual(tab.isSelected, id == "tab." + name, id)
                XCTAssertGreaterThanOrEqual(tab.frame.minX, ai.maxX + 7)
                XCTAssertGreaterThanOrEqual(tab.frame.width, 44)
                XCTAssertGreaterThanOrEqual(tab.frame.height, 44)
                XCTAssertEqual(tab.frame.midY, ai.midY, accuracy: 1)
                XCTAssertLessThanOrEqual(tab.frame.maxX, left + 320 - 15)
            }
            checkDock(app, frames: frames + [ai, add], narrow: true, left: true)
            layoutEvidence("compact-" + name + "-dark")
            app.swipeUp()
            Thread.sleep(forTimeInterval: 0.65)
            layoutEvidence("compact-" + name + "-end-dark")
            let after = (ids + ["assistant.open", "add"]).map { find(app, $0).frame }
            XCTAssertEqual(after, frames + [ai, add])
            checkHomeEnd(app, page: name, dock: add, width: 320)
            app.swipeDown()
        }
    }

    @MainActor func testPrivateFigures49() {
        let app = boot(extraArguments: ["-Scene49", "journal"])
        let initial = find(app,"period.value").label
        XCTAssertTrue(initial.contains("−¥"))
        let heroBefore = settledFrame(find(app, "market.chart"))
        tap(app,"portfolio.privacy")
        XCTAssertEqual(find(app,"period.value").label,"¥ ••••••")
        let heroAfter = settledFrame(find(app, "market.chart"))
        print("D50 HERO_PRIVACY_DELTA journal before=\(heroBefore.height) after=\(heroAfter.height)")
        XCTAssertEqual(heroAfter.height, heroBefore.height, accuracy: 1.5)
        layoutEvidence("journal-locked")
        tap(app, "tab.today")
        XCTAssertEqual(find(app,"today.value").label,"¥ ••••••")
        let todayLocked = settledFrame(find(app, "today.investment"))
        tap(app,"today.privacy")
        let todayUnlocked = settledFrame(find(app, "today.investment"))
        print("D50 HERO_PRIVACY_DELTA today locked=\(todayLocked.height) unlocked=\(todayUnlocked.height)")
        XCTAssertEqual(todayUnlocked.height, todayLocked.height, accuracy: 1.5)
        tap(app, "tab.journal")
        XCTAssertEqual(find(app,"period.value").label,initial)
    }

    @MainActor func testCompactFigureMask50() {
        let app = boot(extraArguments: [
            "-Scene49", "journal", "-CompactFixture",
            "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityM",
        ])
        let segment = find(app, "holding.0")
        XCTAssertEqual(segment.label, "跟踪中 (3)")
        XCTAssertEqual(find(app, "holding.1").label, "已结束 (1)")
        let track = settledFrame(segment)
        XCTAssertGreaterThanOrEqual(track.width, 90)
        XCTAssertEqual(track.height, 44, accuracy: 0.5)
        let search = find(app, "stocks.find").frame
        XCTAssertEqual(search.midY, track.midY, accuracy: 0.5)
        let row = find(app, "stock.stock-0")
        let unmaskedRow = settledFrame(row)
        let journal = settledFrame(find(app, "market.chart"))
        let original = find(app, "period.value").label
        XCTAssertTrue(original.contains("−¥"))
        tap(app, "portfolio.privacy")
        XCTAssertEqual(app.state, .runningForeground)
        XCTAssertEqual(find(app, "period.value").label, "¥ ••••••")
        XCTAssertFalse(app.staticTexts[original].exists)
        let masked = settledFrame(find(app, "market.chart"))
        let maskedRow = settledFrame(row)
        print("D50 LARGE_JOURNAL before=\(journal) masked=\(masked) first=\(unmaskedRow) hidden=\(maskedRow) segment=\(track)")
        XCTAssertEqual(masked.height, journal.height, accuracy: 1)
        XCTAssertEqual(maskedRow.minY, unmaskedRow.minY, accuracy: 1)
        XCTAssertEqual(maskedRow.height, unmaskedRow.height, accuracy: 1)
        XCTAssertFalse(row.label.contains("28.40"))
        layoutEvidence("b50-journal-locked-320")
        tap(app, "portfolio.privacy")
        XCTAssertEqual(find(app, "period.value").label, original)
        XCTAssertEqual(settledFrame(row).minY, unmaskedRow.minY, accuracy: 1)
        tap(app, "portfolio.privacy")
        XCTAssertEqual(find(app, "period.value").label, "¥ ••••••")
        XCTAssertEqual(settledFrame(find(app, "market.chart")).height, journal.height, accuracy: 1)
        tap(app, "tab.today")
        XCTAssertEqual(find(app, "today.value").label, "¥ ••••••")
        let today = settledFrame(find(app, "today.investment"))
        layoutEvidence("b50-today-locked-320")
        tap(app, "today.privacy")
        let revealed = settledFrame(find(app, "today.investment"))
        XCTAssertTrue(find(app, "today.value").label.contains("−¥"))
        tap(app, "today.privacy")
        let hidden = settledFrame(find(app, "today.investment"))
        print("D50 LARGE_TODAY masked=\(today) revealed=\(revealed) hidden=\(hidden)")
        XCTAssertEqual(today.height, revealed.height, accuracy: 1)
        XCTAssertEqual(hidden.height, revealed.height, accuracy: 1)
    }

    @MainActor private func checkEditorIsolation(_ app: XCUIApplication, name: String) {
        XCTAssertFalse(app.descendants(matching: .any).matching(identifier: "settings").firstMatch.exists)
        let surface = settledFrame(find(app, "editor.surface"))
        let save = find(app, "editor.save")
        XCTAssertTrue(save.isHittable)
        let shot = Pixels(app)
        // The root toolbar and the large title can both bleed through even if
        // their AX nodes are hidden. Sample the unprinted portions of this form.
        func variation(x: CGFloat, y: CGFloat, width: Int, height: Int) -> Int {
            var low = 765, high = 0
            for i in 0..<height {
                for j in 0..<width {
                    let value = shot.rgb(x + CGFloat(j), y + CGFloat(i)).reduce(0, +)
                    low = min(low, value)
                    high = max(high, value)
                }
            }
            return high - low
        }
        let mark = variation(x: surface.maxX - 31, y: surface.minY - 11, width: 14, height: 9)
        let header = variation(x: surface.minX + 76, y: save.frame.midY + 4, width: 26, height: 16)
        print("D50 EDITOR \(name) surface=\(surface) markRange=\(mark) titleRange=\(header)")
        XCTAssertLessThan(mark, 45, "The home mark must not float over the editor")
        XCTAssertLessThan(header, 24, "The underlying large title must not show through")
    }

    @MainActor func testCompanyActions50() {
        let store = UUID().uuidString
        let app = XCUIApplication()
        app.launchArguments = [
            "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", "-ChaoXiScreens",
            "-TestStorage", store, "-Scene49", "journal",
            "-test.theme." + store, "soft_monolith", "-test.assistant." + store, "浅色",
        ]
        app.launch()
        _ = find(app, "tab.journal")
        tap(app, "stock.stock-2")
        let overview = settledFrame(find(app, "section.overview"))
        let quote = find(app, "company.quote").frame
        XCTAssertEqual(quote.minY - overview.maxY, 12, accuracy: 0.5)
        var previous = CGRect.null
        for section in ["overview", "trades", "reviews", "ideas", "articles"] {
            let item = find(app, "section." + section)
            let frame = item.frame
            XCTAssertTrue(item.isHittable)
            XCTAssertEqual(frame.width, overview.width, accuracy: 0.5)
            XCTAssertGreaterThanOrEqual(frame.width, 44)
            XCTAssertEqual(frame.height, 44, accuracy: 0.5)
            XCTAssertEqual(frame.midY, overview.midY, accuracy: 0.5)
            if !previous.isNull { XCTAssertGreaterThanOrEqual(frame.minX, previous.maxX) }
            previous = frame
        }
        let index = find(app, "section.index")
        let indexFrame = settledFrame(index)
        XCTAssertEqual(index.label, "指数观察")
        print("D50 INDEX element=\(index.elementType.rawValue) buttons=\(app.buttons.matching(identifier: "section.index").count)")
        XCTAssertEqual(index.elementType, .button)
        XCTAssertEqual(app.buttons.matching(identifier: "section.index").count, 1)
        XCTAssertFalse(index.isSelected)
        XCTAssertTrue(index.isHittable)
        XCTAssertGreaterThanOrEqual(indexFrame.width, 44)
        XCTAssertEqual(indexFrame.height, 44, accuracy: 0.5)
        print("D50 ETF segment=\(overview) quote=\(quote) toolbar=\(indexFrame)")
        XCTAssertLessThanOrEqual(indexFrame.maxY, overview.minY)
        XCTAssertEqual(indexFrame.midY, find(app, "back").frame.midY, accuracy: 6)
        tap(app, "section.index")
        _ = find(app, "index.trend")
        XCTAssertTrue(index.isSelected)
        layoutEvidence("b50-etf-index")
        tap(app, "section.overview")
        _ = find(app, "company.quote")
        XCTAssertFalse(index.isSelected)
        XCTAssertTrue(find(app, "section.overview").isSelected)
        tap(app, "back")
        _ = find(app, "stock.stock-2")

        tap(app, "add")
        let cancel = find(app, "editor.cancel")
        let formButton = settledFrame(cancel)
        let save = find(app, "editor.save").frame
        XCTAssertEqual(formButton.midY, save.midY, accuracy: 0.5)
        XCTAssertEqual(save.height, 44, accuracy: 0.5)
        checkEditorIsolation(app, name: "company")
        layoutEvidence("b50-company-form")
        tap(app, "editor.cancel")
        XCTAssertTrue(cancel.waitForNonExistence(timeout: 4))

        tap(app, "settings")
        tap(app, "settings.行情与显示")
        let close = find(app, "panel.close")
        let quoteButton = settledFrame(close)
        print("D50 PANELS company=\(formButton) save=\(save) quotes=\(quoteButton)")
        for button in [formButton, quoteButton] {
            XCTAssertEqual(button.width, 44, accuracy: 0.5)
            XCTAssertEqual(button.height, 44, accuracy: 0.5)
        }
        layoutEvidence("b50-quote-close")
        tap(app, "panel.close")
        XCTAssertTrue(close.waitForNonExistence(timeout: 4))
        XCTAssertTrue(find(app, "settings.行情与显示").isHittable)
    }

    @MainActor func testBuild50VisualAndNavFixes() {
        let store = UUID().uuidString
        let app = XCUIApplication()
        app.launchArguments = [
            "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", "-ChaoXiScreens",
            "-TestStorage", store, "-Scene49", "journal", "-ShowExplanationFixture",
            "-test.theme." + store, "soft_monolith", "-test.assistant." + store, "浅色",
        ]
        app.launch()
        _ = find(app, "tab.journal")
        // 1. Soft Monolith Light Journal: dark Obsidian hero explanation chevron + segmented spacing + zero-jump hide amounts.
        let explanation = find(app, "portfolio.explanation")
        XCTAssertTrue(explanation.isHittable)
        let holdingSeg = find(app, "holding.0").frame
        let firstCompany = find(app, "stock.stock-0").frame
        let search = find(app, "stocks.find").frame
        print("D50 HOLDING seg=\(holdingSeg) firstCompany=\(firstCompany) gap=\(firstCompany.minY - holdingSeg.maxY)")
        XCTAssertEqual(holdingSeg.height, 44, accuracy: 0.5)
        XCTAssertEqual(search.height, 44, accuracy: 0.5)
        XCTAssertEqual(search.midY, holdingSeg.midY, accuracy: 0.5)
        XCTAssertEqual(firstCompany.minY - holdingSeg.maxY, 12, accuracy: 0.5)
        layoutEvidence("b50-journal-soft")
        tap(app, "portfolio.explanation")
        XCTAssertEqual(explanation.value as? String, "已展开")
        tap(app, "portfolio.explanation")
        XCTAssertEqual(explanation.value as? String, "已收起")

        // 2. Soft Monolith Light Company detail: native top bar and zero stray root settings button.
        tap(app, "stock.stock-0")
        let companyBack = find(app, "back")
        XCTAssertTrue(companyBack.isHittable)
        checkToolbarCircle(app, companyBack, name: "company-back")
        XCTAssertFalse(app.buttons["settings"].exists, "Root HomeSettings button must not appear on pushed company screen")
        layoutEvidence("b50-company-native")
        tap(app, "back")

        // 3. Soft Monolith Light Tasks directory: single progress ring + light-fog bright glass dock.
        tap(app, "tab.tasks")
        layoutEvidence("b50-tasks-soft")

        // 4. Native secondary nav bar on Today detail + inline new task card disabled submit button.
        tap(app, "list.today")
        let todayBack = find(app, "back")
        let filterBtn = find(app, "filter")
        print("D50 TODAY_NAV back=\(todayBack.frame) filter=\(filterBtn.frame)")
        checkToolbarCircle(app, todayBack, name: "today-back")
        XCTAssertEqual(todayBack.frame.midY, filterBtn.frame.midY, accuracy: 6)
        XCTAssertFalse(app.buttons["settings"].exists, "Root HomeSettings button must not appear on pushed Today screen")
        layoutEvidence("b50-today-native")
        tap(app, "add")
        let submit = find(app, "task.submit")
        XCTAssertFalse(submit.isEnabled)
        layoutEvidence("b50-new-task-soft")
        let titleField = find(app, "task.title")
        let notesField = find(app, "task.notes")
        print("D50 FORM disabled=\(submit.frame) title=\(titleField.frame) notes=\(notesField.frame)")
        XCTAssertEqual(titleField.frame.minX, notesField.frame.minX, accuracy: 1)
        titleField.tap()
        titleField.typeText("测试待办")
        XCTAssertTrue(submit.wait(for: \.isEnabled, toEqual: true, timeout: 3))
        let enabledFrame = settledFrame(submit)
        print("D50 FORM enabled=\(enabledFrame)")
        XCTAssertGreaterThanOrEqual(enabledFrame.height, 43.9)
        layoutEvidence("b50-new-task-enabled")
        let taskCard = find(app, "task.card")
        tap(app, "task.cancel")
        let discard = app.alerts.buttons["放弃修改"]
        XCTAssertTrue(discard.waitForExistence(timeout: 2))
        discard.tap()
        XCTAssertTrue(discard.waitForNonExistence(timeout: 3))
        XCTAssertTrue(taskCard.waitForNonExistence(timeout: 3))
        // The editing toolbar has a local escape action. Wait for the route's
        // native back button to replace it before checking the project route.
        let backAfterDiscard = find(app, "back")
        XCTAssertTrue(backAfterDiscard.wait(for: \.isHittable, toEqual: true, timeout: 3))
        let restoredBack = settledFrame(backAfterDiscard)
        print("D50 DISCARD back=\(restoredBack)")
        XCTAssertEqual(restoredBack.width, 44, accuracy: 0.5)
        XCTAssertEqual(restoredBack.height, 44, accuracy: 0.5)
        tap(app, "back")

        // 5. Native secondary nav bar on Project detail.
        tap(app, "folder.project.project-0")
        let projBack = find(app, "back")
        let projMenu = find(app, "folder.menu")
        print("D50 PROJECT_NAV back=\(projBack.frame) menu=\(projMenu.frame)")
        checkToolbarCircle(app, projBack, name: "project-back")
        checkToolbarCircle(app, projMenu, name: "project-menu")
        XCTAssertEqual(projBack.frame.midY, projMenu.frame.midY, accuracy: 6)
        XCTAssertFalse(app.buttons["settings"].exists, "Root HomeSettings button must not appear on pushed Project screen")
        layoutEvidence("b50-project-native")
        tap(app, "back")

        // 6. Settings scrolled past InlineSelect ("收件箱") + push to Transfer: zero status-bar escape & zero cross-page ghosting.
        tap(app, "settings")
        _ = find(app, "settings.同步与数据")
        XCTAssertFalse(app.buttons["settings"].exists, "Root HomeSettings button must not appear on Settings screen")
        let settingsBack = find(app, "back")
        checkToolbarCircle(app, settingsBack, name: "settings-back")
        let inboxMenu = app.buttons.matching(NSPredicate(format: "label CONTAINS '收件箱'")).firstMatch
        XCTAssertTrue(inboxMenu.waitForExistence(timeout: 4))
        let initialInbox = settledFrame(inboxMenu)
        XCTAssertTrue(inboxMenu.isHittable)
        XCTAssertGreaterThanOrEqual(initialInbox.minY, settingsBack.frame.maxY)
        app.swipeUp()
        let offscreenInbox = settledFrame(inboxMenu)
        print("D50 INBOX before=\(initialInbox) after=\(offscreenInbox) hittable=\(inboxMenu.isHittable)")
        // A ScrollView keeps offscreen accessibility elements. Prove that the entire
        // row has left the viewport, not just that its origin is above the title.
        XCTAssertLessThanOrEqual(offscreenInbox.maxY, app.frame.minY)
        XCTAssertFalse(inboxMenu.isHittable)
        checkClearSettingsHeader(app, back: settingsBack)
        layoutEvidence("b50-settings-scroll-soft")
        app.swipeDown()
        XCTAssertTrue(inboxMenu.wait(for: \.isHittable, toEqual: true, timeout: 4))
        XCTAssertEqual(settledFrame(inboxMenu).minY, initialInbox.minY, accuracy: 1)
        tap(app, "settings.同步与数据")
        XCTAssertTrue(app.staticTexts["同步与数据"].waitForExistence(timeout: 4))
        let transferBack = find(app, "back")
        checkToolbarCircle(app, transferBack, name: "transfer-back")
        checkClearSettingsHeader(app, back: transferBack)
        layoutEvidence("b50-transfer-soft")
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label CONTAINS '收件箱'")).firstMatch.exists,
                       "Settings InlineSelect must never ghost into pushed Transfer page")
        XCTAssertTrue(find(app, "settings.加密导出当前凭证").exists)
        XCTAssertFalse(find(app, "settings.加密导出当前凭证").isEnabled)
        XCTAssertFalse(find(app, "settings.验证并导入凭证").isEnabled)
        let disabled = find(app, "settings.验证并导入凭证")
        for _ in 0..<3 where disabled.frame.maxY > app.frame.maxY - 40 {
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.75))
            start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -245)),
                        withVelocity: .slow, thenHoldForDuration: 0.2)
        }
        XCTAssertGreaterThan(find(app, "settings.加密导出当前凭证").frame.minY, transferBack.frame.maxY)
        XCTAssertLessThanOrEqual(disabled.frame.maxY, app.frame.maxY - 40)
        XCTAssertFalse(inboxMenu.exists)
        let exportButton = find(app, "settings.加密导出当前凭证")
        print("D50 DISABLED export=\(exportButton.frame) verify=\(disabled.frame)")
        layoutEvidence("b50-transfer-disabled")
        tap(app, "back")
        tap(app, "back")
    }

    @MainActor private func checkClearSettingsHeader(_ app: XCUIApplication, back: XCUIElement) {
        // The right side of these two navigation bars has no actions. Look for the
        // blue menu glyphs themselves, even if an escaped layer has no AX node.
        let pixels = Pixels(app)
        let end = min(pixels.height, Int(back.frame.midY + 22))
        var accentPixels = 0
        for y in 0..<end {
            for x in (pixels.width * 2 / 3)..<pixels.width {
                let c = pixels.rgb(CGFloat(x), CGFloat(y))
                if c[2] - max(c[0], c[1]) > 55 { accentPixels += 1 }
            }
        }
        print("D50 HEADER accentPixels=\(accentPixels)")
        XCTAssertEqual(accentPixels, 0, "Blue default-scope control escaped into the status or title bar")
    }

    @MainActor func testAuthorizedService50() {
        let app = XCUIApplication()
        app.launchArguments = ["-ChaoXiScreens", "-TestStorage", UUID().uuidString,
                               "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN",
                               "-ServiceFixture", "-ShowServiceTest", "-AuthorizedPlan", "-CompactFixture",
                               "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityM"]
        app.launch()
        let auth = find(app, "studio.authorization")
        XCTAssertEqual(auth.label, "已授权")
        let account = find(app, "studio.account")
        let frame = settledFrame(account)
        XCTAssertTrue(account.label.contains("@example.invalid"))
        XCTAssertGreaterThan(frame.height, 24)
        XCTAssertGreaterThanOrEqual(frame.minX, (app.frame.width - 320) / 2 + 12)
        XCTAssertLessThanOrEqual(frame.maxX, (app.frame.width + 320) / 2 - 12)
        XCTAssertTrue(find(app, "studio.probe").isHittable)
        XCTAssertFalse(app.buttons["settings"].exists)
        print("D50 SERVICE authorized=\(auth.frame) account=\(frame)")
        layoutEvidence("b50-service-authorized-320")
    }

    @MainActor func testMixedLedgerJump49() {
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", "-ChaoXiScreens",
                               "-TestStorage", UUID().uuidString, "-Scene49", "assistant-mixed"]
        app.launch()
        let summary = find(app, "studio.summary")
        let submit = find(app, "studio.accept")
        let review = find(app, "studio.review.资金")
        XCTAssertTrue(summary.label.contains("2 / 2"))
        XCTAssertFalse(submit.isEnabled)
        let summaryFrame = summary.frame
        tap(app, "studio.jump")
        XCTAssertTrue(review.wait(for: \.isHittable, toEqual: true, timeout: 4))
        XCTAssertEqual(summary.frame.midY, summaryFrame.midY, accuracy: 1)
        layoutEvidence("mixed-review")
        review.tap()
        XCTAssertTrue(submit.wait(for: \.isEnabled, toEqual: true, timeout: 3))
        XCTAssertFalse(app.buttons["studio.jump"].exists)
    }

    @MainActor func testLedgerTail49() {
        for narrow in [false,true] {
            let app = XCUIApplication()
            app.launchArguments = ["-AppleLanguages","(zh-Hans)","-AppleLocale","zh_CN","-ChaoXiScreens",
                                   "-TestStorage",UUID().uuidString,"-Scene49","assistant"] + (narrow ? ["-CompactFixture"] : [])
            app.launch()
            let submit = find(app,"studio.accept")
            let cancel = find(app,"studio.cancel")
            XCTAssertTrue(find(app,"studio.direction").label.contains("利息支出"))
            XCTAssertTrue(find(app,"studio.signed.amount").label.contains("−"))
            XCTAssertFalse(submit.isEnabled)
            let toggle = find(app,"studio.review.资金")
            for _ in 0..<5 where !toggle.isHittable || !cancel.isHittable {
                app.swipeUp()
            }
            print("D49 \(toggle.frame) \(submit.frame) \(cancel.frame)")
            XCTAssertEqual(app.state, .runningForeground)
            XCTAssertFalse(app.keyboards.firstMatch.exists, "Reviewing an existing draft must not focus the composer")
            layoutEvidence(narrow ? "ledger-320" : "ledger")
            XCTAssertTrue(toggle.isHittable)
            XCTAssertLessThanOrEqual(toggle.frame.maxY, submit.frame.minY + 2)
            if narrow {
                XCTAssertLessThanOrEqual(submit.frame.maxY,cancel.frame.minY + 1)
            } else {
                XCTAssertLessThanOrEqual(submit.frame.maxX,cancel.frame.minX + 1)
            }
            XCTAssertGreaterThanOrEqual(toggle.frame.height, 43.9)
            toggle.tap()
            XCTAssertTrue(submit.wait(for: \.isEnabled, toEqual: true, timeout: 3))
            XCTAssertFalse(app.keyboards.firstMatch.exists)
            layoutEvidence(narrow ? "ledger-320-reviewed" : "ledger-reviewed")
            app.terminate()
        }
    }
    @MainActor private func find(
        _ app: XCUIApplication, _ id: String, file: StaticString = #filePath, line: UInt = #line
    ) -> XCUIElement {
        // The system back item is localized and may be named after the preceding page.
        let control = id == "back"
            ? app.navigationBars.firstMatch.buttons.element(boundBy: 0)
            : app.descendants(matching: .any).matching(identifier: id).firstMatch
        if !control.exists && !control.waitForExistence(timeout: 5) {
            capture("missing-" + id)
            let tree = XCTAttachment(string: app.debugDescription)
            tree.name = "tree-" + id
            tree.lifetime = .keepAlways
            add(tree)
            XCTFail("Control missing: \(id)", file: file, line: line)
        }
        if id == "back", control.exists {
            XCTAssertLessThan(control.frame.midX, app.frame.width / 3, "Expected the leading system back item", file: file, line: line)
        }
        return control
    }
    @MainActor private func tap(
        _ app: XCUIApplication, _ id: String, file: StaticString = #filePath, line: UInt = #line
    ) {
        let control = find(app, id, file: file, line: line)
        var scrolled = false
        if id.hasPrefix("settings.") || id.hasPrefix("switch.") || id.hasPrefix("appearance.")
            || id.hasPrefix("theme.") || id == "settings" || id.hasPrefix("studio.review.") || id == "studio.accept" {
            for _ in 0..<6 where !control.isHittable {
                scrolled = true
                if id == "settings" || control.frame.midY < 85 { app.swipeDown() } else { app.swipeUp() }
            }
        }
        if !control.isHittable {
            let frame = control.frame
            if frame.midY > app.frame.maxY * 0.75 {
                scrolled = true
                app.swipeUp()
            } else if frame.midY < 0 {
                scrolled = true
                app.swipeDown()
            } else {
                Thread.sleep(forTimeInterval: 0.25)
            }
        }
        if !control.isHittable {
            capture("covered-" + id)
            XCTFail("Covered: " + id, file: file, line: line)
            return
        }
        if scrolled { _ = settledFrame(control, file: file, line: line) }
        print("CONTROL \(id) \(control.frame)")
        control.tap()
        if deferQueries53 && id != "tab.tasks" { Thread.sleep(forTimeInterval: 3) }
        let isNavRow = id.hasPrefix("folder.project.") || id.hasPrefix("folder.area.")
            || (id.hasPrefix("settings.") && id != "settings.导入电脑文件")
        if isNavRow && !control.waitForNonExistence(timeout: 2)
            && control.exists && !control.frame.isEmpty && control.isHittable {
            control.tap()
        }
        if ["editor.cancel", "group.cancel"].contains(id) {
            let discard = app.alerts.buttons["放弃修改"]
            if discard.waitForExistence(timeout: 1) { discard.tap() }
        }
    }
    // AX can publish an element as soon as its insertion transition begins.
    // Geometry must come from one settled layout, including a full spring cycle
    // and successive stable snapshots. Keep every layout assertion independent.
    @MainActor private func settledFrame(
        _ control: XCUIElement, file: StaticString = #filePath, line: UInt = #line
    ) -> CGRect {
        // Resolving the first AX snapshot can itself take seconds on a busy simulator.
        // Start the stability window with actual geometry, still requiring three
        // consecutive nonempty frames and the same tolerance on all four edges.
        Thread.sleep(forTimeInterval: 0.17)
        let started = ProcessInfo.processInfo.systemUptime
        var previous = control.frame
        let baseline = ProcessInfo.processInfo.systemUptime
        let deadline = baseline + 5
        var stable = 0
        var samples = 1
        repeat {
            Thread.sleep(forTimeInterval: 0.17)
            let frame = control.frame
            samples += 1
            if !previous.isEmpty && !frame.isEmpty &&
                abs(frame.minX - previous.minX) < 0.15 && abs(frame.minY - previous.minY) < 0.15 &&
                abs(frame.maxX - previous.maxX) < 0.15 && abs(frame.maxY - previous.maxY) < 0.15 {
                stable += 1
                if stable == 2 { return frame }
            } else {
                stable = 0
            }
            previous = frame
        } while samples < 3 || ProcessInfo.processInfo.systemUptime < deadline
        metrics52("SETTLE", CGFloat(samples), CGFloat(stable), previous.minX, previous.minY,
                  previous.width, previous.height, CGFloat(ProcessInfo.processInfo.systemUptime - baseline))
        XCTFail("Geometry did not settle for \(control.identifier) at \(previous) in \(samples) samples, initial AX lookup \(baseline - started)s", file: file, line: line)
        return previous
    }
    @MainActor private func outside(_ app: XCUIApplication) {
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.08, dy: 0.19)).tap()
    }
    @MainActor private func dismissCard(
        _ app: XCUIApplication, belowNavigation: Bool = false, file: StaticString = #filePath, line: UInt = #line
    ) {
        let card = find(app, "task.card", file: file, line: line)
        // task.card wraps the whole inline card including any new-task header.
        // Wait for its frame to settle, then tap the empty backdrop above it
        // well away from the screen-edge back gesture zone.
        let frame = settledFrame(card, file: file, line: line)
        let bounds = app.frame
        let point = app.coordinate(withNormalizedOffset: .zero)
        let x = bounds.width * 0.42
        let top = frame.minY - bounds.minY
        let bar = app.navigationBars.firstMatch
        let hasBar = bar.exists
        let barEnd = hasBar ? max(48, bar.frame.maxY - bounds.minY) : 48
        // A focused title or note can extend its selection affordances
        // above the card. Hit the middle of the measured backdrop just once.
        let y = (barEnd + top) / 2
        if belowNavigation {
            metrics52("CARD", barEnd, y, frame.minY, frame.height)
            XCTAssertTrue(hasBar, file: file, line: line)
            XCTAssertGreaterThan(y - barEnd, 22, file: file, line: line)
            XCTAssertGreaterThan(top - y, 22, file: file, line: line)
            metrics52("ENTRY", CGFloat(app.keyboards.count), CGFloat(app.alerts.count),
                      card.isHittable ? 1 : 0, CGFloat(app.descendants(matching: .menu).count))
        } else {
            metrics52("BACKDROP", CGFloat(line), barEnd, y, top, frame.height)
        }
        guard y > barEnd && y < top else {
            return XCTFail("No exposed backdrop above the editor", file: file, line: line)
        }
        let began = ProcessInfo.processInfo.systemUptime
        point.withOffset(CGVector(dx: x, dy: y)).tap()
        let tapped = ProcessInfo.processInfo.systemUptime
        let closed = card.waitForNonExistence(timeout: 8)
        let elapsed = ProcessInfo.processInfo.systemUptime - tapped
        let present = card.exists
        if belowNavigation {
            metrics52("EXIT", CGFloat(tapped - began), CGFloat(elapsed), closed ? 1 : 0,
                      present ? 1 : 0, CGFloat(app.keyboards.count), CGFloat(app.alerts.count))
        } else {
            metrics52("CLOSE", CGFloat(line), CGFloat(elapsed), closed ? 1 : 0, present ? 1 : 0)
        }
        if !closed || present {
            let field = app.descendants(matching: .any).matching(identifier: "task.title").firstMatch
            metrics52("PRESENT", card.isHittable ? 1 : 0, field.exists ? 1 : 0,
                      field.isHittable ? 1 : 0, app.buttons["undo"].exists ? 1 : 0,
                      CGFloat(app.keyboards.count), CGFloat(app.alerts.count))
        }
        XCTAssertTrue(closed, file: file, line: line)
        XCTAssertFalse(present, file: file, line: line)
    }
    @MainActor private func verifyTodayTools(_ app: XCUIApplication, owner: String) {
        let card = find(app, "task.card")
        let controls = ["task.time", "task.owner", "task.tags", "task.checks", "task.deadline"]
        var previous = card.frame.minX
        let center = find(app, "task.time").frame.midY
        for id in controls {
            let button = find(app, id)
            XCTAssertTrue(button.isHittable && card.frame.contains(button.frame))
            XCTAssertEqual(button.frame.midY, center, accuracy: 1)
            XCTAssertGreaterThanOrEqual(button.frame.minX, previous - 1)
            XCTAssertGreaterThanOrEqual(button.frame.width, 44)
            previous = button.frame.maxX
        }
        XCTAssertFalse(app.descendants(matching: .any)["task.location"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["task.save"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["task.keyboard"].exists)
        XCTAssertEqual(find(app, "task.owner").frame.minX, find(app, "task.deadline").frame.minX - 132, accuracy: 2)
        XCTAssertEqual(find(app, "task.owner").value as? String, owner)
    }
    @MainActor func testUpdateCheckWithoutPairing() {
        let app = boot()
        tap(app, "settings")
        let check = find(app, "updates.check")
        for _ in 0..<6 where !check.isHittable { app.swipeUp() }
        XCTAssertTrue(check.isHittable)
        check.tap()
        XCTAssertTrue(app.staticTexts["请先在「同步与数据」配对并启用 NAS。"].waitForExistence(timeout: 4))
        capture("updates-unpaired")
    }
    @MainActor func testNASSettingsAndOptionalOfflineFiles() {
        let app = boot()
        @MainActor func reach(_ id: String) {
            let control = find(app, id)
            for _ in 0..<6 where !control.isHittable { app.swipeUp() }
            tap(app, id)
        }
        reach("settings")
        XCTAssertFalse(app.buttons["settings.advanced"].exists)
        reach("settings.同步与数据")
        XCTAssertTrue(find(app, "link.address").exists)
        let addressField = find(app, "link.address")
        XCTAssertTrue(((addressField.value as? String) ?? "").isEmpty || addressField.value as? String == addressField.placeholderValue)
        XCTAssertTrue(find(app, "link.test").isEnabled)
        reach("link.enable")
        XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 3))
        XCTAssertTrue(app.alerts.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "示例资料")).firstMatch.exists)
        app.alerts.buttons["知道了"].tap()
        XCTAssertTrue(find(app, "link.feedback").exists)
        for id in ["sync.user", "sync.address", "sync.send", "sync.configure", "sync.read"] {
            XCTAssertFalse(app.descendants(matching: .any)[id].exists)
        }
        XCTAssertFalse(app.descendants(matching: .any)["settings.导入电脑文件"].exists)
        reach("sync.files")
        XCTAssertTrue(find(app, "settings.导入电脑文件").exists)
    }

    @MainActor func testAppearanceSelectionAndRelaunch() {
        for args in [[], ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXL"]] {
            let app = boot(extraArguments: args)
            @MainActor func openSettings() {
                let link = find(app, "settings")
                for _ in 0..<4 where !link.isHittable { app.swipeUp() }
                tap(app, "settings")
            }
            openSettings()
            let picker = find(app, "settings.外观与主题")
            XCTAssertTrue((picker.value as? String)?.contains("晨雾玻璃") == true)
            tap(app, "settings.外观与主题")
            for id in ["soft_monolith", "air_glass", "soft_monolith"] {
                let option = find(app, "theme." + id)
                let before = settledFrame(option)
                XCTAssertGreaterThanOrEqual(before.height, 44)
                XCTAssertLessThanOrEqual(before.maxX, app.frame.maxX)
                tap(app, "theme." + id)
                XCTAssertTrue(option.isSelected)
                XCTAssertTrue(option.isHittable)
                capture("theme-" + id)
            }
            for i in [2,0,1] {
                tap(app, "appearance.mode.\(i)")
                XCTAssertTrue(find(app,"appearance.mode.\(i)").isSelected)
            }
            tap(app,"back")
            XCTAssertTrue((find(app, "settings.外观与主题").value as? String)?.contains("柔雾静奢") == true)
            tap(app, "back")
            for id in ["tab.tasks", "tab.journal", "tab.today"] {
                tap(app, id)
                XCTAssertTrue(find(app, "add").isHittable)
                capture("monolith-dark-" + id)
            }
            app.terminate()
            app.launch()
            _ = find(app, "tab.today")
            openSettings()
            XCTAssertTrue((find(app, "settings.外观与主题").value as? String)?.contains("深色") == true)
            tap(app, "settings.文字与布局")
            XCTAssertTrue(find(app, "theme.soft_monolith").isSelected)
            XCTAssertTrue(find(app, "appearance.mode.1").isSelected)
            tap(app, "theme.air_glass")
            tap(app, "appearance.mode.0")
            app.terminate()
        }
    }

    @MainActor func testTodayOwnerFits() {
        let app = boot()
        verifyChat(app)
        tap(app, "today.all")
        tap(app, "add")
        _ = find(app, "task.title")
        tap(app, "task.owner")
        tap(app, "owner.project.project-0")
        let section = app.buttons["资料准备"]
        XCTAssertTrue(section.waitForExistence(timeout: 5))
        section.tap()
        capture("today-owner")
        verifyTodayTools(app, owner: "产品发布 · 资料准备")
        tap(app, "task.cancel")
        app.alerts.buttons["放弃修改"].tap()
    }
    private func pageMargin(_ width: CGFloat) -> CGFloat {
        width >= 430 ? 20 : width >= 390 ? 18 : width > 360 ? 16 : 12
    }
    @MainActor private func verifyPageEdges(_ frame: CGRect, in app: XCUIApplication, root: Bool = false) {
        let expected: CGFloat = root && app.frame.width > 360 ? 20 : pageMargin(app.frame.width)
        XCTAssertEqual(frame.minX - app.frame.minX, expected, accuracy: 2)
        XCTAssertEqual(app.frame.maxX - frame.maxX, expected, accuracy: 2)
    }
    @MainActor private func homeHeading(_ app: XCUIApplication, _ title: String) -> XCUIElement {
        let headings = app.staticTexts.matching(identifier: "home.title")
        let heading = headings.matching(NSPredicate(format: "label == %@", title)).firstMatch
        XCTAssertTrue(heading.waitForExistence(timeout: 5), "缺少根页标题 " + title)
        XCTAssertEqual(headings.count, 1, title)
        XCTAssertFalse(app.navigationBars.staticTexts[title].exists, "重复的系统标题 " + title)
        return heading
    }
    @MainActor private func verifyHomeHeading(_ app: XCUIApplication, title: String, large: Bool) {
        let heading = homeHeading(app, title)
        let hint = find(app, "home.subtitle")
        XCTAssertEqual(heading.label, title)
        let expectedHint = title == "投资手记" ? "人民币" : title == "待办" ? "今日已完成" : "周"
        XCTAssertTrue(hint.label.contains(expectedHint))
        let mark = find(app,"settings")
        print("HEADER \(title) \(heading.frame) \(hint.frame) \(mark.frame)")
        XCTAssertGreaterThanOrEqual(heading.frame.minX, app.frame.minX + 10)
        XCTAssertEqual(hint.frame.minX, heading.frame.minX, accuracy: 6)
        XCTAssertGreaterThanOrEqual(hint.frame.midY, heading.frame.maxY - 2)
        XCTAssertLessThanOrEqual(max(heading.frame.maxX, hint.frame.maxX), app.frame.maxX - 10)
        let firstID = title == "今天" ? "today.period" : title == "待办" ? "tasks.progress.title" : "period.title"
        let first = find(app, firstID)
        if let page = headerPages.first(where: { $0.title == title }) {
            checkRootInk(app, heading: heading, edge: find(app, page.hero).frame.minX)
        }
        XCTAssertEqual(first.frame.minX - app.frame.minX, (app.frame.width <= 360 ? 12 : 20) + 16, accuracy: 3)
        XCTAssertGreaterThanOrEqual(first.frame.minY, hint.frame.maxY - 2)
        XCTAssertLessThanOrEqual(first.frame.minY - hint.frame.maxY, 64)
        XCTAssertFalse(first.frame.intersects(mark.frame))
        capture("home-" + title + (large ? "-large" : "-normal"), delay: 0.1)
    }
    @MainActor func testHomeShortcutsClearFixedDock() {
        for arguments in [[], ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXL"]] {
            let app = boot(extraArguments: arguments)
            XCTAssertFalse(app.buttons["home.sync"].exists)
            verifyHomeHeading(app, title: "今天", large: !arguments.isEmpty)
            let add = find(app, "add")
            let dock = add.frame
            XCTAssertFalse(app.buttons["source"].exists)
            let settings = find(app, "settings")
            XCTAssertTrue(settings.isHittable)
            XCTAssertGreaterThanOrEqual(settings.frame.width, 44)
            XCTAssertGreaterThanOrEqual(settings.frame.height, 44)
            XCTAssertEqual(add.frame, dock)
            for id in ["tab.tasks", "tab.journal", "tab.today"] {
                tap(app, id)
                if id == "tab.tasks" { verifyHomeHeading(app, title: "待办", large: !arguments.isEmpty) }
                if id == "tab.journal" { verifyHomeHeading(app, title: "投资手记", large: !arguments.isEmpty) }
                XCTAssertTrue(find(app, "settings").isHittable)
                XCTAssertTrue(add.isHittable)
                XCTAssertEqual(add.frame, dock)
            }
            app.terminate()
        }
    }
    @MainActor func testMobileSyncReceipts() {
        let app = boot(extraArguments: ["-TestHomeSync"])
        tap(app, "home.sync")
        XCTAssertTrue(app.staticTexts["同步与数据"].waitForExistence(timeout: 4))
        for text in ["本机 · iPhone", "电脑 · 家庭", "电脑 · 工作", "离线 · 未确认"] {
            XCTAssertTrue(app.staticTexts[text].waitForExistence(timeout: 4), text)
        }
        capture("mobile-sync-receipts", delay: 0.1)
    }

    @MainActor func testHomeSyncStatusAndReturnToEachTab() {
        for size in [[], ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXL"]] {
            let app = boot(extraArguments: ["-TestHomeSync"] + size)
            for (tab, title) in [("tab.today", "今天"), ("tab.tasks", "待办"), ("tab.journal", "投资手记")] {
                if tab != "tab.today" { tap(app, tab) }
                let sync = find(app, "home.sync")
                let subtitle = find(app, "home.subtitle")
                XCTAssertTrue(sync.isHittable)
                XCTAssertTrue(sync.label.contains("已同步 09:00"))
                XCTAssertGreaterThanOrEqual(sync.frame.height, 43)
                let width = app.frame.width
                XCTAssertLessThanOrEqual(sync.frame.maxX, app.frame.maxX - 10)
                XCTAssertFalse(sync.frame.intersects(find(app,"settings").frame))
                if sync.frame.minX < subtitle.frame.maxX {
                    XCTAssertTrue(!size.isEmpty || width < 390)
                    XCTAssertGreaterThan(sync.frame.midY, subtitle.frame.maxY)
                } else {
                    XCTAssertEqual(sync.frame.midY, subtitle.frame.midY, accuracy: 2)
                }
                let route = tab.replacingOccurrences(of: "tab.", with: "")
                layoutEvidence("sync-" + route + (size.isEmpty ? "-normal" : "-large"))
                tap(app, "home.sync")
                XCTAssertTrue(app.staticTexts["同步与数据"].waitForExistence(timeout: 3))
                tap(app, "back")
                XCTAssertEqual(homeHeading(app, title).label, title)
                XCTAssertTrue(find(app, "home.sync").isHittable)
            }
            app.terminate()
        }
    }
    @MainActor func testTodayAndQuickEntry() {
        let app = boot()
        capture("01-home")
        verifyChat(app)
        tap(app, "today.all")
        tap(app, "add")
        let title = find(app, "task.title")
        capture("06-quick")
        XCTAssertTrue(title.frame.midY < app.frame.height * 0.48)
        verifyTodayTools(app, owner: "无归属")
        title.tap()
        title.typeText("PhoneDraft")
        dismissCard(app)
        let predicate = NSPredicate(format: "label CONTAINS %@", "PhoneDraft")
        let saved = app.buttons.matching(predicate).firstMatch
        XCTAssertTrue(saved.waitForExistence(timeout: 5))
        capture("saved")
        app.terminate()
        app.launch()
        XCTAssertTrue(saved.waitForExistence(timeout: 7))
        tap(app, "home.check.todo-0")
        tap(app, "undo")
        XCTAssertTrue(find(app, "home.task.todo-0").exists)
    }
    @MainActor private func verifyDockPlacement(_ app: XCUIApplication, selected: String?, left: Bool = false) {
        let add = find(app, "add")
        let plus = add.frame
        let gap = app.frame.maxY - plus.maxY
        XCTAssertTrue(add.isHittable)
        let expectedOrb: CGFloat = app.frame.width > 360 ? 54 : 48
        XCTAssertEqual(plus.width, expectedOrb, accuracy: 1)
        XCTAssertEqual(plus.height, expectedOrb, accuracy: 1)
        XCTAssertEqual(left ? plus.minX - app.frame.minX : app.frame.maxX - plus.maxX,
                       app.frame.width <= 360 ? 16 : 20, accuracy: 1)
        XCTAssertGreaterThanOrEqual(gap, 11)
        XCTAssertLessThanOrEqual(gap, 42)
        let ai = find(app,"assistant.open")
        XCTAssertEqual(ai.frame.size,plus.size)
        XCTAssertEqual(ai.frame.midY,plus.midY,accuracy: 1)
        XCTAssertEqual(left ? ai.frame.minX - plus.maxX : plus.minX - ai.frame.maxX,8,accuracy: 1)
        XCTAssertTrue(ai.isHittable)
        let ids = ["tab.today", "tab.tasks", "tab.journal"]
        guard let selected else {
            for id in ids {
                XCTAssertFalse(app.descendants(matching: .any).matching(identifier: id).firstMatch.exists)
            }
            return
        }

        var previous: CGRect?
        for id in ids {
            let tab = find(app, id)
            let rect = tab.frame
            XCTAssertTrue(tab.isHittable)
            XCTAssertEqual(tab.isSelected, id == selected, "Tab \(id), expected selection \(selected)")
            XCTAssertGreaterThanOrEqual(rect.width, 44)
            XCTAssertGreaterThanOrEqual(rect.height, 44)
            XCTAssertEqual(rect.midY, plus.midY, accuracy: 5)
            XCTAssertTrue(left ? rect.minX >= ai.frame.maxX : rect.maxX <= ai.frame.minX)
            if let previous { XCTAssertLessThan(previous.midX, rect.midX) }
            previous = rect
        }
    }

    @MainActor func testFloatingNavigationAndDetailAdd() {
        let app = boot()
        verifyDockPlacement(app, selected: "tab.today")
        tap(app, "tab.tasks")
        verifyDockPlacement(app, selected: "tab.tasks")
        tap(app, "list.today")
        _ = find(app, "back")
        verifyDockPlacement(app, selected: nil)
        tap(app, "back")
        verifyDockPlacement(app, selected: "tab.tasks")
        tap(app, "tab.journal")
        verifyDockPlacement(app, selected: "tab.journal")
        capture("glass-over-investments")
        tap(app, "stock.stock-0")
        _ = find(app, "section.reviews")
        verifyDockPlacement(app, selected: nil)
        tap(app, "back")
        verifyDockPlacement(app, selected: "tab.journal")
        tap(app, "tab.today")
        verifyDockPlacement(app, selected: "tab.today")
    }

    @MainActor private func openTrade(_ app: XCUIApplication) {
        find(app,"stock.stock-0").swipeRight()
        tap(app,"swipe.trade")
    }
    @MainActor private func verifyChat(_ app: XCUIApplication) {
        let before = find(app, "add").frame
        tap(app, "assistant.open")
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout:4))
        XCTAssertTrue(find(app,"assistant.input").exists)
        XCTAssertTrue(find(app,"assistant.attach").isHittable)
        XCTAssertTrue(find(app,"assistant.mic").isHittable)
        XCTAssertTrue(find(app,"assistant.live").isHittable)
        XCTAssertFalse(app.otherElements["new.menu"].exists)
        tap(app,"assistant.close")
        XCTAssertEqual(find(app, "add").frame.midY, before.midY, accuracy:1)
    }

    @MainActor func testChatAnchorAndDismissal() {
        let app = boot()
        tap(app, "tab.tasks")
        verifyChat(app)
        tap(app, "tab.journal")
        verifyChat(app)
        tap(app, "tab.today")
        tap(app, "settings")
        tap(app, "settings.文字与布局")
        tap(app, "appearance.hand.1")
        XCTAssertTrue(find(app, "appearance.hand.1").isSelected)
        tap(app, "back")
        tap(app, "back")
        tap(app, "tab.tasks")
        verifyDockPlacement(app, selected: "tab.tasks", left: true)
        verifyChat(app)
    }

    @MainActor func testEveningAndLogbook() {
        let app = boot()
        XCTAssertFalse(app.descendants(matching: .any).matching(identifier: "today.evening").firstMatch.exists)
        let task = find(app, "home.task.todo-0")
        // Keep the whole gesture inside the settled row and away from the
        // edge recognizer, the completion button and the floating dock.
        let row = settledFrame(task)
        XCTAssertTrue(task.isHittable)
        XCTAssertGreaterThan(row.width * 0.56, 52)
        XCTAssertLessThan(row.midY, find(app, "tab.today").frame.minY)
        let start = task.coordinate(withNormalizedOffset: CGVector(dx: 0.20, dy: 0.5))
        let end = task.coordinate(withNormalizedOffset: CGVector(dx: 0.76, dy: 0.5))
        print("D49 SWIPE \(row)")
        start.press(forDuration: 0.04, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.06)
        tap(app, "schedule.evening")
        let evening = find(app, "today.evening")
        XCTAssertGreaterThan(find(app, "home.task.todo-0").frame.midY, evening.frame.maxY)
        layoutEvidence("today-evening")
        tap(app, "today.all")
        XCTAssertFalse(app.buttons["pending"].exists)
        let fullTask = find(app, "task.todo-0")
        XCTAssertGreaterThan(fullTask.frame.midY, find(app, "today.evening").frame.maxY)
        tap(app, "check.todo-0")
        _ = find(app, "undo")
        XCTAssertTrue(fullTask.waitForNonExistence(timeout: 3))
        XCTAssertFalse(app.descendants(matching: .any).matching(identifier: "today.evening").firstMatch.exists)
        tap(app, "back")
        tap(app, "list.logbook")
        let logged = find(app, "task.todo-0").frame
        tap(app, "task.todo-0")
        _ = find(app, "task.card")
        dismissCard(app)
        XCTAssertEqual(find(app, "task.todo-0").frame.midY, logged.midY, accuracy: 2)
        _ = settledFrame(find(app, "check.todo-0"))
        tap(app, "check.todo-0")
        tap(app, "back")
        tap(app, "list.today")
        XCTAssertGreaterThan(find(app, "task.todo-0").frame.midY, find(app, "today.evening").frame.maxY)
    }

    @MainActor private func verifyInlineTitle(_ app: XCUIApplication) {
        let card = settledFrame(find(app, "task.card"))
        let title = find(app, "task.title").frame
        let check = find(app, "task.check").frame
        XCTAssertFalse(app.descendants(matching: .any)["task.cancel"].exists)
        XCTAssertFalse(app.staticTexts["编辑待办"].exists)
        // Existing cards have 14 pt of top padding and a 1 pt title inset.
        XCTAssertEqual(title.minY - card.minY, 15.5, accuracy: 0.5)
        XCTAssertEqual(title.minX - card.minX, 44, accuracy: 1)
        XCTAssertEqual(check.minY, title.minY, accuracy: 4)
        XCTAssertGreaterThanOrEqual(check.width, 43.9)
        XCTAssertGreaterThanOrEqual(check.height, 43.9)
        XCTAssertLessThanOrEqual(check.maxX, title.minX + 0.5)
        XCTAssertEqual(card.maxX - title.maxX, 16, accuracy: 1)
        XCTAssertGreaterThanOrEqual(find(app, "task.notes").frame.minY, title.maxY - 1)
    }

    @MainActor func testInlineSwitchAndInbox() {
        let app = boot()
        tap(app, "today.all")
        for id in ["task.todo-2", "task.todo-0"] {
            let before = find(app, id).frame
            tap(app, id)
            verifyInlineTitle(app)
            capture("inline-" + id)
            dismissCard(app)
            XCTAssertEqual(find(app, id).frame.midY, before.midY, accuracy: 2)
        }
        tap(app, "back")
        tap(app, "tab.tasks")
        tap(app, "list.inbox")
        tap(app, "task.todo-5")
        verifyInlineTitle(app)
        let title = find(app, "task.title")
        // The former close target now belongs to the text field.
        title.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        title.typeText("InboxEdit")
        dismissCard(app)
        tap(app, "task.todo-5")
        XCTAssertTrue((find(app, "task.title").value as? String)?.contains("InboxEdit") == true)
        dismissCard(app)
        _ = find(app, "task.todo-5")
        verifyChat(app)
        let inboxFrame = settledFrame(find(app, "task.todo-5"))
        tap(app, "add")
        XCTAssertTrue(app.staticTexts["新建待办"].waitForExistence(timeout: 3))
        let card = find(app, "task.card")
        tap(app, "task.cancel")
        // List hit testing resumes in the card's animation completion, not on touch up.
        XCTAssertTrue(card.waitForNonExistence(timeout: 3))
        let restored = find(app, "task.todo-5")
        let restoredFrame = settledFrame(restored)
        print("D50 INBOX_RETURN before=\(inboxFrame) restored=\(restoredFrame)")
        XCTAssertEqual(restoredFrame.minY, inboxFrame.minY, accuracy: 1)
        XCTAssertEqual(restoredFrame.height, inboxFrame.height, accuracy: 1)
        XCTAssertTrue(restored.isHittable)
    }

    @MainActor func testDismissCardToOriginalRow() {
        let app = boot()
        tap(app, "today.all")
        let label = find(app, "task.group.day").frame
        let bar = find(app, "back").frame
        XCTAssertGreaterThanOrEqual(label.minY - bar.maxY, 15)
        let before = find(app, "task.todo-0").frame
        tap(app, "task.todo-0")
        let card = find(app, "task.card")
        verifyPageEdges(card.frame, in: app)
        XCTAssertGreaterThanOrEqual(card.frame.minY - label.maxY, 9)
        XCTAssertEqual(card.frame.minY, before.minY, accuracy: 2)
        if app.frame.width == 430 && app.frame.height == 932 {
            XCTAssertEqual(card.frame.minY - app.frame.minY, 153, accuracy: 3)
        }
        capture("today-first-card-below-group")
        dismissCard(app)
        let restored = find(app, "task.todo-0")
        XCTAssertFalse(card.exists)
        XCTAssertEqual(restored.frame.midY, before.midY, accuracy: 2)
        tap(app, "task.todo-0")
        tap(app, "task.time")
        tap(app, "schedule.evening")
        XCTAssertTrue(app.buttons["schedule.evening"].waitForNonExistence(timeout: 3))
        XCTAssertEqual(find(app, "task.time").value as? String, "今晚")
        dismissCard(app)
        XCTAssertGreaterThan(find(app, "task.todo-0").frame.midY, find(app, "today.evening").frame.maxY)
    }

    @MainActor private func verifyChecklistIndent(_ app: XCUIApplication, field: XCUIElement) {
        let id = String(field.identifier.dropFirst("checklist.".count))
        let title = find(app, "task.title").frame
        let toggle = find(app, "check.toggle." + id).frame
        let handle = find(app, "check.handle." + id).frame
        XCTAssertEqual(field.frame.minX - title.minX, 29, accuracy: 1)
        XCTAssertEqual(toggle.midX - 7, title.minX, accuracy: 1)
        XCTAssertEqual(toggle.width, 44, accuracy: 1)
        XCTAssertEqual(toggle.height, 44, accuracy: 1)
        XCTAssertLessThanOrEqual(toggle.maxX, field.frame.minX + 1)
        XCTAssertLessThanOrEqual(field.frame.maxX, handle.minX + 1)
    }

    @MainActor func testAreaCardStartsBelowGroupAndSavesOnDismissal() {
        let app = boot()
        tap(app, "tab.tasks")
        tap(app, "folder.area.area-1")
        let notes = find(app, "folder.notes").frame
        let heading = find(app, "task.group.none")
        let headingY = heading.frame.maxY
        XCTAssertGreaterThan(headingY, notes.maxY)
        XCTAssertFalse(app.buttons["tab.tasks"].exists)
        verifyChat(app)
        tap(app, "add")
        let card = find(app, "task.card")
        verifyPageEdges(card.frame, in: app)
        XCTAssertGreaterThanOrEqual(card.frame.minY, headingY + 9)
        XCTAssertLessThanOrEqual(card.frame.minY, headingY + 14)
        XCTAssertFalse(app.keyboards.firstMatch.exists)
        verifyTodayTools(app, owner: "工作室")
        capture("area-new-below-group")
        let title = find(app, "task.title")
        title.tap()
        title.typeText("AreaCard")
        tap(app, "task.checks")
        let fields = app.textFields.matching(NSPredicate(format: "identifier BEGINSWITH %@", "checklist."))
        XCTAssertTrue(fields.firstMatch.waitForExistence(timeout: 3))
        tap(app, "task.checks")
        XCTAssertEqual(fields.count, 1)
        fields.firstMatch.tap()
        fields.firstMatch.typeText("Review")
        verifyChecklistIndent(app, field: fields.firstMatch)
        tap(app, "task.checks")
        XCTAssertEqual(fields.count, 2)
        XCTAssertTrue(find(app, "task.checks").isHittable)
        tap(app, "task.time")
        tap(app, "schedule.today")
        XCTAssertTrue(app.buttons["schedule.today"].waitForNonExistence(timeout: 3))
        XCTAssertEqual(find(app, "task.time").value as? String, "今天")
        dismissCard(app)
        // The completion toggle also includes the title. Reopen with the edit button.
        let saved = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH %@ AND label CONTAINS %@", "task.", "AreaCard")
        ).firstMatch
        XCTAssertTrue(saved.waitForExistence(timeout: 4))
        XCTAssertGreaterThanOrEqual(saved.frame.midY, heading.frame.maxY)
        XCTAssertLessThan(saved.frame.minY - heading.frame.maxY, 20)
        saved.tap()
        XCTAssertTrue(fields.firstMatch.waitForExistence(timeout: 4))
        XCTAssertEqual(fields.count, 1)
        XCTAssertEqual(fields.firstMatch.value as? String, "Review")
        verifyChecklistIndent(app, field: fields.firstMatch)
        XCTAssertEqual(find(app, "task.time").value as? String, "今天")
        dismissCard(app)
    }

    @MainActor func testTaskMenusAndEditing() {
        let app = boot()
        tap(app, "tab.tasks")
        capture("02-directory")
        verifyChat(app)
        tap(app, "list.today")
        checkBrowseToolbar(app)
        swipeToSelect(find(app, "task.todo-0"))
        XCTAssertTrue(find(app, "selection.row.todo-0").isSelected)
        tap(app, "selection.done")
        checkBrowseToolbar(app)
        XCTAssertTrue(find(app, "filter").isHittable)
        capture("04-today")
        let groupEnd = find(app, "task.group.day").frame.maxY
        tap(app, "task.todo-0")
        verifyInlineTitle(app)
        XCTAssertGreaterThanOrEqual(find(app, "task.card").frame.minY, groupEnd + 9)
        capture("05-edit")
        for (id, name) in [("task.time", "22-time"), ("task.tags", "23-tags"), ("task.deadline", "24-deadline")] {
            tap(app, id)
            _ = find(app, "panel.close")
            capture(name)
            tap(app, "panel.close")
            XCTAssertTrue(find(app, "task.card").exists)
            XCTAssertTrue(find(app, id).isHittable)
        }
        tap(app, "selection.more")
        _ = find(app, "task.duplicate")
        capture("25-more")
        outside(app)
        dismissCard(app)
        tap(app, "back")
        tap(app, "folder.project.project-0")
        _ = find(app, "folder.menu")
        capture("13-project")
        tap(app, "folder.menu")
        XCTAssertFalse(app.buttons["调整任务和分组顺序"].exists)
        XCTAssertFalse(app.switches["在待办首页显示"].exists)
        capture("28-project-menu")
        tap(app, "panel.close")
        tap(app, "back")
        tap(app, "catalog.project")
        _ = find(app, "catalog.edit")
        capture("15-catalog")
    }
    @MainActor func testJournalSourceSetupDoesNotRequireTypingAnEndpoint() {
        let app = boot(extraArguments: ["-TestHomeSync"])
        tap(app, "tab.journal")
        XCTAssertEqual(find(app, "period.title").label, "本月持仓参考收益率")
        let setup = find(app, "portfolio.setup")
        if !setup.isHittable { app.swipeUp() }
        setup.tap()
        let enable = app.buttons["启用并刷新"]
        XCTAssertTrue(enable.waitForExistence(timeout: 5))
        XCTAssertTrue(enable.isEnabled)
        XCTAssertFalse(app.textFields["quotes.url"].exists)
        // Stop before any network access or credentials are requested.
        app.buttons["取消"].firstMatch.tap()
    }

    @MainActor func testJournalTablesAndImageFallbackAtLargeSize() {
        let app = boot(extraArguments: [
            "-JournalReadingFixture", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"
        ])
        tap(app, "tab.journal")
        tap(app, "stock.stock-0")
        let table = app.descendants(matching: .any).matching(identifier: "journal.table").firstMatch
        for _ in 0..<5 where !table.isHittable { app.swipeUp() }
        XCTAssertTrue(table.isHittable)
        table.swipeLeft()
        XCTAssertTrue(find(app, "section.articles").isHittable)
        XCTAssertTrue(table.isHittable)
        capture("investment-table-large")
        tap(app, "section.articles")
        tap(app, "record.article:reading")
        XCTAssertTrue(app.staticTexts["未连接同步服务，暂无法加载原图"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["暂无可用图片"].exists)
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "assets/")).firstMatch.exists)
        let last = app.staticTexts["正文末行"]
        let dockTop = find(app, "add").frame.minY
        for _ in 0..<15 where !last.isHittable || last.frame.maxY > dockTop { app.swipeUp() }
        XCTAssertTrue(last.isHittable)
        XCTAssertLessThanOrEqual(last.frame.maxY, find(app, "add").frame.minY)
        capture("investment-reader-large")
    }

    @MainActor private func checkReaderTitle(_ app: XCUIApplication, title: String, name: String) {
        let nativeTitle = app.navigationBars.staticTexts[title].firstMatch
        XCTAssertTrue(nativeTitle.waitForExistence(timeout: 5))
        let heading = settledFrame(nativeTitle)
        let back = find(app, "back").frame
        let counter = find(app, "reader.position").frame
        print("D50 READER \(name) title=\(heading) back=\(back) page=\(counter)")
        XCTAssertGreaterThan(heading.width, 50)
        XCTAssertEqual(heading.midX, app.frame.midX, accuracy: 1)
        XCTAssertEqual(heading.midY, back.midY, accuracy: 5)
        XCTAssertGreaterThan(heading.minX, back.maxX)
        XCTAssertGreaterThan(counter.minY, back.maxY)
        XCTAssertFalse(app.buttons["settings"].exists)
    }

    @MainActor func testCompactDetailClearance50() {
        for page in ["company", "funds", "trade-detail"] {
            let app = XCUIApplication()
            app.launchArguments = [
                "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", "-ChaoXiScreens", "-TestStorage",
                UUID().uuidString, "-Scene49", page, "-CompactFixture",
                "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityM",
            ]
            app.launch()
            let dock = settledFrame(find(app, "add"))
            XCTAssertEqual(dock.width, 48, accuracy: 0.5)
            XCTAssertEqual(app.frame.maxY - dock.maxY, 21, accuracy: 0.5)
            let last: XCUIElement
            switch page {
            case "company": last = find(app, "company.plan")
            case "funds": last = find(app, "funds.lock")
            default:
                last = app.staticTexts["记录本次分批买入的数量与成本。"]
                XCTAssertTrue(last.waitForExistence(timeout: 5))
            }
            for _ in 0..<5 where !last.isHittable || last.frame.maxY > dock.minY - 14 {
                app.swipeUp()
            }
            let frame = settledFrame(last)
            let gap = dock.minY - frame.maxY
            print("D50 DETAIL_END \(page) last=\(frame) dock=\(dock) gap=\(gap)")
            layoutEvidence("b50-" + page + "-end-320")
            XCTAssertTrue(last.isHittable)
            XCTAssertGreaterThanOrEqual(frame.minY, find(app, "back").frame.maxY)
            XCTAssertEqual(find(app, "add").frame, dock)
            if page == "trade-detail" {
                // Text is inset by the card content padding plus its paragraph padding.
                XCTAssertGreaterThanOrEqual(gap, 16)
                XCTAssertLessThanOrEqual(gap, 40)
            } else {
                XCTAssertEqual(gap, 16, accuracy: 1)
            }
            if page == "company" { XCTAssertTrue(find(app, "plan.edit").isHittable) }
            app.terminate()
        }
    }

    @MainActor func testReaderTitle50() {
        let app = XCUIApplication()
        app.launchArguments = [
            "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", "-ChaoXiScreens", "-TestStorage",
            UUID().uuidString, "-Scene49", "trade-detail", "-CompactFixture",
            "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityM",
        ]
        app.launch()
        _ = find(app, "reader.position")
        checkReaderTitle(app, title: "交易详情", name: "single-320")
        XCTAssertEqual(find(app, "reader.position").label, "第 1 篇，共 1 篇")
        XCTAssertFalse(app.buttons["reader.previous"].exists)
        XCTAssertFalse(app.buttons["reader.next"].exists)
        tap(app, "back")
        tap(app, "stock.stock-0")
        tap(app, "section.reviews")
        tap(app, "record.entry:record-0")
        let next = find(app, "reader.next")
        let previous = find(app, "reader.previous")
        checkReaderTitle(app, title: "复盘详情", name: "series-320")
        XCTAssertGreaterThan(previous.frame.minX, app.navigationBars.staticTexts["复盘详情"].firstMatch.frame.maxX)
        XCTAssertTrue(next.isHittable)
        XCTAssertTrue(next.isEnabled)
        layoutEvidence("b50-reader-series-320")
        let first = find(app, "reader.position").label
        tap(app, "reader.next")
        XCTAssertTrue(previous.isEnabled)
        XCTAssertNotEqual(find(app, "reader.position").label, first)
        tap(app, "reader.previous")
        XCTAssertEqual(find(app, "reader.position").label, first)
    }

    @MainActor func testJournalAndReader() {
        let app = boot()
        tap(app, "tab.journal")
        _ = find(app, "stock.stock-0")
        capture("07-portfolio")
        verifyChat(app)
        tap(app, "stock.stock-0")
        _ = find(app, "section.reviews")
        capture("09-company")
        tap(app, "section.reviews")
        _ = find(app, "record.entry:record-0")
        capture("10-reviews")
        tap(app, "record.entry:record-0")
        _ = find(app, "reader.next")
        checkReaderTitle(app, title: "复盘详情", name: "series")
        capture("11-reader")
        tap(app, "reader.next")
        XCTAssertTrue(find(app, "reader.previous").isEnabled)
        tap(app, "reader.previous")
        tap(app, "back")
        tap(app, "section.trades")
        capture("36-trades")
        verifyChat(app)
        tap(app, "section.articles")
        capture("38-articles")
        tap(app, "back")
        tap(app, "stock.stock-2")
        capture("40-etf")
        tap(app, "section.index")
        _ = find(app, "index.trend")
        capture("47-etf-index")
    }
    @MainActor func testVoiceReleaseAndCancelWithoutMicrophone() {
        let app = boot()
        let plus = find(app, "add")
        let hold = plus.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        hold.press(forDuration: 0.55, thenDragTo: hold.withOffset(CGVector(dx: 0, dy: -82)),
                   withVelocity: .slow, thenHoldForDuration: 0.2)
        XCTAssertTrue(plus.isHittable)
        XCTAssertFalse(app.descendants(matching: .any)["assistant.input"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["task.title"].exists)
        plus.press(forDuration:0.55)
        let field = find(app,"assistant.input")
        XCTAssertTrue(app.staticTexts["听写未开启，可继续打字"].waitForExistence(timeout:3))
        tap(app,"assistant.live")
        XCTAssertTrue(find(app, "speech.retry").exists)
        XCTAssertFalse(field.exists)
        tap(app,"speech.text")
        XCTAssertTrue(field.waitForExistence(timeout:4))
        field.tap()
        field.typeText("draft")
        XCTAssertTrue(find(app,"assistant.send").isHittable)
        XCTAssertFalse(app.buttons["assistant.live"].exists)
        tap(app,"assistant.more")
        XCTAssertTrue(find(app,"assistant.live.more").isHittable)
        field.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.5)).tap()
        XCTAssertTrue(find(app,"assistant.mic").wait(for:\.isHittable,toEqual:true,timeout:4))
        tap(app,"assistant.mic")
        XCTAssertEqual(field.value as? String,"draft")
        XCTAssertTrue(find(app,"assistant.send").isHittable)
        tap(app,"assistant.close")
        openSavedChat(app)
        XCTAssertEqual(find(app,"assistant.input").value as? String,"draft")
        tap(app,"assistant.close")
        hold.press(forDuration: 0.6, thenDragTo: hold.withOffset(CGVector(dx: 0, dy: -92)),
                   withVelocity: .slow, thenHoldForDuration: 0.2)
        XCTAssertFalse(app.descendants(matching: .any)["assistant.input"].exists)
        openSavedChat(app)
        XCTAssertEqual(find(app,"assistant.input").value as? String,"draft")
    }

    @MainActor func testVoiceReturnsToSameChat260() {
        // No microphone permission or text inference is required for this UI boundary.
        let app = boot(extraArguments: ["-DailyFixture", "-ThreadFixture", "-CompactFixture"])
        openSavedChat(app, draft: false)
        tray(app)
        tap(app, "assistant.link")
        let url = find(app, "link.url")
        url.tap()
        url.typeText("https://example.org/voice-return")
        tap(app, "link.read")
        XCTAssertTrue(find(app, "assistant.send").wait(for: \.isEnabled, toEqual: true, timeout: 8))
        for end in ["speech.close", "speech.text"] {
            tap(app, "assistant.more")
            tap(app, "assistant.live.more")
            XCTAssertTrue(find(app, "speech.page").exists)
            XCTAssertEqual(find(app, "speech.captions").value as? String, "关闭")
            XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 4))
            for id in ["assistant.input", "assistant.attach", "assistant.mic", "assistant.send",
                       "assistant.history", "assistant.thread", "assistant.attachment.preview"] {
                XCTAssertFalse(app.descendants(matching: .any)[id].exists, id)
            }
            let controls = ["speech.mute", "speech.text", "speech.close"].map { find(app, $0) }
            for button in controls {
                XCTAssertTrue(button.isHittable && button.frame.height >= 44 && button.frame.width >= 44)
            }
            XCTAssertFalse(controls[0].frame.intersects(controls[1].frame))
            XCTAssertFalse(controls[1].frame.intersects(controls[2].frame))
            tap(app, "speech.mute")
            XCTAssertEqual(find(app, "speech.mute").value as? String, "开启")
            tap(app, "speech.captions")
            XCTAssertEqual(find(app, "speech.captions").value as? String, "开启")
            tap(app, end)
            XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 4))
            XCTAssertTrue(find(app, "assistant.attachment.preview").exists)
            XCTAssertEqual(find(app, "assistant.input").value as? String, "今天下午去图书馆")
            XCTAssertTrue(app.staticTexts["Sample message 24"].exists)
            XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "听写中断")).firstMatch.exists)
        }
        tap(app, "assistant.close")
        tap(app, "assistant.open")
        XCTAssertTrue(find(app, "assistant.empty").exists)
        XCTAssertFalse(app.buttons["assistant.attachment.preview"].exists)
        XCTAssertFalse(app.buttons["assistant.send"].exists)
        XCTAssertFalse(app.staticTexts["Sample message 24"].exists)
    }

    // S: no microphone, service, or device authentication in these preview scenarios.
    @MainActor private func enableFigurePrivacy(_ app: XCUIApplication) {
        let toggle = find(app, "switch.隐藏金额")
        XCTAssertEqual(toggle.value as? String, "0")
        // The floating add button can overlap a partially scrolled switch.
        if settledFrame(toggle).maxY > app.frame.maxY - 120 { app.swipeUp() }
        XCTAssertLessThan(settledFrame(toggle).maxY, app.frame.maxY - 100)
        tap(app, "switch.隐藏金额")
        // iOS 26 Liquid Glass UISwitch inside a ScrollView occasionally drops a
        // single synthetic tap. Wait for the thumb animation and retry via a
        // left-to-right thumb drag or tap until the switch publishes "1".
        for attempt in 0..<4 {
            let enabled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == '1'"), object: toggle)
            if XCTWaiter.wait(for: [enabled], timeout: 3) == .completed { break }
            guard (toggle.value as? String) != "1" else { break }
            if attempt.isMultiple(of: 2) {
                let start = toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.22, dy: 0.5))
                let end = toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.84, dy: 0.5))
                start.press(forDuration: 0.05, thenDragTo: end)
            } else {
                toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            }
        }
        let finalState = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == '1'"), object: toggle)
        XCTAssertEqual(XCTWaiter.wait(for: [finalState], timeout: 4), .completed)
        XCTAssertEqual(toggle.value as? String, "1")
    }

    @MainActor func testFigureSettingJumpDoesNotToggle() {
        let app = boot()
        tap(app, "settings")
        let control = find(app, "switch.隐藏金额")
        let original = control.value as? String
        XCTAssertFalse(app.buttons["settings.advanced"].exists)
        let privacy = find(app, "settings.验证方式")
        for _ in 0..<4 where !privacy.isHittable { app.swipeUp() }
        _ = settledFrame(privacy)
        tap(app, "settings.验证方式")
        let privacySwitch = find(app, "switch.隐藏金额")
        XCTAssertTrue(privacySwitch.wait(for: \.isHittable, toEqual: true, timeout: 4))
        XCTAssertNotNil(original)
        XCTAssertEqual(privacySwitch.value as? String, original)
        tap(app, "back")
        let returned = find(app, "switch.隐藏金额")
        XCTAssertEqual(returned.value as? String, original)
    }

    @MainActor func testTradeReviewAfterBackgroundRelock() {
        let app = boot()
        tap(app, "settings")
        enableFigurePrivacy(app)
        tap(app, "back")
        tap(app, "tab.journal")
        tap(app, "stock.stock-0")
        tap(app, "section.trades")
        verifyChat(app)
        tap(app, "back")
        openTrade(app)
        tap(app, "trade.reveal")
        let price = find(app, "trade.price")
        if !find(app, "trade.sample").isHittable { price.swipeUp() }
        tap(app, "trade.sample")
        tap(app, "editor.save")
        _ = find(app, "trade.revise")
        XCUIDevice.shared.press(.home)
        XCTAssertTrue(app.wait(for: .runningBackground, timeout: 5))
        app.activate()
        _ = find(app, "trade.reveal")
        XCTAssertFalse(app.buttons["trade.revise"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["trade.confirmation"].exists)
        XCTAssertFalse(app.staticTexts["¥ 2,800.00"].exists)
        XCTAssertFalse(app.buttons["editor.save"].exists)
        XCTAssertFalse(app.textFields["trade.price"].exists)
        tap(app, "trade.reveal")
        XCTAssertEqual(find(app, "editor.save").label, "确认保存")
        tap(app, "trade.revise")
        XCTAssertEqual(find(app, "trade.price").value as? String, "28")
        tap(app, "editor.cancel")
    }

    @MainActor func testSPrivateTradeAndFundsAreSeparate() {
        let app = boot()
        tap(app, "settings")
        enableFigurePrivacy(app)
        layoutEvidence("settings-amounts")
        tap(app, "back")
        tap(app, "tab.journal")
        XCTAssertEqual(find(app, "period.value").label, "¥ ••••••")
        openTrade(app)
        _ = find(app, "trade.reveal")
        XCTAssertFalse(app.textFields["trade.price"].exists)
        XCTAssertFalse(app.buttons["editor.save"].exists)
        tap(app, "trade.reveal")
        _ = find(app, "trade.price")
        let buy = find(app, "trade.buy")
        let sell = find(app, "trade.sell")
        let left = settledFrame(buy)
        let right = settledFrame(sell)
        XCTAssertTrue(buy.isSelected)
        XCTAssertFalse(sell.isSelected)
        XCTAssertEqual(left.height, 44, accuracy: 0.5)
        XCTAssertEqual(right.height, 44, accuracy: 0.5)
        XCTAssertEqual(left.width, right.width, accuracy: 0.5)
        XCTAssertEqual(left.midY, right.midY, accuracy: 0.5)
        XCTAssertEqual(right.minX - left.maxX, 2, accuracy: 0.5)
        print("D50 TRADE buy=\(left) sell=\(right)")
        checkEditorIsolation(app, name: "trade")
        layoutEvidence("b50-trade-segments")
        tap(app, "trade.sell")
        XCTAssertTrue(sell.isSelected)
        XCTAssertFalse(buy.isSelected)
        tap(app, "editor.cancel")
        tap(app, "funds")
        _ = find(app, "funds.unlock")
        XCTAssertFalse(app.staticTexts["funds.total"].exists)
        tap(app, "back")
        XCTAssertEqual(find(app, "period.value").label, "¥ ••••••")
    }

    @MainActor func testLocalAuthorizationEntry() {
        let app = boot(extraArguments:["-LocalAuthorizationFixture"])
        tap(app,"settings")
        tap(app,"settings.助手服务")
        selectService(app,"ChatGPT")
        tap(app,"service.activate")
        app.buttons["确认切换"].firstMatch.tap()
        XCTAssertTrue(find(app,"studio.local.registration").label.contains("本机回环"))
        XCTAssertEqual(find(app,"studio.login").label,"使用 ChatGPT 登录")
        tap(app,"studio.login")
        let spring = XCUIApplication(bundleIdentifier:"com.apple.springboard")
        let allow = NSPredicate(format:"label == %@ OR label == %@", "Continue", "继续")
        let button = spring.alerts.buttons.matching(allow).firstMatch
        if button.waitForExistence(timeout:4) { button.tap() }
        else {
            let local = app.alerts.buttons.matching(allow).firstMatch
            if local.waitForExistence(timeout:2) { local.tap() }
        }
        XCTAssertTrue(app.staticTexts["模拟回跳已完成，未登录真实账号。"].waitForExistence(timeout:30))
        XCTAssertEqual(find(app,"studio.feedback").label,"模拟回跳已完成，未登录真实账号。")
        XCTAssertTrue(find(app,"studio.login").isEnabled)
        XCTAssertEqual(find(app, "studio.authorization").label, "未登录")
    }

    @MainActor func testStudioUnsignedBuildExplainsMissingLogin() {
        let app = boot(extraArguments:["-NoLoginConfiguration"])
        tap(app, "settings")
        tap(app, "settings.助手服务")
        selectService(app,"ChatGPT")
        XCTAssertTrue(find(app,"studio.plan.unavailable").label.contains("暂不可用"))
        XCTAssertFalse(app.buttons["使用 ChatGPT 登录"].exists)
        XCTAssertFalse(app.buttons["刷新授权"].exists)
    }

    @MainActor private func localCards(_ app: XCUIApplication, _ text: String) {
        tap(app,"assistant.open")
        let input = find(app,"assistant.input")
        input.tap()
        input.typeText(text)
        tap(app,"assistant.send")
        _ = find(app,"studio.accept")
    }

    // Screenshots stay on the disposable simulator. Record numeric measurements only.
    private struct Pixels {
        let bytes: [UInt8]
        let width: Int
        let height: Int
        @MainActor init(_ app:XCUIApplication) {
            let image = XCUIScreen.main.screenshot().image.cgImage!
            let w = Int(app.frame.width), h = Int(app.frame.height)
            var data = [UInt8](repeating:0,count:w*h*4)
            data.withUnsafeMutableBytes { buffer in
                let context = CGContext(data:buffer.baseAddress,width:w,height:h,bitsPerComponent:8,bytesPerRow:w*4,
                                        space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
                context.interpolationQuality = .high
                context.draw(image,in:CGRect(x:0,y:0,width:w,height:h))
            }
            bytes = data
            width = w
            height = h
        }
        func rgb(_ x:CGFloat,_ y:CGFloat) -> [Int] {
            let i = 4 * (min(height-1,max(0,Int(y))) * width + min(width-1,max(0,Int(x))))
            return (0..<3).map { Int(bytes[i+$0]) }
        }
        enum Ink { case brand(dark: Bool), title }
        // The outer nodes of the brand can be narrower than one point. Crop
        // before decoding and preserve each 2x/3x source pixel until the final
        // conversion to points. No screenshot data is attached to these probes.
        @MainActor static func nativeInk(_ kind: Ink, in frame: CGRect, app: XCUIApplication) -> CGRect {
            let bounds = app.frame
            guard let image = XCUIScreen.main.screenshot().image.cgImage, !bounds.isEmpty else { return .zero }
            let sx = CGFloat(image.width) / bounds.width, sy = CGFloat(image.height) / bounds.height
            let crop = CGRect(x: (frame.minX - bounds.minX) * sx, y: (frame.minY - bounds.minY) * sy,
                              width: frame.width * sx, height: frame.height * sy).integral
            guard let part = image.cropping(to: crop), part.width >= 5 else { return .zero }
            let w = part.width, h = part.height
            var data = [UInt8](repeating: 0, count: w * h * 4)
            data.withUnsafeMutableBytes { buffer in
                let context = CGContext(data: buffer.baseAddress, width: w, height: h, bitsPerComponent: 8,
                                        bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
                context.interpolationQuality = .none
                context.draw(part, in: CGRect(x: 0, y: 0, width: w, height: h))
            }
            let radius = frame.width * 0.4
            var left = w, right = -1, top = h, bottom = -1
            for y in 0..<h {
                let dy = (crop.minY + CGFloat(y) + 0.5) / sy + bounds.minY - frame.midY
                let marginL = 4 * (y*w + 1), marginR = 4 * (y*w + w - 2)
                for x in 0..<w {
                    let index = 4 * (y*w + x)
                    switch kind {
                    case .brand(let dark):
                        // Discard the glass rim. Count high-contrast core and
                        // antialiased black/white ink at the ends of the mark.
                        let dx = (crop.minX + CGFloat(x) + 0.5) / sx + bounds.minX - frame.midX
                        guard dx*dx + dy*dy <= radius*radius else { continue }
                        guard (0..<3).allSatisfy({ dark ? data[index+$0] > 105 : data[index+$0] < 150 }) else { continue }
                    case .title:
                        // Compare each scan line with both empty margins. This
                        // includes colored symbols as well as the title text.
                        guard (0..<3).contains(where: { channel in
                            let ink = Int(data[index+channel])
                            return abs(ink - Int(data[marginL+channel])) > 55 &&
                                abs(ink - Int(data[marginR+channel])) > 55
                        }) else { continue }
                    }
                    left = min(left, x)
                    right = max(right, x)
                    top = min(top, y)
                    bottom = max(bottom, y)
                }
            }
            guard left <= right && top <= bottom else { return .zero }
            return CGRect(x: bounds.minX + (crop.minX + CGFloat(left)) / sx,
                          y: bounds.minY + (crop.minY + CGFloat(top)) / sy,
                          width: CGFloat(right - left + 1) / sx, height: CGFloat(bottom - top + 1) / sy)
        }
        func rim(_ frame:CGRect, radii: ClosedRange<Int> = 18...29) -> (Int,Int) {
            var best = 0, peak = 0
            for radius in radii {
                var score = 0
                for i in 0..<64 {
                    let angle = CGFloat(i) * .pi / 32
                    func sample(_ delta:Int) -> [Int] {
                        let r = CGFloat(radius + delta)
                        return rgb(frame.midX + r*cos(angle),frame.midY + r*sin(angle))
                    }
                    let a = sample(-1), b = sample(1)
                    for channel in 0...2 { score += abs(a[channel]-b[channel]) }
                }
                if score > peak { best = radius; peak = score }
            }
            return (2*best,peak)
        }
    }
    @MainActor private func inspectEntry(_ app:XCUIApplication,width:CGFloat,dark:Bool,keyboard:Bool) {
        let add = find(app,"assistant.attach").frame
        let voice = find(app,"assistant.live").frame
        let mic = find(app,"assistant.mic").frame
        let edge = (app.frame.width-width)/2
        let margin = add.minX - edge - 5
        let last = app.staticTexts["Sample message 24"].firstMatch
        XCTAssertEqual(margin,width * 0.08,accuracy:1)
        XCTAssertEqual(app.frame.width-edge-voice.maxX-5,margin,accuracy:1)
        for rect in [voice,mic,add] {
            XCTAssertEqual(rect.width,44,accuracy:0.34)
            XCTAssertEqual(rect.height,44,accuracy:0.34)
        }
        XCTAssertLessThanOrEqual(mic.maxX,voice.minX + 0.34)
        XCTAssertTrue(last.waitForExistence(timeout:4))
        print("HISTORY last \(last.frame) entry \(add)")
        XCTAssertTrue(last.isHittable)
        XCTAssertLessThan(last.frame.maxY,add.minY - 4)
        let shot = Pixels(app)
        let side = edge+4
        let background = shot.rgb(side,add.midY)
        let input = find(app,"assistant.input").frame
        print("D52 ENTRY \(Int(width)) \(Int(margin)) \(Int(voice.maxX-add.minX+10)) \(Int(input.width)) \(Int(voice.height+4)) \(Int(app.frame.height-voice.maxY-2)) \(dark ? 1 : 0) \(keyboard ? 1 : 0) \(background[0])")
        XCTAssertGreaterThanOrEqual(input.width,width * 0.84 - 146)
        let expected = dark ? 19 : 246
        let band = (0...75).flatMap { shot.rgb(side,app.frame.maxY-1-CGFloat($0)) }
        let deviation = band.map { abs($0-expected) }.max() ?? 255
        print("ENTRY width \(width) dark \(dark) keyboard \(keyboard) margin \(margin) add \(add) mic \(mic) live \(voice) last \(last.frame.maxY) rgb \(background) bottomDeviation \(deviation)")
        XCTAssertTrue(background.allSatisfy { abs($0-expected) < 22 })
        if keyboard {
            XCTAssertTrue(app.keyboards.firstMatch.exists)
            XCTAssertLessThanOrEqual(voice.maxY+4,app.keyboards.firstMatch.frame.minY+1)
        } else {
            XCTAssertFalse(app.keyboards.firstMatch.exists)
            XCTAssertLessThanOrEqual(voice.maxY+4,app.frame.height-12)
            XCTAssertLessThan(deviation,24)
        }
    }
    @MainActor func testDailyLayout() {
        let app = boot(extraArguments:["-ThreadFixture"])
        let ai = find(app,"assistant.open")
        let add = find(app,"add")
        let circles = Pixels(app)
        let lhs = circles.rim(ai.frame), rhs = circles.rim(add.frame)
        print("CIRCLES ai \(ai.frame), plus \(add.frame), screen diameters and edge contrast \(lhs) \(rhs)")
        XCTAssertTrue(add.isHittable && ai.isHittable)
        XCTAssertEqual(ai.frame.size,add.frame.size)
        XCTAssertEqual(ai.frame.midY,add.frame.midY,accuracy:0.5)
        XCTAssertEqual(ai.frame.width,54,accuracy:1)
        XCTAssertEqual(lhs.0,rhs.0,accuracy:4)
        XCTAssertTrue((50...58).contains(lhs.0) && (50...58).contains(rhs.0))
        tap(app,"add")
        _ = find(app, "task.cancel")
        layoutEvidence("add-task")
        dismissCard(app)
        tap(app,"assistant.open")
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout:4))
        XCTAssertEqual(find(app,"assistant.live").frame.height,44,accuracy:1)
        tap(app,"assistant.history")
        tap(app,"assistant.history.open")
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout:4))
        let thread = find(app,"assistant.thread")
        thread.swipeDown()
        thread.swipeUp()
        thread.swipeUp()
        inspectEntry(app,width:app.frame.width,dark:false,keyboard:false)
        let field = find(app,"assistant.input")
        field.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout:4))
        inspectEntry(app,width:app.frame.width,dark:false,keyboard:true)
        let before = field.frame.height
        field.typeText("Synthetic agenda for next week in the library and another meeting afterwards")
        print("MULTILINE \(before) -> \(field.frame.height)")
        XCTAssertGreaterThan(field.frame.height,before)
        XCTAssertTrue(find(app,"assistant.send").isHittable)
    }
    @MainActor private func selectService(_ app:XCUIApplication,_ name:String) {
        let option = app.buttons.matching(NSPredicate(format:"label == %@",name)).firstMatch
        XCTAssertTrue(option.waitForExistence(timeout:5))
        for _ in 0..<5 where !option.isHittable { app.swipeDown() }
        option.tap()
    }
    @MainActor func testEntryInteractions() throws {
        let scenarios = ["待办","项目","区域","公司","ETF","交易","复盘","想法","文章","账户","持仓","分红","转账","兑换","转入","利息","手记","跟踪","多项","批量","别名","常用指令"]
        for (index,name) in scenarios.enumerated() {
            let app = XCUIApplication()
            var row = ["类型":name,"标题":"测试项目","正文":"待核对的文字","周期":"日复盘","账户":"记录账户","日期":"2026-01-02","数量":"2","方向":"买入","成交状态":"已成交"]
            if (11...15).contains(index) { row["类型"] = "资金"; row["类别"] = name }
            var rows = [row]
            if index == 18 || index == 19 {
                rows = [["类型":"待办","标题":"任务一"],["类型":index == 18 ? "项目" : "待办","标题":"任务二"]]
            }
            let data = try JSONSerialization.data(withJSONObject:["reply":"核对","cards":rows])
            let storage = UUID().uuidString
            app.launchArguments = ["-AppleLanguages","(zh-Hans)","-AppleLocale","zh_CN","-ChaoXiScreens","-TestStorage",storage,"-CardLayoutTest",String(decoding:data,as:UTF8.self)]
            if index%2 != 0 { app.launchArguments += ["-test.assistant." + storage,"深色"] }
            if index%4 == 0 { app.launchArguments += ["-CompactFixture","-UIPreferredContentSizeCategoryName","UICTContentSizeCategoryAccessibilityM"] }
            app.launch()
            let cancel = find(app,"studio.cancel")
            let save = find(app,"studio.accept")
            XCTAssertGreaterThanOrEqual(cancel.frame.minX,0,name)
            XCTAssertLessThanOrEqual(cancel.frame.maxX,app.frame.maxX+1,name)
            if rows.count == 1 {
                XCTAssertLessThanOrEqual(save.frame.maxX,app.frame.maxX+1,name)
                if index == 5 || (9...15).contains(index) {
                    let checked = find(app,"studio.review." + row["类型"]!)
                    XCTAssertLessThanOrEqual(checked.frame.maxY,save.frame.minY + 2,name)
                    if index % 4 == 0 { XCTAssertLessThanOrEqual(save.frame.maxY,cancel.frame.minY + 1,name) }
                    else { XCTAssertLessThanOrEqual(save.frame.maxX,cancel.frame.minX+1,name) }
                    XCTAssertEqual(save.label,index == 9 ? "确认添加" : "确认记账")
                } else {
                    if index % 4 == 0 { XCTAssertLessThanOrEqual(save.frame.maxY,cancel.frame.minY + 1,name) }
                    else { XCTAssertLessThanOrEqual(cancel.frame.maxX,save.frame.minX+1,name) }
                    XCTAssertEqual(save.label,index == 8 ? "收藏" : "添加")
                }
            } else {
                let item = find(app,"studio.select.任务一")
                item.tap()
                XCTAssertEqual(item.label,"选择")
                XCTAssertTrue(save.label.contains("1"))
            }
            if index == 2 { app.buttons["星星"].firstMatch.tap(); app.buttons["青苔绿"].firstMatch.tap() }
            if index == 8 { XCTAssertTrue(find(app,"studio.article.attach").exists) }
            if [3,4,5,10].contains(index) { XCTAssertFalse(save.isEnabled); XCTAssertTrue(find(app,"studio.security.name").exists) }
            if index == 0 {
                let title = find(app,"task.title")
                title.tap()
                XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout:4))
                title.typeText("A")
                XCTAssertTrue((title.value as? String)?.contains("A") == true)
            }
            for _ in 0..<8 where !cancel.isHittable {
                if cancel.frame.midY < 120 { app.swipeDown() } else { app.swipeUp() }
            }
            XCTAssertTrue(cancel.isHittable,name)
            cancel.tap()
            let discard = app.buttons["丢弃"].firstMatch
            XCTAssertTrue(discard.waitForExistence(timeout:4),name)
            discard.tap()
            XCTAssertTrue(save.waitForNonExistence(timeout:5),name)
            print("PASS ENTRY UI " + name)
            app.terminate()
        }
    }
    @MainActor private func expectPlanBadge(_ app: XCUIApplication, _ text: String) {
        let entry = app.buttons.matching(identifier: "settings.助手服务")
            .matching(NSPredicate(format: "value == %@", text)).firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: 5), "Expected service entry " + text)
        XCTAssertFalse(app.alerts.firstMatch.exists)
        XCTAssertFalse(app.buttons["studio.login"].exists)
    }

    @MainActor func testPlanRenewalBeforeOpeningService() {
        let app = boot(extraArguments: ["-ServiceFixture", "-AutomaticPlan", "-ExpiredPlan"])
        tap(app, "settings")
        expectPlanBadge(app, "ChatGPT")
        tap(app, "settings.助手服务")
        XCTAssertEqual(find(app, "studio.authorization").label, "已授权")
        XCTAssertTrue(find(app, "studio.refresh").isHittable)
        tap(app, "back")
        expectPlanBadge(app, "ChatGPT")
    }

    @MainActor func testPlanRenewalOnForeground() {
        let app = boot(extraArguments: ["-ServiceFixture", "-AutomaticPlan", "-ExpiredPlan", "-RetryPlan"])
        tap(app, "settings")
        expectPlanBadge(app, "需刷新")
        XCUIDevice.shared.press(.home)
        XCTAssertTrue(app.wait(for: .runningBackground, timeout: 5))
        app.activate()
        expectPlanBadge(app, "ChatGPT")
        tap(app, "settings.助手服务")
        XCTAssertEqual(find(app, "studio.authorization").label, "已授权")
    }

    @MainActor func testTaskEntryDuringPlanRenewal53() {
        for resume in [false, true] {
            let flags = ["-ServiceFixture", "-AutomaticPlan", "-ExpiredPlan", "-TaskRows52", "-WaitForTaskReturn53"]
            let app = boot(extraArguments: flags + (resume ? ["-RetryPlan"] : []))
            if resume {
                tap(app, "settings")
                expectPlanBadge(app, "需刷新")
                tap(app, "back")
                XCUIDevice.shared.press(.home)
                XCTAssertTrue(app.wait(for: .runningBackground, timeout: 5))
                app.activate()
            }
            tap(app, "tab.tasks")
            tap(app, "list.inbox")
            let first = find(app, "task.inbox-0")
            XCTAssertTrue(first.isHittable)
            XCTAssertTrue(find(app, "check.inbox-0").isHittable)
            app.swipeUp(velocity: .fast)
            XCTAssertFalse(first.exists && first.isHittable)
            tap(app, "back")
            XCTAssertTrue(find(app, "list.inbox").isHittable)
            tap(app, "settings")
            expectPlanBadge(app, "ChatGPT")
            app.terminate()
        }
    }

    @MainActor func testPlanRenewalWithDetailVisible() {
        for manual in [false, true] {
            let app = boot(extraArguments: ["-ServiceFixture", "-AutomaticPlan", "-ExpiredPlan", "-RetryPlan"])
            tap(app, "settings")
            expectPlanBadge(app, "需刷新")
            tap(app, "settings.助手服务")
            let badge = find(app, "studio.authorization")
            XCTAssertEqual(badge.label, "需刷新")
            if manual {
                tap(app, "studio.refresh")
            } else {
                XCUIDevice.shared.press(.home)
                XCTAssertTrue(app.wait(for: .runningBackground, timeout: 5))
                app.activate()
            }
            XCTAssertTrue(badge.wait(for: \.label, toEqual: "已授权", timeout: 5))
            tap(app, "back")
            expectPlanBadge(app, "ChatGPT")
            app.terminate()
        }
    }

    @MainActor func testPlanRenewalNeedsAction() {
        for (scenario, badge, detail) in [("-RejectPlan", "请重新登录", "请重新登录"),
                                          ("-ConsentPlan", "未授权", "未授权套餐"),
                                          ("-SignedOutPlan", "未登录", "未登录")] {
            let app = boot(extraArguments: ["-ServiceFixture", "-AutomaticPlan", "-ExpiredPlan", scenario])
            tap(app, "settings")
            expectPlanBadge(app, badge)
            tap(app, "settings.助手服务")
            XCTAssertEqual(find(app, "studio.authorization").label, detail)
            XCTAssertTrue(find(app, "studio.login").exists)
            XCTAssertFalse(app.buttons["studio.refresh"].exists)
            app.terminate()
        }
    }

    @MainActor func testDailyServices() {
        let app = boot(extraArguments:["-ServiceFixture","-CompactFixture","-ThreadFixture",
                                       "-UIPreferredContentSizeCategoryName","UICTContentSizeCategoryAccessibilityM"])
        tap(app,"assistant.open")
        let keyboard = app.keyboards.firstMatch
        let appeared = keyboard.waitForExistence(timeout: 4)
        if !appeared {
            let input = app.descendants(matching: .any).matching(identifier: "assistant.input").firstMatch
            print("D50 FOCUS_MISSING input=\(input.exists) open=\(app.buttons["assistant.open"].exists) foreground=\(app.state == .runningForeground)")
            if input.exists { print("D50 FOCUS_FIELD frame=\(input.frame) hittable=\(input.isHittable)") }
        }
        XCTAssertTrue(appeared, "The keyboard must appear on the first tap within 4s")
        let composer = find(app, "assistant.input")
        XCTAssertTrue(composer.isHittable)
        let entryFrame = settledFrame(composer)
        XCTAssertTrue(keyboard.exists)
        let keyboardFrame = keyboard.frame
        print("D50 FIRST_FOCUS input=\(entryFrame) keyboard=\(keyboardFrame)")
        XCTAssertLessThanOrEqual(entryFrame.maxY, keyboardFrame.minY + 1)
        tray(app)
        cancelTray(app)
        XCTAssertFalse(app.buttons["assistant.service"].exists)
        tap(app,"assistant.close")
        tap(app,"settings")
        tap(app,"settings.助手服务")
        let account = find(app,"studio.account")
        let auth = find(app,"studio.authorization")
        let bound = (app.frame.width - 320)/2
        let shot = Pixels(app)
        print("SETTINGS account \(account.frame) authorization \(auth.frame) background \(shot.rgb(bound + 5,account.frame.midY))")
        XCTAssertGreaterThan(account.frame.height,24)
        XCTAssertTrue(account.frame.minX >= bound+12 && account.frame.maxX <= bound+308)
        XCTAssertEqual(auth.label,"已授权")
        tap(app,"studio.probe")
        selectService(app,"本机整理")
        XCTAssertTrue(find(app,"service.active").label.contains("ChatGPT"))
        XCTAssertTrue(find(app,"service.activate").exists)
        XCTAssertTrue(find(app,"service.local").exists)
        XCTAssertFalse(account.exists || app.buttons["studio.login"].exists || app.textFields["service.address"].exists)
        selectService(app,"兼容接口")
        XCTAssertTrue(find(app,"service.compatible").exists)
        XCTAssertTrue(find(app,"service.active").label.contains("ChatGPT"))
        XCTAssertEqual(find(app,"service.address").value as? String,"https://example.invalid/v1")
        XCTAssertEqual(find(app,"service.model").value as? String,"sample-compatible")
        XCTAssertFalse(app.staticTexts["studio.feedback"].exists || account.exists || app.staticTexts["service.local"].exists)
        selectService(app,"ChatGPT")
        XCTAssertTrue(account.waitForExistence(timeout:4))
        XCTAssertFalse(app.staticTexts["studio.feedback"].exists || app.textFields["service.address"].exists)
        XCTAssertTrue(find(app,"studio.model").exists)
        tap(app,"back")
        tap(app,"settings.助手服务")
        XCTAssertTrue(account.waitForExistence(timeout:4))
        XCTAssertEqual(auth.label,"已授权")
        XCTAssertFalse(app.buttons["service.general"].exists)
        let speech = find(app,"service.speech.help")
        for _ in 0..<4 where !speech.isHittable { app.swipeUp(velocity:.slow) }
        XCTAssertTrue(speech.isHittable)
        XCTAssertTrue(find(app,"switch.每日简报提醒").exists)
        XCTAssertTrue(find(app,"service.permissions").exists)
        let share = find(app,"service.share.help")
        for _ in 0..<3 where !share.isHittable { app.swipeUp() }
        let general = Pixels(app)
        print("GENERAL speech \(speech.frame) share \(share.frame) shade \(general.rgb(bound+6,share.frame.midY))")
        XCTAssertTrue(share.isHittable)
        tap(app,"back")
        tap(app,"settings.外观与主题")
        tap(app,"appearance.mode.1")
        XCTAssertTrue(find(app,"appearance.mode.1").isSelected)
        tap(app,"back")
        tap(app,"back")
        tap(app,"assistant.open")
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 4), "A new presentation must focus again in dark mode")
        // The star opens a new conversation. Inspect the seeded transcript
        // only after explicitly returning to it, as in the light appearance.
        XCTAssertEqual(find(app,"assistant.empty").label,"新对话")
        tap(app,"assistant.history")
        tap(app,"assistant.history.open")
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout:4))
        let transcript = find(app,"assistant.thread")
        transcript.swipeDown()
        transcript.swipeUp()
        transcript.swipeUp()
        let input = find(app,"assistant.input")
        input.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout:4))
        inspectEntry(app,width:320,dark:true,keyboard:true)
        tap(app,"assistant.history")
        tap(app,"assistant.history")
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout:4))
        inspectEntry(app,width:320,dark:true,keyboard:false)
        tray(app)
        cancelTray(app)
    }

    @MainActor func testConversation47() {
        let app = boot(extraArguments:["-DailyFixture","-ThreadFixture","-Conversation47"])
        openSavedChat(app, draft: false)
        XCTAssertFalse(app.buttons["assistant.service"].exists)
        XCTAssertFalse(app.staticTexts["ChatGPT"].exists)
        tap(app,"assistant.send")
        let pending = find(app,"assistant.pending")
        let startY = pending.frame.minY
        XCTAssertTrue(find(app,"assistant.streaming").exists)
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format:"label CONTAINS %@", "cards")).firstMatch.exists)
        let input = find(app,"assistant.input")
        XCTAssertNotEqual(input.value as? String,"请介绍图书馆")
        input.tap()
        input.typeText("Next")
        let sent = app.buttons["assistant.reuse"].firstMatch
        XCTAssertTrue(sent.waitForExistence(timeout:25))
        print("TURN47 y \(startY) -> \(sent.frame.minY)")
        XCTAssertEqual(sent.frame.minY,startY,accuracy:5)
        XCTAssertEqual(input.value as? String,"Next")
        XCTAssertFalse(app.buttons["studio.accept"].exists)
    }

    @MainActor func testDuplicate47() {
        let app = boot(extraArguments:["-DailyFixture"])
        openSavedChat(app)
        tap(app,"assistant.send")
        tap(app,"studio.accept")
        verifySingleReceipt(app,kind:"待办",title:"下午去图书馆")
        let field = find(app,"assistant.input")
        field.tap()
        field.typeText("今天下午去图书馆")
        tap(app,"assistant.send")
        tap(app,"studio.accept")
        let alert = app.alerts.firstMatch
        if !alert.waitForExistence(timeout:4) {
            print("DUPLICATE missing " + String(app.debugDescription.suffix(10000)))
            XCTFail("Expected matching task")
            return
        }
        XCTAssertTrue(alert.staticTexts.matching(NSPredicate(format:"label CONTAINS %@", "下午去图书馆")).firstMatch.exists)
        alert.buttons["取消"].tap()
        XCTAssertTrue(find(app,"task.title").exists)
        tap(app,"studio.accept")
        alert.buttons["仍然添加"].tap()
        XCTAssertTrue(app.buttons["studio.accept"].waitForNonExistence(timeout:5))
        XCTAssertEqual(app.descendants(matching:.any).matching(identifier:"studio.saved.task").count,2)
        field.tap()
        field.typeText("明天下午到图书馆")
        tap(app,"assistant.send")
        XCTAssertEqual(find(app,"task.title").value as? String,"下午到图书馆")
        tap(app,"studio.accept")
        if !app.buttons["studio.accept"].waitForNonExistence(timeout:5) {
            print("DUPLICATE extra " + String(app.debugDescription.suffix(10000)))
            XCTFail("Expected direct next-day save")
        }
        XCTAssertFalse(alert.exists)
    }

    @MainActor func testDailyRepeat() {
        let app = boot(extraArguments:["-DailyFixture"])
        openSavedChat(app)
        tap(app,"assistant.send")
        XCTAssertTrue(find(app,"task.title").exists)
        XCTAssertEqual(find(app,"studio.accept").label,"添加")
        tap(app,"assistant.reuse")
        XCTAssertEqual(find(app,"assistant.input").value as? String,"今天下午去图书馆")
        tap(app,"assistant.send")
        XCTAssertTrue(app.staticTexts["保留了上次编辑的内容。"].waitForExistence(timeout:5))
        XCTAssertTrue(find(app,"task.title").exists)
        tap(app,"studio.accept")
        XCTAssertFalse(app.buttons["确认写入 1 项"].exists)
        verifySingleReceipt(app,kind:"待办",title:"下午去图书馆")
        let title = app.buttons.matching(NSPredicate(format:"identifier BEGINSWITH %@", "home.task.")).firstMatch
        XCTAssertTrue(title.waitForExistence(timeout:4))
        title.tap()
        XCTAssertEqual(find(app,"task.title").value as? String,"下午去图书馆")
        tap(app,"studio.saved.cancel")
        let restored = app.buttons.matching(NSPredicate(format:"identifier BEGINSWITH %@", "home.task.")).firstMatch
        if !restored.waitForExistence(timeout:5) {
            print("RECEIPT " + String(app.debugDescription.suffix(10000)))
            XCTFail("Task receipt did not collapse")
            return
        }
        let tick = app.descendants(matching:.any).matching(NSPredicate(format:"identifier BEGINSWITH %@ OR label == %@", "home.check.","完成下午去图书馆")).firstMatch
        XCTAssertTrue(tick.waitForExistence(timeout:4))
        tick.tap()
        XCTAssertTrue(app.descendants(matching:.any).matching(NSPredicate(format:"label == %@", "重开下午去图书馆")).firstMatch.waitForExistence(timeout:5))
    }

    @MainActor private func tray(_ app:XCUIApplication) {
        let trigger = find(app,"assistant.attach")
        let add = settledFrame(trigger)
        let text = find(app, "assistant.input").frame
        XCTAssertTrue(trigger.isHittable)
        XCTAssertEqual(trigger.label, "添加附件")
        XCTAssertEqual(add.width, 44, accuracy: 0.5)
        XCTAssertEqual(add.height, 44, accuracy: 0.5)
        XCTAssertGreaterThanOrEqual(add.midY, text.minY)
        XCTAssertLessThanOrEqual(add.midY, text.maxY)
        tap(app,"assistant.attach")
        XCTAssertFalse(app.descendants(matching:.any)["assistant.attach.done"].exists)
        let commands = [("assistant.photo", "照片"), ("assistant.camera", "拍照"),
                        ("assistant.document", "文件"), ("assistant.link", "链接")]
        var previous: CGRect?
        for (id, title) in commands {
            let item = find(app,id)
            let rect = settledFrame(item)
            print("D51 MENU \(id) \(rect) anchor \(add)")
            // Collect all geometry discrepancies in a single run. XCTest
            // still records each one as a failure, including a short row.
            let previousFailureMode = continueAfterFailure
            continueAfterFailure = true
            defer { continueAfterFailure = previousFailureMode }
            XCTAssertTrue(item.isHittable && item.isEnabled && !item.isSelected)
            XCTAssertEqual(item.label, title)
            XCTAssertTrue(app.frame.contains(rect))
            XCTAssertGreaterThanOrEqual(rect.height,43.5)
            XCTAssertLessThanOrEqual(rect.maxY,add.minY + 1)
            if let previous {
                XCTAssertEqual(previous.minX, rect.minX, accuracy: 1)
                XCTAssertGreaterThanOrEqual(rect.minY, previous.maxY - 1)
            }
            previous = rect
        }
    }
    @MainActor private func cancelTray(_ app: XCUIApplication) {
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.14)).tap()
        XCTAssertTrue(app.descendants(matching: .any)["assistant.link"].waitForNonExistence(timeout: 3))
        XCTAssertTrue(find(app, "assistant.attach").isHittable)
        if #available(iOS 26.0, *) {
            XCTAssertEqual(find(app, "assistant.attach").value as? String, "已收起")
        }
    }
    @MainActor private func openSavedChat(_ app: XCUIApplication, draft: Bool = true) {
        tap(app,"assistant.open")
        if !app.descendants(matching: .any)["assistant.empty"].exists {
            // Restrict diagnostics to state and known control IDs. No user content.
            let visible = ["assistant.open", "assistant.input", "assistant.attach", "assistant.history",
                           "assistant.thread", "assistant.live", "tab.today"].filter {
                app.descendants(matching: .any)[$0].exists
            }
            print("D51 CHAT app state \(app.state.rawValue) controls \(visible)")
        }
        XCTAssertTrue(find(app, "assistant.empty").exists)
        XCTAssertFalse(app.buttons["assistant.send"].exists)
        tap(app, "assistant.history")
        tap(app, draft ? "assistant.history.draft" : "assistant.history.open")
    }

    @MainActor func testStarStartsFresh260() {
        let app = boot(extraArguments:["-DailyFixture", "-ThreadFixture"])
        for _ in 0..<2 {
            tap(app, "assistant.open")
            XCTAssertTrue(find(app, "assistant.empty").exists)
            XCTAssertFalse(app.staticTexts["Sample message 24"].exists)
            XCTAssertFalse(app.buttons["assistant.send"].exists)
            XCTAssertFalse(app.buttons["assistant.attachment.preview"].exists)
            XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 4))
            tap(app, "assistant.history")
            XCTAssertEqual(app.buttons.matching(identifier: "assistant.history.open").count, 1)
            tap(app, "assistant.close")
        }
        openSavedChat(app, draft: false)
        XCTAssertEqual(find(app, "assistant.input").value as? String, "今天下午去图书馆")
        XCTAssertTrue(app.staticTexts["Sample message 24"].waitForExistence(timeout: 4))
    }

    @MainActor func testShortReplyAndMore260() {
        let app = boot(extraArguments: ["-DailyFixture"])
        tap(app, "assistant.open")
        XCTAssertEqual(find(app, "assistant.empty").label, "新对话")
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 4))
        find(app, "assistant.input").typeText("Why?")
        tap(app, "assistant.send")
        let question = find(app, "assistant.reuse")
        let thread = find(app, "assistant.thread")
        XCTAssertTrue(app.staticTexts["今天下午去图书馆。"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 4))
        XCTAssertFalse(app.descendants(matching: .any)["assistant.more.note"].exists)
        let start = settledFrame(question)
        XCTAssertTrue(thread.frame.contains(start))
        thread.swipeUp()
        XCTAssertEqual(settledFrame(question).minY, start.minY, accuracy: 0.5)
        thread.swipeDown()
        XCTAssertEqual(settledFrame(question).minY, start.minY, accuracy: 0.5)
        tap(app, "assistant.more")
        let note = find(app, "assistant.more.note")
        XCTAssertTrue(note.isHittable && note.isEnabled)
        XCTAssertEqual(note.label, "整理为手记草稿")
    }

    @MainActor func testAttachmentsStayInChat260() {
        let app = boot(extraArguments: ["-DailyFixture"])
        openSavedChat(app)
        let input = find(app,"assistant.input")
        for index in 1...2 {
            tray(app)
            tap(app,"assistant.link")
            let url = find(app,"link.url")
            url.tap()
            url.typeText("https://example.org/\(index)")
            tap(app,"link.read")
            let previews = app.buttons.matching(identifier: "assistant.attachment.preview")
            XCTAssertTrue(previews.element(boundBy: index - 1).waitForExistence(timeout: 6))
            XCTAssertEqual(previews.count,index)
            XCTAssertTrue(find(app, "assistant.send").wait(for: \.isEnabled, toEqual: true, timeout: 8))
        }
        XCTAssertEqual(input.value as? String,"今天下午去图书馆")
        XCTAssertFalse(app.buttons["丢弃材料"].exists)
        XCTAssertFalse(app.buttons["assistant.live"].exists)
        let send = find(app, "assistant.send")
        XCTAssertEqual(send.frame.width,44,accuracy:1)
        XCTAssertGreaterThan(input.frame.width,app.frame.width * 0.84 - 147)
        let strip = find(app, "assistant.attachments")
        XCTAssertLessThanOrEqual(strip.frame.maxY, input.frame.minY + 1)
        strip.swipeRight()
        let remove = app.buttons.matching(identifier: "assistant.attachment.remove")
        let first = remove.element(boundBy:0)
        let button = settledFrame(first)
        XCTAssertGreaterThanOrEqual(button.width,44)
        XCTAssertGreaterThanOrEqual(button.height,44)
        XCTAssertTrue(first.isHittable)
        first.tap()
        XCTAssertTrue(remove.element(boundBy:1).waitForNonExistence(timeout:4))
        XCTAssertEqual(remove.count, 1)
        tray(app)
        tap(app,"assistant.camera")
        let permission = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.firstMatch
        if permission.waitForExistence(timeout: 2) {
            let deny = permission.buttons.matching(NSPredicate(format: "label IN %@", ["不允许", "Don’t Allow", "Don't Allow"])).firstMatch
            if deny.exists { deny.tap() }
        }
        let close = find(app, "assistant.camera.close")
        XCTAssertTrue(close.isHittable && close.frame.height >= 44 && close.frame.width >= 44)
        close.tap()
        XCTAssertEqual(input.value as? String,"今天下午去图书馆")
        XCTAssertEqual(remove.count, 1)
        tray(app)
        cancelTray(app)
        XCTAssertEqual(remove.count, 1)
        app.buttons.matching(identifier: "assistant.attachment.preview").firstMatch.tap()
        XCTAssertTrue(app.staticTexts["https://example.org/2"].waitForExistence(timeout: 4))
        app.buttons["关闭"].firstMatch.tap()
        sendAttachment(app)
    }

    @MainActor func testAssistantOriginalOnly() {
        let app = boot(extraArguments:["-DailyFixture","-ScopedActionsFixture"])
        tap(app,"assistant.open")
        tray(app)
        tap(app,"assistant.link")
        let url = find(app,"link.url")
        url.tap()
        url.typeText("https://example.org/plain")
        tap(app,"link.read")
        let send = find(app,"assistant.send")
        XCTAssertTrue(send.wait(for:\.isEnabled,toEqual:true,timeout:6))
        XCTAssertFalse(app.buttons["assistant.live"].exists)
        let parts = find(app,"assistant.attachments")
        let mic = find(app,"assistant.mic")
        XCTAssertLessThanOrEqual(parts.frame.maxY,mic.frame.minY+1)
        capture("original-only")
        tap(app,"assistant.send")
        XCTAssertTrue(app.buttons["确认发送"].firstMatch.waitForExistence(timeout:5))
        app.buttons["确认发送"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["仅收到原始链接"].waitForExistence(timeout:6))
        XCTAssertFalse(app.buttons["assistant.attachment.preview"].exists)
        tap(app,"assistant.followup.attach")
        XCTAssertTrue(app.buttons["assistant.attachment.preview"].waitForExistence(timeout:4))
        let field = find(app,"assistant.input")
        field.tap()
        field.typeText("这是交易信息")
        tap(app,"assistant.send")
        XCTAssertTrue(app.buttons["确认发送"].firstMatch.waitForExistence(timeout:5))
        app.buttons["确认发送"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["要登记已经成交的部分吗？"].waitForExistence(timeout:6))
        XCTAssertFalse(app.buttons["studio.accept"].exists)
        XCTAssertFalse(app.descendants(matching:.any)["studio.field.价格"].exists)
    }
    @MainActor func testAssistantScopedBatch() {
        let app = boot(extraArguments:["-DailyFixture","-ScopedActionsFixture"])
        tap(app,"assistant.open")
        let input = find(app,"assistant.input")
        input.tap()
        input.typeText("合成分组")
        tap(app,"assistant.send")
        let save = find(app,"studio.accept")
        XCTAssertEqual(save.label,"确认保存 4 项")
        XCTAssertTrue(save.isHittable)
        capture("scoped-drafts")
        save.tap()
        XCTAssertTrue(app.buttons["确认写入 4 项"].firstMatch.waitForExistence(timeout:5))
        app.buttons["确认写入 4 项"].firstMatch.tap()
        XCTAssertTrue(find(app,"studio.saved.task").exists)
        XCTAssertFalse(app.buttons["studio.accept"].exists)
    }
    @MainActor func testAssistantCompactDark() {
        let app = boot(extraArguments:["-CompactFixture","-UIPreferredContentSizeCategoryName","UICTContentSizeCategoryAccessibilityM"],dark:true)
        tap(app,"assistant.open")
        let field = find(app,"assistant.input")
        let add = find(app,"assistant.attach")
        let live = find(app,"assistant.live")
        XCTAssertTrue(field.isHittable && live.isHittable && add.isHittable)
        let before = live.frame
        field.tap()
        field.typeText("Test")
        let send = find(app,"assistant.send")
        let mic = find(app,"assistant.mic")
        XCTAssertEqual(before.midX,send.frame.midX,accuracy:1)
        XCTAssertLessThanOrEqual(mic.frame.maxX,send.frame.minX+1)
        let image = Pixels(app)
        let ink = image.rgb(add.frame.minX-12,add.frame.midY)
        print("D52 ENTRY 320 \(Int(add.frame.minX - (app.frame.width-320)/2 - 5)) \(Int(send.frame.maxX-add.frame.minX+10)) \(Int(field.frame.width)) \(Int(send.frame.height+4)) \(Int(app.frame.height-send.frame.maxY-2)) 1 1 \(ink[0])")
        print("D52 ENTRY \(Int((field.frame.width*1000).rounded())) \(Int((mic.frame.width*1000).rounded())) \(Int((send.frame.height*1000).rounded()))")
        XCTAssertGreaterThan(field.frame.width,79)
        XCTAssertEqual(mic.frame.width,44,accuracy:0.01)
        XCTAssertEqual(send.frame.height,44,accuracy:0.01)
        capture("compact-dark")
    }

    @MainActor func testDailyAudio() {
        let app = boot(extraArguments:["-AudioFixture"])
        tap(app,"assistant.open")
        tap(app,"assistant.mic")
        XCTAssertTrue(app.staticTexts["未收到麦克风音频，请重试"].waitForExistence(timeout:10))
        tray(app)
        cancelTray(app)
        tap(app,"assistant.mic")
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout:3))
        tap(app,"speech.cancel")
        tap(app,"assistant.live")
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout:4))
        XCTAssertFalse(app.descendants(matching:.any)["assistant.input"].exists)
        tap(app, "speech.captions")
        XCTAssertTrue(find(app, "speech.caption.output").waitForExistence(timeout: 8))
        tap(app, "speech.close")
        XCTAssertTrue(find(app,"task.title").value as? String == "去取件")
        XCTAssertEqual(find(app,"assistant.thread").staticTexts.matching(NSPredicate(format:"label == %@", "明天去取件")).count, 1)
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout:4), "结束语音后应回焦同一会话的输入栏")
        tap(app,"assistant.mic")
        Thread.sleep(forTimeInterval:0.45)
        tap(app,"speech.edit")
        XCTAssertEqual(find(app,"assistant.input").value as? String,"明天去取件")
        tray(app)
        cancelTray(app)
    }

    @MainActor private func sendAttachment(_ app:XCUIApplication) {
        XCTAssertTrue(app.buttons["assistant.attachment.preview"].waitForExistence(timeout:18))
        XCTAssertTrue(find(app,"assistant.send").wait(for: \.isEnabled, toEqual: true, timeout: 18))
        XCTAssertFalse(app.buttons["丢弃材料"].exists)
        tap(app,"assistant.send")
        let send = app.buttons["确认发送"].firstMatch
        XCTAssertTrue(send.waitForExistence(timeout:5))
        send.tap()
        XCTAssertTrue(app.staticTexts["已收到材料"].waitForExistence(timeout:6))
    }
    @MainActor func testDailyLink() {
        let app = boot(extraArguments:["-DailyFixture"])
        openSavedChat(app)
        find(app,"assistant.input").tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout:4))
        tray(app)
        tap(app,"assistant.link")
        tap(app,"link.cancel")
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout:3))
        XCTAssertFalse(app.descendants(matching:.any)["assistant.link"].exists)
        XCTAssertEqual(find(app,"assistant.input").value as? String, "今天下午去图书馆")
        tray(app)
        tap(app,"assistant.link")
        let url = find(app,"link.url")
        url.tap()
        url.typeText("https://example.org/")
        tap(app,"link.read")
        sendAttachment(app)
    }
    @MainActor private func openPicker(_ id:String) -> XCUIApplication {
        let app = boot(extraArguments:["-DailyFixture","-AudioFixture"])
        // On first simulator boot the floating dock can still be moving
        // when the Today navigation bar first appears.
        let star = find(app,"assistant.open")
        _ = settledFrame(star)
        XCTAssertTrue(star.wait(for:\.isHittable,toEqual:true,timeout:6))
        openSavedChat(app)
        tap(app,"assistant.mic")
        XCTAssertTrue(app.staticTexts["未收到麦克风音频，请重试"].waitForExistence(timeout:8))
        find(app,"assistant.input").tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout:4))
        tray(app)
        tap(app,id)
        let grid = app.images.matching(identifier:"PXGGridLayout-Info").firstMatch
        let browse = app.buttons.matching(NSPredicate(format:"label IN %@", ["浏览","Browse"])).firstMatch
        let ready = id == "assistant.photo" ? grid : browse
        XCTAssertTrue(ready.waitForExistence(timeout:20))
        let cancel = app.buttons.matching(NSPredicate(format:"label IN %@ OR identifier IN %@", ["取消","Cancel"],["Cancel","cancelButton"])).firstMatch
        if cancel.waitForExistence(timeout:2), cancel.isHittable { cancel.tap() }
        else {
            print("INITIAL \(app.debugDescription.suffix(18000))")
            let top = app.coordinate(withNormalizedOffset:.zero)
            top.withOffset(CGVector(dx:app.frame.width/2,dy:84)).press(forDuration:0.15,thenDragTo:top.withOffset(CGVector(dx:app.frame.width/2,dy:810)))
        }
        if !ready.waitForNonExistence(timeout:3) {
            print("DISMISS \(app.debugDescription.suffix(18000))")
            let close = app.buttons.matching(NSPredicate(format:"label IN %@",["Close","关闭"])).firstMatch
            if close.exists && close.isHittable { close.tap() }
        }
        if !ready.waitForNonExistence(timeout:3), cancel.exists && cancel.isHittable { cancel.tap() }
        XCTAssertTrue(ready.waitForNonExistence(timeout:6))
        XCTAssertTrue(find(app,"assistant.attach").isHittable)
        XCTAssertEqual(find(app,"assistant.input").value as? String, "今天下午去图书馆")
        tray(app)
        tap(app,id)
        XCTAssertTrue(ready.waitForExistence(timeout:15))
        return app
    }
    @MainActor func testDailyPhoto() {
        let app = openPicker("assistant.photo")
        let image = app.images.matching(identifier:"PXGGridLayout-Info").firstMatch
        Thread.sleep(forTimeInterval:2)
        let frame = image.frame
        print("PHOTO \(frame) \(image.label)")
        XCTAssertTrue(app.frame.contains(frame) && frame.width > 60)
        app.coordinate(withNormalizedOffset:.zero).withOffset(CGVector(dx:frame.midX,dy:frame.midY)).tap()
        let confirm = app.buttons.matching(NSPredicate(format: "label IN %@", ["添加", "Add", "完成", "Done"])).firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 3))
        confirm.tap()
        if !app.buttons["assistant.attachment.preview"].waitForExistence(timeout:12) {
            print("RESULT \(app.debugDescription.suffix(12000))")
        }
        sendAttachment(app)
    }
    @MainActor func testDailyDocument() {
        let app = openPicker("assistant.document")
        let item = app.descendants(matching:.any).matching(NSPredicate(format:"label CONTAINS %@ OR identifier CONTAINS %@", "DailySample","DailySample")).firstMatch
        let local = app.descendants(matching:.any).matching(NSPredicate(format:"label IN %@", ["我的 iPhone","我的iPhone","On My iPhone","在我的 iPhone 上","在我的iPhone上"]))
        let browse = app.buttons.matching(NSPredicate(format:"label IN %@",["浏览","Browse","位置","Locations"])).firstMatch
        for step in 0..<5 {
            if item.waitForExistence(timeout:2) { break }
            // A label can also match the navigation title. Only enter an actual
            // selectable location. The sample is in the root, not the app folder.
            let target = local.allElementsBoundByIndex.first { $0.isHittable && ![.staticText,.navigationBar,.application].contains($0.elementType) }
            print("D52 PICKER \(step) \(local.count) \(target == nil ? 0 : 1) \(browse.exists ? 1 : 0)")
            if let target { target.tap() }
            else if let label = local.allElementsBoundByIndex.first(where:{ $0.isHittable }) { label.tap() }
            else if browse.exists && browse.isHittable { browse.tap() }
        }
        XCTAssertTrue(item.waitForExistence(timeout:3))
        let preview = app.buttons["assistant.attachment.preview"].firstMatch
        let sample = app.cells.matching(NSPredicate(format:"label CONTAINS %@ OR identifier CONTAINS %@", "DailySample","DailySample")).firstMatch
        let choice = sample.exists && sample.isHittable ? sample : item
        let frame = settledFrame(choice)
        print("D52 PICKER 10 \(choice.elementType.rawValue) \(Int(frame.minX)) \(Int(frame.minY)) \(Int(frame.width)) \(Int(frame.height))")
        XCTAssertTrue(choice.isHittable)
        choice.tap()
        // Multiple selection stays in Files until the enabled import button
        // is pressed. A second tap on the row would deselect the document.
        let names = ["Open","Done","Choose","Add","Import","打开","加入","添加","导入","选取","确定","完成","好","选择","确认","OK","Cancel","取消","Close","关闭","浏览","Browse","Select","更多","操作","Allow","允许","继续","Continue"]
        let bounds = app.frame
        let origin = app.coordinate(withNormalizedOffset:.zero)
        var last: CGRect?
        for step in 1...5 {
            if preview.waitForExistence(timeout:3) { break }
            // Resolve both position and action from one immutable accessibility
            // hierarchy. Live indices become invalid during a Files transition.
            guard let snapshot = try? app.snapshot() else { continue }
            var nodes: [any XCUIElementSnapshot] = [snapshot]
            var index = 0
            while index < nodes.count && nodes.count < 2000 {
                let children = nodes[index].children
                nodes.append(contentsOf:children)
                index += 1
            }
            let buttons = nodes.filter {
                $0.elementType == .button && !$0.frame.isEmpty && $0.frame.intersects(bounds)
            }
            let sample = nodes.first(where:{ $0.elementType == .cell && $0.label.contains("DailySample") })
            let sheet = nodes.contains { $0.elementType == .sheet }
            let alert = nodes.contains { $0.elementType == .alert }
            print("D52 PICKER \(10+step) \(sample == nil ? 0 : 1) \(buttons.count) \(alert ? 1 : 0) \(sheet ? 1 : 0)")
            var options: [(Int,CGRect)] = []
            for button in buttons.prefix(35) {
                let rect = button.frame
                let code = names.firstIndex(where:{ button.label.hasPrefix($0) }) ?? 99
                if step < 4 {
                    print("D52 PICKER \(20+step) \(code) \(Int(rect.minX)) \(Int(rect.minY)) \(Int(rect.width)) \(Int(rect.height)) \(button.isEnabled ? 1 : 0) \(button.isSelected ? 1 : 0)")
                }
                guard button.isEnabled && !button.identifier.hasPrefix("assistant.") else { continue }
                if code <= 15 || (alert && code >= 25 && code < names.count) {
                    let rank = code == 13 || code == 9 ? 2 : (rect.midX > bounds.midX ? 0 : 1)
                    options.append((rank,rect))
                }
            }
            if let action = options.sorted(by:{ $0.0 < $1.0 }).first(where:{ $0.1 != last }) {
                let rect = action.1
                last = rect
                print("D52 PICKER \(30+step) \(Int(rect.midX)) \(Int(rect.midY))")
                origin.withOffset(CGVector(dx:rect.midX,dy:rect.midY)).tap()
            } else if !alert, let sample, sample.isEnabled && !sample.isSelected && step <= 3 {
                let rect = sample.frame
                origin.withOffset(CGVector(dx:rect.midX,dy:rect.minY+rect.height*0.35)).tap()
                last = nil
            } else { break }
        }
        XCTAssertTrue(preview.waitForExistence(timeout:8))
        sendAttachment(app)
    }

    @MainActor func testAssistantCalendarDraft() {
        let app = boot(extraArguments:["-CalendarFixture"])
        openSavedChat(app)
        XCTAssertFalse(app.buttons["assistant.service"].exists)
        tap(app,"assistant.attach")
        cancelTray(app)
        tap(app,"assistant.history")
        tap(app,"assistant.history")
        let field = find(app,"assistant.input")
        field.tap()
        XCTAssertEqual(field.value as? String,"明天要参加图书馆的旁听活动")
        tap(app,"assistant.send")
        XCTAssertTrue(find(app,"studio.edit.参加图书馆的旁听活动").isHittable)
        XCTAssertEqual(find(app,"studio.accept").label,"确认保存")
        tap(app,"studio.accept")
        XCTAssertFalse(app.buttons["确认写入 1 项"].exists)
        verifySingleReceipt(app,kind:"待办",title:"参加图书馆的旁听活动")
        XCTAssertFalse(app.buttons["assistant.reports"].exists)
        let query = find(app,"assistant.input")
        query.tap()
        query.typeText("每日简报")
        tap(app,"assistant.send")
        let local = app.staticTexts.matching(NSPredicate(format:"label BEGINSWITH %@", "每日简报 · 本机")).firstMatch
        XCTAssertTrue(local.waitForExistence(timeout:5))
        tap(app,"assistant.close")
        XCTAssertTrue(find(app,"add").isHittable)
    }

    @MainActor func testStudioSingleTaskEditAndUndo() {
        let app = boot()
        localCards(app,"FirstDraft")
        XCTAssertEqual(find(app,"studio.accept").label,"添加")
        let memo = find(app,"task.notes")
        memo.tap()
        memo.typeText("Revised")
        XCTAssertEqual(memo.value as? String,"Revised")
        tap(app,"studio.undo")
        XCTAssertNotEqual(memo.value as? String,"Revised")
        tap(app,"studio.accept")
        XCTAssertFalse(app.buttons["确认写入 1 项"].exists)
        verifySingleReceipt(app, kind: "待办", title: "FirstDraft")
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format:"label CONTAINS %@", "Revised")).firstMatch.exists)
    }

    @MainActor func testStudioJournalNote() {
        let app = boot()
        tap(app,"tab.journal")
        localCards(app,"SyntheticObservation")
        XCTAssertEqual(find(app,"studio.accept").label,"添加")
        tap(app,"studio.accept")
        XCTAssertFalse(app.buttons["确认写入 1 项"].exists)
        verifySingleReceipt(app, kind: "手记", title: "SyntheticObservation")
        // Reuse the same isolated archive and read the saved entry outside the chat.
        app.terminate()
        app.launch()
        tap(app,"today.records")
        tap(app,"section.ideas")
        tap(app,"records.find")
        let query = app.textFields["搜索记录、文章或标的"]
        XCTAssertTrue(query.waitForExistence(timeout:5))
        query.tap()
        query.typeText("SyntheticObservation")
        let records = app.buttons.matching(NSPredicate(
            format:"identifier BEGINSWITH %@ AND label CONTAINS %@", "record.entry:", "SyntheticObservation"))
        XCTAssertTrue(records.firstMatch.waitForExistence(timeout:5))
        XCTAssertEqual(records.count, 1)
    }

    @MainActor private func verifySingleReceipt(_ app: XCUIApplication, kind: String, title: String) {
        XCTAssertEqual(app.state, .runningForeground)
        let input = find(app,"assistant.input")
        XCTAssertTrue(input.exists)
        XCTAssertTrue(input.isHittable)
        XCTAssertTrue(app.buttons["studio.accept"].waitForNonExistence(timeout:5))
        if kind == "待办" {
            XCTAssertTrue(find(app,"studio.saved.task").exists)
            XCTAssertTrue(app.buttons.matching(NSPredicate(format:"label CONTAINS %@",title)).firstMatch.exists)
            return
        }
        if kind == "手记" { XCTAssertTrue(find(app,"studio.reopen").exists); return }
        let receipts = app.staticTexts.matching(NSPredicate(
            format:"label BEGINSWITH %@ AND label CONTAINS %@", "已添加 · " + kind + " · ", title))
        XCTAssertTrue(receipts.firstMatch.waitForExistence(timeout:5))
        XCTAssertEqual(receipts.count, 1)
    }

    @MainActor func testStudioFullScreenMixedReview() {
        let app = boot()
        localCards(app,"SyntheticNote；SyntheticTask")
        tap(app,"studio.select.SyntheticNote")
        tap(app,"studio.edit.SyntheticNote")
        tap(app,"studio.kind")
        let note = app.buttons["手记"].firstMatch
        XCTAssertTrue(note.waitForExistence(timeout:5))
        note.tap()
        XCTAssertFalse(find(app,"studio.accept").isEnabled)
        tap(app,"studio.edit.SyntheticNote")
        tap(app,"studio.select.SyntheticNote")
        tap(app,"studio.select.SyntheticTask")
        XCTAssertEqual(find(app,"studio.accept").label,"确认保存 2 项")
        tap(app,"studio.accept")
        let confirm = app.buttons["确认写入 2 项"]
        XCTAssertTrue(confirm.waitForExistence(timeout:5))
        confirm.tap()
        XCTAssertTrue(find(app,"assistant.input").exists)
    }

    @MainActor func testAssistantExplicitSelectionAndDraftRecovery() {
        let app = boot()
        tap(app,"assistant.open")
        let field = find(app, "assistant.input")
        field.tap()
        field.typeText("StudioSyntheticTask；StudioSecondTask")
        tap(app, "assistant.send")
        XCTAssertFalse(find(app, "studio.accept").isEnabled)
        tap(app, "studio.select.StudioSyntheticTask")
        XCTAssertTrue(find(app, "studio.accept").isEnabled)
        tap(app, "assistant.close")
        openSavedChat(app, draft: false)
        XCTAssertTrue(find(app, "studio.accept").isEnabled)
        tap(app, "studio.accept")
        XCTAssertTrue(app.buttons["确认写入 1 项"].waitForExistence(timeout: 3))
        XCTAssertTrue(field.exists)
        app.buttons["确认写入 1 项"].tap()
        XCTAssertTrue(field.exists)
        // Only the selected card becomes a receipt. The second draft stays unselected.
        let saved = app.descendants(matching:.any).matching(identifier:"studio.saved.task").firstMatch
        XCTAssertTrue(saved.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["studio.select.StudioSyntheticTask"].exists)
        let second = find(app, "studio.select.StudioSecondTask")
        XCTAssertEqual(second.label, "选择")
        XCTAssertFalse(find(app, "studio.accept").isEnabled)
        // Inserting the first receipt moves the remaining draft. Send one
        // tap to that settled draft, then observe the state change itself.
        // The five-second undo bar shares the deck's vertical stack. A
        // stationary button before its removal is not a settled target.
        let beforeDismissal = second.frame
        XCTAssertTrue(app.buttons["undo"].waitForNonExistence(timeout: 7))
        let start = settledFrame(second)
        metrics52("DRAFT", beforeDismissal.midY, start.midY, start.height)
        XCTAssertTrue(second.isHittable)
        XCTAssertEqual(second.label, "选择")
        XCTAssertFalse(find(app, "studio.accept").isEnabled)
        tap(app, "studio.select.StudioSecondTask")
        let accept = find(app, "studio.accept")
        let selected = second.waitForNonExistence(timeout: 3)
        let enabled = accept.wait(for: \.isEnabled, toEqual: true, timeout: 3)
        metrics52("DRAFT", start.midY, selected ? 1 : 0, enabled ? 1 : 0)
        XCTAssertTrue(selected)
        XCTAssertTrue(enabled)
        _ = settledFrame(accept)
        XCTAssertTrue(accept.isEnabled)
        tap(app, "studio.accept")
        XCTAssertFalse(app.buttons["确认写入 1 项"].exists)
        XCTAssertTrue(app.buttons["studio.accept"].waitForNonExistence(timeout: 5))
        XCTAssertEqual(app.descendants(matching:.any).matching(identifier:"studio.saved.task").count, 2)
    }

    @MainActor func testStudioCardOrderKeepsSelectedIdentity() {
        let app = boot()
        tap(app,"assistant.open")
        let field = find(app, "assistant.input")
        field.tap()
        field.typeText("StudioFirst；StudioNext")
        tap(app, "assistant.send")
        tap(app, "studio.select.StudioFirst")
        tap(app, "studio.up.StudioNext")
        XCTAssertEqual(find(app, "studio.select.StudioFirst").label, "取消选择")
        XCTAssertEqual(find(app, "studio.select.StudioNext").label, "选择")
        XCTAssertTrue(find(app, "studio.up.StudioFirst").exists)
        tap(app, "studio.accept")
        XCTAssertTrue(app.buttons["确认写入 1 项"].waitForExistence(timeout: 3))
        XCTAssertTrue(field.exists)
    }

    @MainActor func testStudioFinancialReviewIsMandatory() {
        let app = boot()
        tap(app,"assistant.open")
        let field = find(app, "assistant.input")
        field.tap()
        field.typeText("记录现金分红")
        tap(app, "assistant.send")
        XCTAssertFalse(find(app, "studio.accept").isEnabled)
        let review = find(app, "studio.review.资金")
        tap(app, "studio.review.资金")
        if !find(app, "studio.accept").wait(for: \.isEnabled, toEqual: true, timeout: 3) {
            review.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
            XCTAssertTrue(find(app, "studio.accept").wait(for: \.isEnabled, toEqual: true, timeout: 5))
        }
        tap(app, "studio.accept")
        XCTAssertTrue(app.buttons["确认写入 1 项"].waitForExistence(timeout: 5))
        app.buttons["确认写入 1 项"].tap()
        XCTAssertTrue(field.exists)
        XCTAssertTrue(find(app, "studio.accept").exists)
    }

    @MainActor func testSAssistantTradeReviewDoesNotChangeManualDefault() {
        let app = boot()
        tap(app, "tab.journal")
        tap(app,"assistant.open")
        let field = find(app, "assistant.input")
        field.tap()
        field.typeText("sell 10")
        tap(app, "assistant.send")
        tap(app, "assistant.review")
        XCTAssertTrue(find(app, "trade.sell").isSelected)
        tap(app, "editor.cancel")
        openTrade(app)
        XCTAssertTrue(find(app, "trade.buy").isSelected)
        tap(app, "editor.cancel")
    }

    @MainActor func testFundsAndSettings() {
        let app = boot()
        tap(app, "settings")
        XCTAssertFalse(app.buttons["add"].exists)
        for title in ["核心状态与服务", "外观与显示", "待办", "投资手记", "安全、维护与更新"] {
            let label = app.staticTexts[title].firstMatch
            for _ in 0..<4 where !label.exists { app.swipeUp() }
            XCTAssertTrue(label.exists, "Missing settings group: \(title)")
        }
        for id in ["settings.助手服务", "switch.保留未完成的草稿", "switch.待办提醒"] {
            XCTAssertTrue(find(app, id).exists)
        }
        capture("12-settings")
        tap(app, "settings.文字与布局")
        tap(app, "appearance.hand.1")
        XCTAssertTrue(find(app, "appearance.hand.1").isSelected)
        tap(app, "back")
        let brand = find(app, "settings.brand")
        for _ in 0..<6 where !brand.isHittable { app.swipeUp() }
        XCTAssertTrue(brand.label.contains("叠应"), "Unexpected name in Settings")
        XCTAssertTrue(brand.label.contains("版本"))
        XCTAssertTrue(brand.label.contains("0.9.16 (53)"))
        XCTAssertGreaterThanOrEqual(brand.frame.height, 60)
        XCTAssertFalse(find(app, "updates.check").label.contains("0.9.16"))
        capture("settings-brand")
        tap(app, "back")
        let add = find(app, "add")
        XCTAssertLessThan(add.frame.midX, app.frame.width / 2)
        add.press(forDuration: 0.62)
        _ = find(app, "assistant.input")
        capture("assistant-left")
        XCTAssertTrue(app.buttons["assistant.send"].waitForNonExistence(timeout: 3))
        tap(app, "assistant.close")
        tap(app, "tab.journal")
        tap(app, "funds")
        _ = find(app, "funds.unlock")
        capture("43-funds")
        XCTAssertFalse(app.buttons["add"].exists)
        tap(app, "funds.unlock")
        let amount = find(app, "funds.total")
        XCTAssertTrue(
            amount.label.contains("36,045") || amount.label.contains("36045"), "Unexpected amount \(amount.label)")
        capture("44-unlocked")
        tap(app, "funds.lock")
        _ = find(app, "tab.today")
    }
    @MainActor private func dragAndUndo(
        _ app: XCUIApplication, source: String, destination: String, artifact: String, undo: String = "undo"
    ) {
        let start = find(app, source)
        let last = find(app, destination)
        XCTAssertTrue(start.isHittable && last.isHittable)
        XCTAssertLessThan(start.frame.midY, last.frame.midY)
        let longList = artifact == "long-list-reorder" || artifact == "long-project-reorder"
        if longList {
            let a = start.frame, b = last.frame
            metrics52("DRAG", a.minX, a.minY, a.width, a.height, b.minX, b.minY,
                      b.width, b.height, CGFloat(app.keyboards.count))
        }
        let from = start.coordinate(withNormalizedOffset: CGVector(dx: 0.48, dy: 0.5))
        let to = last.coordinate(withNormalizedOffset: CGVector(dx: 0.48, dy: 0.82))
        let began = ProcessInfo.processInfo.systemUptime
        from.press(forDuration: 0.65, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0.2)
        let released = ProcessInfo.processInfo.systemUptime
        if longList { metrics52("PRESS", CGFloat(released - began)) }
        let undoButton = app.buttons[undo]
        XCTAssertTrue(undoButton.waitForExistence(timeout: 5))
        let moved: CGFloat, target: CGFloat
        if longList {
            // Inspect both rows in a single hierarchy, before tapping undo.
            // Separate live reads can cross the actual five-second lifetime.
            let time = ProcessInfo.processInfo.systemUptime
            guard let shot = try? app.snapshot() else { XCTFail("Missing reorder snapshot"); return }
            let frames = buttonFrames53(shot)
            let after = ProcessInfo.processInfo.systemUptime
            metrics52("MOVE", CGFloat(time - released), CGFloat(after - time),
                      CGFloat(frames[source]?.count ?? 0), CGFloat(frames[destination]?.count ?? 0),
                      CGFloat(frames[undo]?.count ?? 0))
            guard let a = frames[source]?.first, let b = frames[destination]?.first,
                  let button = frames[undo]?.first else { XCTFail("Missing moved task or undo"); return }
            XCTAssertEqual(frames[source]?.count, 1)
            XCTAssertEqual(frames[destination]?.count, 1)
            XCTAssertEqual(frames[undo]?.count, 1)
            moved = a.midY
            target = b.midY
            metrics52("PLACED", moved, target, button.minX, button.minY, button.width, button.height)
        } else {
            moved = start.frame.midY
            target = last.frame.midY
        }
        XCTAssertGreaterThan(moved, target)
        // Re-reading the entire tree and taking a screenshot on a busy
        // simulator can exceed the real five-second undo window.
        undoButton.tap()
        if longList { metrics52("UNDOTAP", CGFloat(ProcessInfo.processInfo.systemUptime - released)) }
        let restored = settledFrame(start).midY, neighbor = last.frame.midY
        metrics52("UNDO", moved, target, restored, neighbor)
        XCTAssertLessThan(restored, neighbor)
        capture(artifact + "-restored")
    }
    @MainActor func testDirectoryOrder() {
        let app = boot()
        tap(app, "tab.tasks")
        dragAndUndo(
            app, source: "folder.project.project-0", destination: "folder.project.project-2",
            artifact: "project-order")
        tap(app, "catalog.project")
        tap(app, "directory.1")
        dragAndUndo(app, source: "manage.area:area-0", destination: "manage.area:area-2", artifact: "area-order")
        tap(app, "directory.2")
        dragAndUndo(app, source: "manage.tag:tag-0", destination: "manage.tag:tag-1", artifact: "tag-order")
    }
    @MainActor func testPlanDatesAndDrop() {
        let app = boot()
        tap(app, "tab.tasks")
        tap(app, "list.upcoming")
        // Preview.json uses 2026-12-19. The 23rd has no items.
        let first = find(app, "task.group.date-2026-12-20")
        let empty = find(app, "task.group.date-2026-12-23")
        XCTAssertTrue(first.label.contains("明天"))
        let row = find(app, "task.todo-6")
        let original = row.frame.midY
        let dateEnd = first.frame.maxY
        row.tap()
        let card = find(app, "task.card")
        verifyPageEdges(card.frame, in: app)
        XCTAssertGreaterThanOrEqual(card.frame.minY, dateEnd + 9)
        capture("plan-first-card-below-date")
        dismissCard(app)
        XCTAssertEqual(row.frame.midY, original, accuracy: 2)
        let from = row.coordinate(withNormalizedOffset: CGVector(dx: 0.42, dy: 0.5))
        let to = empty.coordinate(withNormalizedOffset: CGVector(dx: 0.42, dy: 0.5))
        from.press(forDuration: 0.61, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0.12)
        _ = find(app, "undo")
        let moved = find(app, "task.todo-6").frame
        XCTAssertGreaterThan(moved.midY, empty.frame.maxY)
        XCTAssertLessThan(moved.midY, find(app, "task.group.date-2026-12-24").frame.minY)
        capture("plan-rescheduled")
        tap(app, "undo")
        XCTAssertEqual(find(app, "task.todo-6").frame.midY, original, accuracy: 2)
        app.swipeUp()
        _ = find(app, "task.group.month-2026-12")
        _ = find(app, "task.group.month-2027-01")
    }

    @MainActor func testArchiveNavigation49() {
        let app = boot(extraArguments: ["-Scene49", "archive"])
        let directoryY = find(app, "list.logbook").frame.midY
        tap(app, "list.logbook")
        let row = find(app, "task.archive-5")
        let startY = row.frame.midY
        let drag = app.coordinate(withNormalizedOffset: CGVector(dx: 0.64, dy: 0.70))
        drag.press(forDuration: 0.04, thenDragTo: drag.withOffset(CGVector(dx: 0, dy: -200)),
                   withVelocity: .slow, thenHoldForDuration: 0.35)
        let before = row.frame.midY
        XCTAssertLessThan(before, startY - 100)
        XCTAssertTrue(row.isHittable)
        tap(app, "task.archive-5")
        dismissCard(app)
        XCTAssertEqual(row.frame.midY, before, accuracy: 3)
        for _ in 0..<3 { app.swipeUp() }
        XCTAssertTrue(find(app, "back").isHittable)
        XCTAssertTrue(find(app, "assistant.open").isHittable)
        XCTAssertTrue(find(app, "add").isHittable)
        layoutEvidence("route-archive")
        tap(app, "back")
        XCTAssertEqual(find(app, "list.logbook").frame.midY, directoryY, accuracy: 3)
    }

    // The runner also drives isolated no-query controls after this method.
    // Real taps must leave the first row usable and let a swipe reveal further rows.
    @MainActor func testTaskRouteControls53() {
        let app = boot(extraArguments: ["-TaskRows52", "-TaskTiming52", "-RouteTrace53", "moves"])
        tap(app, "tab.tasks")
        for (entry, key) in [("list.inbox", "inbox"), ("list.logbook", "log")] {
            let directory = find(app, entry)
            let origin = settledFrame(directory)
            tap(app, entry)
            let row = find(app, "task.\(key)-0")
            XCTAssertTrue(row.isHittable)
            XCTAssertTrue(find(app, "check.\(key)-0").isHittable)
            app.swipeUp(velocity: .fast)
            XCTAssertFalse(row.exists && row.isHittable)
            let visible = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "task.\(key)-"))
                .allElementsBoundByIndex.first { $0.isHittable }
            XCTAssertNotNil(visible)
            XCTAssertNotEqual(visible?.identifier, "task.\(key)-0")
            tap(app, "back")
            let restored = find(app, entry)
            XCTAssertTrue(restored.isHittable)
            XCTAssertEqual(settledFrame(restored).midY, origin.midY, accuracy: 3)
            Thread.sleep(forTimeInterval: 1.7)
        }
    }

    @MainActor func testTaskRouteDarkLarge53() {
        let app = boot(extraArguments: ["-TaskRows52", "-UIPreferredContentSizeCategoryName",
                                        "UICTContentSizeCategoryAccessibilityXL"], dark: true)
        tap(app, "tab.tasks")
        for (entry, key) in [("list.inbox", "inbox"), ("list.today", "today"), ("list.logbook", "log")] {
            tap(app, entry)
            let id = "\(key)-0"
            let title = find(app, "task." + id)
            let check = find(app, "check." + id)
            let before = settledFrame(title)
            XCTAssertTrue(title.isHittable && check.isHittable)
            XCTAssertGreaterThanOrEqual(before.height, 44)
            XCTAssertGreaterThanOrEqual(check.frame.height, 44)
            XCTAssertEqual(check.frame.midY, before.midY, accuracy: 1)
            XCTAssertTrue(title.label.contains("样本 \(key) 0"))
            XCTAssertEqual(check.value as? String, key == "log" ? "已完成" : "未完成")
            XCTAssertFalse(app.buttons["selection.start"].exists)
            swipeToSelect(title)
            let selected = find(app, "selection.row." + id)
            XCTAssertTrue(selected.isSelected && selected.isHittable)
            XCTAssertEqual(find(app, "selection.count").label, "已选 1")
            tap(app, "selection.done")
            XCTAssertTrue(check.isEnabled && check.isHittable)
            XCTAssertEqual(settledFrame(title).midY, before.midY, accuracy: 1)
            tap(app, "back")
            XCTAssertTrue(find(app, "tab.tasks").isSelected)
        }
    }

    // A separate synthetic run measures the cost of asking the application
    // for an accessibility hierarchy. These queries are never inserted into
    // the matched navigation timing test. No hierarchy text is exported.
    @MainActor private func buttonFrames53(_ snapshot: any XCUIElementSnapshot) -> [String: [CGRect]] {
        var pending = [snapshot]
        var result: [String: [CGRect]] = [:]
        while let node = pending.popLast() {
            if node.elementType == .button && !node.identifier.isEmpty {
                result[node.identifier, default: []].append(node.frame)
            }
            pending.append(contentsOf: node.children)
        }
        return result
    }

    @MainActor func testTaskRouteLookups53() throws {
        let app = boot(extraArguments: ["-TaskRows52", "-InspectRoutes53"])
        tap(app, "tab.tasks")
        let entries = [("list.inbox", "inbox"), ("list.logbook", "log"),
                       ("list.today", "today"), ("list.someday", "")]
        metrics52("INSPECT", 1)
        for (i, item) in entries.enumerated() {
            let (entry, key) = item
            tap(app, entry)
            if key.isEmpty {
                XCTAssertTrue(find(app, "page.empty").exists)
            } else {
                XCTAssertTrue(find(app, "task.\(key)-0").isHittable)
                XCTAssertTrue(find(app, "check.\(key)-0").isHittable)
            }
            for turn in 0..<3 {
                let begin = ProcessInfo.processInfo.systemUptime
                let snapshot = try app.snapshot()
                let read = ProcessInfo.processInfo.systemUptime
                let frames = buttonFrames53(snapshot)
                let tasks = frames.keys.filter { $0.hasPrefix("task." + key + "-") }
                metrics52("LOOKUP", CGFloat(i), CGFloat(turn), CGFloat(read - begin),
                          CGFloat(ProcessInfo.processInfo.systemUptime - read), CGFloat(frames.count), CGFloat(tasks.count))
                if key.isEmpty {
                    XCTAssertFalse(frames.keys.contains { $0.hasPrefix("check.") })
                } else {
                    XCTAssertEqual(frames["task.\(key)-0"]?.count, 1)
                    XCTAssertEqual(frames["check.\(key)-0"]?.count, 1)
                    XCTAssertGreaterThan(tasks.count, 1)
                }
            }
            tap(app, "back")
            XCTAssertTrue(find(app, entry).isHittable)
        }
    }

    // Reuse every tap and assertion. Delay only the test process after the
    // tap returns, before even the project navigation retry can query AX.
    @MainActor private var deferQueries53 = false
    @MainActor func testTaskRouteDeferredQueries53() {
        deferQueries53 = true
        defer { deferQueries53 = false }
        testTaskPageTiming52()
    }

    // TASK_TIMING_TEST_BEGIN
    @MainActor func testTaskPageTiming52() {
        let app = boot(extraArguments: ["-TaskRows52", "-TaskTiming52"])
        tap(app, "tab.tasks")
        let routes = [("list.inbox", "inbox"), ("list.today", "today"),
                      ("list.logbook", "log"), ("folder.project.load", "project")]
        for (entry, key) in routes {
            for iteration in 0..<5 {
                tap(app, entry)
                let row = find(app, "task.\(key)-0")
                XCTAssertTrue(row.isHittable)
                if iteration == 4 && key == "inbox" {
                    for i in 0..<5 {
                        tap(app, "check.inbox-\(i)")
                        XCTAssertTrue(app.buttons["task.inbox-\(i)"].waitForNonExistence(timeout: 4))
                        XCTAssertTrue(find(app, "task.inbox-\(i + 1)").isHittable)
                    }
                }
                tap(app, "back")
                XCTAssertTrue(find(app, entry).exists)
            }
        }
        // The capture window includes the return transition after the last pop.
        Thread.sleep(forTimeInterval: 0.8)
    }
    // TASK_TIMING_TEST_END

    @MainActor func testLongDraftAnchor52() {
        let app = boot(extraArguments: ["-TaskRows52"])
        tap(app, "tab.tasks")
        // The first draft targets the beginning of a long group. The second
        // targets the ungrouped section below twelve other project sections.
        for entry in ["list.inbox", "folder.project.load"] {
            tap(app, entry)
            _ = find(app, "back")
            if entry == "list.inbox" {
                app.swipeUp(velocity: .fast)
                let first = app.buttons["task.inbox-0"]
                XCTAssertFalse(first.exists && first.isHittable)
            } else {
                XCTAssertTrue(find(app, "task.project-0").isHittable)
                let last = app.buttons["stage.none"]
                XCTAssertFalse(last.exists && last.isHittable)
            }
            tap(app, "add")
            let card = find(app, "task.card")
            let title = find(app, "task.title")
            XCTAssertTrue(title.isHittable)
            XCTAssertTrue(app.frame.contains(settledFrame(title)))
            XCTAssertTrue(find(app, "task.cancel").isHittable)
            tap(app, "task.cancel")
            XCTAssertTrue(card.waitForNonExistence(timeout: 4))
            tap(app, "back")
            XCTAssertTrue(find(app, entry).isHittable)
        }
    }

    @MainActor func testLongTaskListInteraction52() {
        let app = boot(extraArguments: ["-TaskRows52", "-TaskEditor52"])
        tap(app, "tab.tasks")
        tap(app, "list.inbox")
        let row = find(app, "task.inbox-0")
        let start = row.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5))
        let end = row.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.5))
        start.press(forDuration: 0.04, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.06)
        XCTAssertEqual(find(app, "selection.count").label, "已选 1")
        tap(app, "selection.all")
        XCTAssertEqual(find(app, "selection.count").label, "已选 120")
        app.swipeUp()
        // Keep the outside-save point between the navigation bar and the
        // expanded card, even if the first visible row is partially clipped.
        let checked = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'selection.row.inbox-'"))
            .allElementsBoundByIndex.first { $0.isHittable && $0.frame.midY > 280 && $0.frame.midY < 380 }
        guard let checked else { XCTFail("No visible selection after scroll"); return }
        XCTAssertTrue(checked.isSelected)
        XCTAssertNotEqual(checked.identifier, "selection.row.inbox-0")
        let target = checked.identifier.replacingOccurrences(of: "selection.row.", with: "task.")
        checked.tap()
        XCTAssertEqual(find(app, "selection.count").label, "已选 119")
        tap(app, "selection.done")
        let before = settledFrame(find(app, target))
        tap(app, target)
        let title = find(app, "task.title")
        title.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        title.typeText("Edited")
        XCTAssertTrue((title.value as? String)?.contains("Edited") == true)
        dismissCard(app, belowNavigation: true)
        let restored = find(app, target)
        XCTAssertTrue(restored.label.contains("Edited"))
        XCTAssertEqual(settledFrame(restored).midY, before.midY, accuracy: 2)
        // A recycled title after scrolling and keyboard dismissal must still
        // route to this task, not the one at the original window coordinate.
        swipeToSelect(restored)
        let selectionID = target.replacingOccurrences(of: "task.", with: "selection.row.")
        XCTAssertTrue(find(app, selectionID).isSelected)
        XCTAssertEqual(find(app, "selection.count").label, "已选 1")
        tap(app, "selection.done")
        XCTAssertEqual(settledFrame(find(app, target)).midY, before.midY, accuracy: 2)
        tap(app, "back")
        tap(app, "list.inbox")
        dragAndUndo(app, source: "task.inbox-0", destination: "task.inbox-2", artifact: "long-list-reorder")
    }

    @MainActor func testLongProjectInteraction52() {
        let app = boot(extraArguments: ["-TaskRows52"])
        tap(app, "tab.tasks")
        tap(app, "folder.project.load")
        XCTAssertTrue(find(app, "task.project-0").isHittable)
        tap(app, "project.sections")
        XCTAssertTrue(app.buttons["task.project-0"].waitForNonExistence(timeout: 3))
        XCTAssertTrue(find(app, "stage.h1").isHittable)
        tap(app, "project.sections")
        XCTAssertTrue(find(app, "task.project-0").isHittable)
        dragAndUndo(app, source: "task.project-0", destination: "task.project-2", artifact: "long-project-reorder")
        for _ in 0..<4 {
            if app.buttons["stage.h1"].exists && app.buttons["stage.h1"].isHittable { break }
            app.swipeUp()
        }
        // The first visible project row may be clipped by the navigation
        // bar. Leave a full hit target above the card for the outside tap.
        let barEnd = app.navigationBars.firstMatch.frame.maxY
        let visible = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'task.project-'"))
            .allElementsBoundByIndex.first { $0.isHittable && $0.frame.minY > barEnd + 100 && $0.frame.midY < 460 }
        guard let visible else { XCTFail("No project row after scroll"); return }
        let target = visible.identifier
        XCTAssertNotEqual(target, "task.project-0")
        let before = settledFrame(visible)
        metrics52("PROJECT", barEnd, before.minY, before.height)
        visible.tap()
        _ = find(app, "task.card")
        dismissCard(app, belowNavigation: true)
        XCTAssertEqual(settledFrame(find(app, target)).midY, before.midY, accuracy: 2)
        let current = find(app, target)
        let left = current.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.5))
        let right = current.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5))
        left.press(forDuration: 0.04, thenDragTo: right, withVelocity: .slow, thenHoldForDuration: 0.06)
        XCTAssertTrue(find(app, "schedule.evening").isHittable)
        tap(app, "panel.close")
        XCTAssertTrue(app.buttons["schedule.evening"].waitForNonExistence(timeout: 3))
        XCTAssertEqual(settledFrame(find(app, target)).midY, before.midY, accuracy: 2)
        tap(app, "back")
        XCTAssertTrue(find(app, "folder.project.load").exists)
    }

    private let directoryLists = [
        ("inbox", "收件箱"), ("today", "今天"), ("upcoming", "计划"),
        ("anytime", "随时"), ("someday", "某天"), ("logbook", "日志"),
    ]

    // Synthetic geometry only, in hundredths of a point. Do not log labels,
    // accessibility trees, identifiers, screenshots or test storage contents.
    private func metrics52(_ name: String, _ values: CGFloat...) {
        let points = values.map { $0.isFinite && abs($0) < 9999 ? String(Int(($0 * 100).rounded())) : "-999999" }
        print("D52 \(name) " + points.joined(separator: " "))
    }

    @MainActor private func checkTaskDirectoryRows(_ app: XCUIApplication, compactLargeText: Bool) {
        let width = compactLargeText ? 320 : app.frame.width
        let first = settledFrame(find(app, "list.inbox"))
        // Root cards use the home margins, distinct from detail pages.
        let left = (app.frame.width - width) / 2 + (width <= 360 ? 12 : 20) + 16
        let pixels = Pixels(app)
        // Measure visible ink without adding individual accessibility nodes to a single button.
        func ink(in row: CGRect, from start: CGFloat, to end: CGFloat) -> CGRect {
            guard row.height > 8, end > start else { return .null }
            let paper = pixels.rgb(row.minX + 27, row.midY)
            var bounds = CGRect.null
            for y in Int(row.minY + 4)..<Int(row.maxY - 4) {
                for x in Int(start)..<Int(end) {
                    let color = pixels.rgb(CGFloat(x), CGFloat(y))
                    if (0...2).contains(where: { abs(color[$0] - paper[$0]) > 45 }) {
                        bounds = bounds.union(CGRect(x: x, y: y, width: 1, height: 1))
                    }
                }
            }
            return bounds
        }
        XCTAssertEqual(pixels.rgb(left + 27, first.midY)[0] < 128, compactLargeText, "Expected dark compact fixture")
        let original = continueAfterFailure
        continueAfterFailure = true
        defer { continueAfterFailure = original }
        var nextY = first.minY
        for (key, title) in directoryLists {
            let button = find(app, "list." + key)
            let row = button.frame
            XCTAssertEqual(button.elementType, .button)
            XCTAssertTrue(button.isHittable && button.label.contains(title), key)
            XCTAssertEqual(row.minY, nextY, accuracy: 1, key)
            XCTAssertEqual(row.minX, left, accuracy: 1, key)
            XCTAssertEqual(row.maxX, app.frame.width - left, accuracy: 1, key)
            XCTAssertGreaterThanOrEqual(row.height + 0.000001, 46, key)
            nextY = row.maxY
            let icon = ink(in: row, from: left - 2, to: left + 25)
            let text = ink(in: row, from: left + 28, to: left + 126)
            let count = ink(in: row, from: row.maxX - 65, to: row.maxX - 17)
            let arrow = ink(in: row, from: row.maxX - 16, to: row.maxX)
            metrics52("DIR", row.minX, row.midY, row.maxX, row.height, icon.midX, icon.midY, icon.width,
                      icon.height, text.minX, text.midY, text.height, count.width, count.midY, arrow.midX, arrow.midY)
            XCTAssertEqual(icon.midX, left + 11, accuracy: 1.5, key)
            XCTAssertTrue((15...22).contains(max(icon.width, icon.height)), key)
            XCTAssertGreaterThan(min(icon.width, icon.height), 11, key)
            XCTAssertEqual(text.minX, left + 36, accuracy: 3, key) // Allow for glyph side bearings.
            XCTAssertGreaterThan(text.height, compactLargeText ? 18 : 11, key)
            XCTAssertEqual(arrow.midX, row.maxX - 6, accuracy: 1.5, key)
            XCTAssertEqual(!count.isNull, key == "inbox" || key == "today", key)
            for part in [icon, text, arrow] + (count.isNull ? [] : [count]) {
                XCTAssertEqual(part.midY, row.midY, accuracy: 2, key)
            }
        }
    }

    @MainActor func testTaskDirectoryRows() {
        let app = boot(extraArguments: ["-Scene49", "tasks"])
        checkTaskDirectoryRows(app, compactLargeText: false)
        for (index, entry) in directoryLists.enumerated() {
            let button = find(app, "list." + entry.0)
            let frame = settledFrame(button)
            // Exercise the icon, the empty middle and the trailing disclosure.
            let x: CGFloat = [0.03, 0.5, 0.98][index % 3]
            button.coordinate(withNormalizedOffset: CGVector(dx: x, dy: 0.5)).tap()
            _ = find(app, "page.list:" + entry.0)
            tap(app, "back")
            XCTAssertTrue(button.waitForExistence(timeout: 3))
            XCTAssertEqual(settledFrame(button).midY, frame.midY, accuracy: 2)
        }
        XCTAssertTrue(find(app, "folder.project.project-0").label.contains("产品发布"))
    }

    @MainActor func testTaskDirectoryCompactType() {
        let app = XCUIApplication()
        let store = UUID().uuidString
        app.launchArguments = [
            "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", "-ChaoXiScreens", "-TestStorage", store,
            "-Scene49", "tasks", "-CompactFixture", "-test.assistant." + store, "深色",
            "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityM",
        ]
        app.launch()
        checkTaskDirectoryRows(app, compactLargeText: true)
    }

    @MainActor func testTaskPageRoundTrips() {
        let app = boot()
        tap(app,"tab.tasks")
        for (id, page) in [("list.logbook", "logbook"), ("list.today", "today"), ("folder.project.project-0", "project")] {
            for repetition in 0..<2 {
                let before = find(app,id).frame
                tap(app,id)
                _ = find(app,"back")
                if repetition == 0 { layoutEvidence("route-" + page) }
                let start = app.coordinate(withNormalizedOffset:CGVector(dx:0.04,dy:0.46))
                start.press(forDuration:0.04,thenDragTo:start.withOffset(CGVector(dx:26,dy:1)),withVelocity:.slow,thenHoldForDuration:0.3)
                XCTAssertTrue(find(app,"back").isHittable)
                tap(app,"back")
                XCTAssertEqual(find(app,id).frame.midY,before.midY,accuracy:3)
            }
        }
    }

    @MainActor func testCenteredEmptyListAndReturnFromLeft() {
        let app = boot()
        tap(app, "tab.tasks")
        tap(app, "list.inbox")
        // A tap on the leftmost checkbox must still work inside the back gesture's start area.
        tap(app, "check.todo-5")
        let message = find(app, "page.empty")
        checkBrowseToolbar(app)
        let top = find(app, "back").frame.maxY
        let bottom = find(app, "add").frame.minY
        XCTAssertEqual(message.frame.midY, (top + bottom) / 2, accuracy: 24)
        capture("inbox-empty-centered")
        let start = app.coordinate(withNormalizedOffset: .zero).withOffset(
            CGVector(dx: 50, dy: app.frame.height * 0.47))
        start.press(forDuration: 0.04, thenDragTo: start.withOffset(CGVector(dx: app.frame.width * 0.54, dy: 4)))
        _ = find(app, "tab.tasks")
        let inbox = find(app, "list.inbox")
        XCTAssertTrue(inbox.isHittable)
        XCTAssertEqual(inbox.label, "收件箱", "No zero badge after completing the last item")
    }

    @MainActor func testTaskOrder() {
        let app = boot()
        tap(app, "today.all")
        dragAndUndo(app, source: "task.todo-0", destination: "task.todo-2", artifact: "task-order")
    }
    private let headerPages = [
        (tab: "tab.today", title: "今天", hero: "today.investment"),
        (tab: "tab.tasks", title: "待办", hero: "tasks.hero"),
        (tab: "tab.journal", title: "投资手记", hero: "market.chart"),
    ]

    @MainActor private func dragFeed(_ app: XCUIApplication, by distance: CGFloat, precise: Bool = false) {
        // Lift at zero velocity so a short drag can genuinely stop mid-travel.
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.52, dy: 0.52))
        start.press(forDuration: 0.04, thenDragTo: start.withOffset(CGVector(dx: 0, dy: distance)),
                    withVelocity: .slow, thenHoldForDuration: precise ? 0.8 : 0.32)
    }

    @MainActor private func middleOfHeaderTravel(
        _ app: XCUIApplication, hero: XCUIElement, origin: CGRect
    ) -> CGRect {
        dragFeed(app, by: -40, precise: true)
        let position = settledFrame(hero)
        let displacement = origin.minY - position.minY
        // A simulated pan can coast past the compact stop when movement
        // events coalesce. Measure actual card displacement independently.
        // Past the 34 pt collapse the card travels point for point.
        if displacement > 34 * 0.15 && displacement < 34 * 0.85 { return position }
        let scroll = displacement < 34 ? displacement * 64 / 34 : 64 + displacement - 34
        let delta = scroll - 32
        metrics52("POSITION", displacement, scroll, delta)
        // One measured correction to the input, including the pan dead zone.
        // The logo, heading and the required intermediate range are all
        // asserted separately at the resulting stationary position.
        dragFeed(app, by: delta + (delta < 0 ? -8 : 8), precise: true)
        return settledFrame(hero)
    }

    @MainActor private func checkRootInk(_ app: XCUIApplication, heading: XCUIElement, edge: CGFloat) {
        let frame = heading.frame
        // Include both margins in the native-resolution crop, so an
        // overcorrection to the left of the accessibility box fails too.
        let ink = Pixels.nativeInk(.title, in: frame.insetBy(dx: -4, dy: 0), app: app)
        XCTAssertGreaterThan(ink.width, frame.width * 0.7)
        XCTAssertEqual(frame.minX, edge, accuracy: 1)
        XCTAssertEqual(ink.minX, edge, accuracy: 1)
        print("ROOT LEFT \(heading.label) card=\(edge) layout=\(frame.minX) ink=\(ink.minX)")
    }

    @MainActor private func checkRootMark(
        _ app: XCUIApplication, heading: XCUIElement, mark: XCUIElement, origin: CGRect,
        cardEdge: CGFloat, progress: CGFloat, dark: Bool = false
    ) {
        let frame = settledFrame(mark)
        let diameter = 56 - 12 * progress
        let original = continueAfterFailure
        continueAfterFailure = true
        defer { continueAfterFailure = original }
        metrics52("ROOT", progress, frame.minY, frame.midY, frame.width, heading.frame.midY, heading.frame.height)
        XCTAssertEqual(frame.width, diameter, accuracy: 1)
        XCTAssertEqual(frame.height, diameter, accuracy: 1)
        XCTAssertGreaterThanOrEqual(min(frame.width, frame.height) + 0.000001, 44)
        XCTAssertEqual(frame.maxX, origin.maxX, accuracy: 0.5)
        XCTAssertEqual(frame.minY, origin.minY, accuracy: 0.5)
        XCTAssertEqual(frame.midY, heading.frame.midY, accuracy: 1)
        // Keep the original measured edge even when the card is off screen.
        checkRootInk(app, heading: heading, edge: cardEdge)
        XCTAssertTrue(mark.isHittable)
        XCTAssertEqual(app.buttons.matching(identifier: "settings").count, 1)
        let painted = Pixels.nativeInk(.brand(dark: dark), in: frame, app: app)
        let ink = painted.height
        metrics52("INK", progress, painted.width, ink, 32 - 10 * progress, painted.midX, painted.midY)
        XCTAssertEqual(ink, 32 - 10 * progress, accuracy: 2)
        // check-appearance integrates all 160 vector contours at 2x and 3x.
        // The extreme strokes are subpixel; high-contrast ink spans less than
        // the full 598.77-unit mathematical path verified separately there.
        let collapsedInk: CGFloat = 52.0 / 3.0
        let strongWidth = 26 + (collapsedInk - 26) * progress
        XCTAssertEqual(painted.width, strongWidth, accuracy: 1.5)
        let sync = find(app, "home.sync")
        XCTAssertTrue(sync.label.contains("连接异常"))
        XCTAssertEqual(app.buttons.matching(identifier: "home.sync").count, 1)
        XCTAssertTrue(sync.isHittable)
        XCTAssertGreaterThanOrEqual(min(sync.frame.width, sync.frame.height) + 0.000001, 44)
        XCTAssertFalse(sync.frame.intersects(frame))
        XCTAssertGreaterThanOrEqual(sync.frame.minX, heading.frame.maxX + 5)
        if progress == 0 {
            let hint = find(app, "home.subtitle")
            XCTAssertEqual(hint.frame.minX, heading.frame.minX, accuracy: 1)
            XCTAssertGreaterThan(hint.frame.minY, heading.frame.maxY)
            XCTAssertEqual(sync.frame.midY, hint.frame.midY, accuracy: 1)
            XCTAssertGreaterThanOrEqual(sync.frame.minX, hint.frame.maxX + 5)
        } else if progress == 1 {
            XCTAssertFalse(app.staticTexts["home.subtitle"].exists)
            XCTAssertEqual(sync.frame.midY, heading.frame.midY, accuracy: 1)
            XCTAssertEqual(sync.frame.minX - heading.frame.maxX, 8, accuracy: 2)
        }
        print("ROOT HEADER progress=\(progress) title=\(heading.frame) button=\(frame) ink=\(ink) sync=\(sync.frame)")
    }

    @MainActor private func exerciseRootHeader(_ index: Int) {
        let app = boot(extraArguments: ["-TestHomeSync", "-TestHomeSyncIssue", "-TestRootScroll"])
        let page = headerPages[index]
        if index != 0 { tap(app, page.tab) }
        let heading = homeHeading(app, page.title)
        let mark = find(app, "settings")
        let hero = find(app, page.hero)
        let scroll = app.scrollViews.containing(.any, identifier: page.hero).firstMatch
        XCTAssertTrue(scroll.waitForExistence(timeout: 4))
        let initial = settledFrame(mark)
        let title = heading.frame, card = hero.frame
        metrics52("MOTION", initial.minY, title.minX, title.midY, card.minX, card.minY, card.maxX)
        let margin: CGFloat = app.frame.width <= 360 ? 12 : 20
        XCTAssertEqual(app.frame.maxX - initial.maxX, margin, accuracy: 1)
        XCTAssertEqual(title.minX - app.frame.minX, margin, accuracy: 1)
        XCTAssertEqual(card.minX, title.minX, accuracy: 1)
        XCTAssertEqual(card.maxX, initial.maxX, accuracy: 1)
        XCTAssertEqual(card.minY - initial.minY, 90, accuracy: 1)
        checkRootMark(app, heading: heading, mark: mark, origin: initial, cardEdge: card.minX, progress: 0)

        let middle = middleOfHeaderTravel(app, hero: hero, origin: card)
        // Independent observable: the first card travels 34pt over 64pt
        // of scrolling. Do not infer progress from the logo under test.
        let fraction = (card.minY - middle.minY) / 34
        metrics52("MOTION", fraction, middle.minY, mark.frame.width)
        XCTAssertGreaterThan(fraction, 0.15)
        XCTAssertLessThan(fraction, 0.85)
        checkRootMark(app, heading: heading, mark: mark, origin: initial, cardEdge: card.minX, progress: fraction)
        XCTAssertEqual(heading.frame.height, title.height * (1 - 0.2 * fraction), accuracy: 2)
        let paused = mark.frame
        mark.tap()
        XCTAssertTrue(find(app, "settings.外观与主题").isHittable)
        checkRootSafeArea(app, initial: initial)
        XCTAssertFalse(app.buttons["settings"].exists)
        XCTAssertFalse(app.staticTexts["home.title"].exists)
        tap(app, "back")
        XCTAssertTrue(find(app, page.tab).isSelected)
        XCTAssertEqual(settledFrame(mark), paused)
        XCTAssertEqual(hero.frame.minY, middle.minY, accuracy: 1)
        dragFeed(app, by: 22, precise: true)
        let reversed = (card.minY - settledFrame(hero).minY) / 34
        metrics52("MOTION", reversed, hero.frame.minY, mark.frame.width)
        XCTAssertLessThan(reversed, fraction)
        XCTAssertGreaterThanOrEqual(reversed, 0)
        checkRootMark(app, heading: heading, mark: mark, origin: initial, cardEdge: card.minX, progress: reversed)

        dragFeed(app, by: -108)
        checkRootMark(app, heading: heading, mark: mark, origin: initial, cardEdge: card.minX, progress: 1)
        XCTAssertEqual(heading.frame.height, title.height * 0.8, accuracy: 2)
        let collapsed = mark.frame
        let sync = find(app, "home.sync")
        sync.tap()
        XCTAssertTrue(app.staticTexts["同步与数据"].waitForExistence(timeout: 4))
        XCTAssertFalse(app.buttons["home.sync"].exists)
        tap(app, "back")
        XCTAssertEqual(settledFrame(mark), collapsed)
        XCTAssertTrue(find(app, page.tab).isSelected)
        app.swipeUp(velocity: .fast)
        checkRootMark(app, heading: heading, mark: mark, origin: initial, cardEdge: card.minX, progress: 1)
        mark.tap()
        _ = find(app, "settings.外观与主题")
        tap(app, "back")
        XCTAssertEqual(settledFrame(mark), collapsed)
        for _ in 0..<5 where mark.frame.width < 55 { app.swipeDown(velocity: .fast) }
        checkRootMark(app, heading: heading, mark: mark, origin: initial, cardEdge: card.minX, progress: 0)
        XCTAssertEqual(settledFrame(hero).minY, card.minY, accuracy: 1)
        dragFeed(app, by: 145)
        XCTAssertEqual(settledFrame(mark), initial)
        XCTAssertEqual(hero.frame.minY, card.minY, accuracy: 1)
        checkRootInk(app, heading: heading, edge: hero.frame.minX)
        app.swipeUp()
        XCTAssertEqual(settledFrame(mark), collapsed)
        let next = headerPages[(index + 1) % headerPages.count]
        tap(app, next.tab)
        let nextHeading = homeHeading(app, next.title)
        XCTAssertEqual(settledFrame(find(app, "settings")), initial)
        XCTAssertEqual(find(app, next.hero).frame.minY, card.minY, accuracy: 1)
        checkRootInk(app, heading: nextHeading, edge: find(app, next.hero).frame.minX)
    }

    @MainActor func testTodayRootHeaderMotion() { exerciseRootHeader(0) }
    @MainActor func testTasksRootHeaderMotion() { exerciseRootHeader(1) }
    @MainActor func testInvestmentRootHeaderMotion() { exerciseRootHeader(2) }

    @MainActor private func checkRootSafeArea(_ app: XCUIApplication, initial: CGRect) {
        // Scroll content extends underneath the status bar. The top edge of
        // the standard inline navigation bar starts at the safe area instead.
        let bar = settledFrame(app.navigationBars.firstMatch)
        let back = find(app, "back")
        print("ROOT SAFE bar=\(bar) button=\(initial)")
        XCTAssertGreaterThan(bar.minY, app.frame.minY)
        XCTAssertEqual(bar.minY, back.frame.minY, accuracy: 1)
        XCTAssertEqual(initial.minY - bar.minY, 16, accuracy: 1)
    }

    // Run on a second non-Island model, at its native viewport width.
    @MainActor func testCompactPhoneHeaderAndTasks52() {
        let app = boot(extraArguments: ["-TestHomeSync", "-TestHomeSyncIssue", "-TestRootScroll"])
        XCTAssertTrue((375...390).contains(app.frame.width))
        for page in headerPages {
            tap(app, page.tab)
            let title = homeHeading(app, page.title)
            let mark = find(app, "settings")
            let initial = settledFrame(mark)
            let scroll = app.scrollViews.containing(.any, identifier: page.hero).firstMatch
            XCTAssertTrue(scroll.waitForExistence(timeout: 4))
            XCTAssertEqual(mark.label, "设置")
            let edge = find(app, page.hero).frame.minX
            checkRootMark(app, heading: title, mark: mark, origin: initial, cardEdge: edge, progress: 0)
            app.swipeUp()
            checkRootMark(app, heading: title, mark: mark, origin: initial, cardEdge: edge, progress: 1)
            for _ in 0..<5 where mark.frame.width < 55 { app.swipeDown(velocity: .fast) }
            checkRootMark(app, heading: title, mark: mark, origin: initial, cardEdge: edge, progress: 0)
            mark.tap()
            _ = find(app, "settings.外观与主题")
            checkRootSafeArea(app, initial: initial)
            tap(app, "back")
            XCTAssertEqual(settledFrame(mark), initial)
        }
        tap(app, "tab.tasks")
        let today = find(app, "list.today")
        let before = settledFrame(today)
        XCTAssertTrue(today.label.contains("今天"))
        XCTAssertTrue(today.isHittable)
        today.tap()
        checkBrowseToolbar(app)
        let first = find(app, "task.header-task-0")
        XCTAssertTrue(first.isHittable)
        swipeToSelect(first)
        XCTAssertTrue(find(app, "selection.row.header-task-0").isSelected)
        tap(app, "selection.done")
        tap(app, "back")
        XCTAssertEqual(settledFrame(today).midY, before.midY, accuracy: 2)
    }

    @MainActor func testRootHeaderLargeTypeDarkAndNarrow() {
        let app = boot(extraArguments: ["-TestHomeSync", "-TestHomeSyncIssue", "-TestRootScroll",
            "-CompactFixture", "-OpaqueFixture", "-UIPreferredContentSizeCategoryName",
            "UICTContentSizeCategoryAccessibilityXL"], dark: true)
        for page in headerPages {
            tap(app, page.tab)
            let title = homeHeading(app, page.title)
            let mark = find(app, "settings"), initial = settledFrame(mark)
            let left = app.frame.midX - 160
            XCTAssertEqual(title.frame.minX - left, 12, accuracy: 1)
            let edge = find(app, page.hero).frame.minX
            XCTAssertEqual(left + 320 - initial.maxX, 12, accuracy: 1)
            checkRootMark(app, heading: title, mark: mark, origin: initial, cardEdge: edge, progress: 0, dark: true)
            app.swipeUp()
            checkRootMark(app, heading: title, mark: mark, origin: initial, cardEdge: edge, progress: 1, dark: true)
            mark.tap()
            _ = find(app, "settings.外观与主题")
            tap(app, "back")
            XCTAssertTrue(find(app, page.tab).isSelected)
            XCTAssertEqual(settledFrame(mark).width, 44, accuracy: 1)
            for _ in 0..<5 where mark.frame.width < 55 { app.swipeDown(velocity: .fast) }
            dragFeed(app, by: 145)
            XCTAssertEqual(settledFrame(mark), initial)
            checkRootInk(app, heading: title, edge: find(app, page.hero).frame.minX)
        }
    }

    @MainActor func testRootHeaderShortContentAndHealthyStatus() {
        for args in [[], ["-TestRootScroll"]] {
            let app = boot(extraArguments: ["-TestHomeSync"] + args)
            for page in headerPages {
                tap(app, page.tab)
                let mark = find(app, "settings"), initial = settledFrame(mark)
                XCTAssertEqual(initial.width, 56, accuracy: 1)
                XCTAssertTrue(find(app, "home.sync").label.contains("已同步"))
                XCTAssertFalse(app.staticTexts["连接异常"].exists)
                app.swipeUp()
                if !args.isEmpty {
                    XCTAssertEqual(settledFrame(mark).width, 44, accuracy: 1)
                    XCTAssertFalse(app.buttons["home.sync"].exists)
                    XCTAssertFalse(app.staticTexts["home.subtitle"].exists)
                }
                for _ in 0..<5 where mark.frame.width < 55 { app.swipeDown(velocity: .fast) }
                dragFeed(app, by: 145)
                XCTAssertEqual(settledFrame(mark), initial)
                XCTAssertTrue(find(app, "home.sync").isHittable)
                XCTAssertTrue(find(app, "home.subtitle").exists)
            }
            app.terminate()
        }
    }

    @MainActor func testTodayHeadingAndTabTrack260() {
        let app = boot(extraArguments: ["-Scene49", "today"])
        let mark = find(app, "settings")
        let origin = settledFrame(mark)
        let header = homeHeading(app, "今天")
        let large = settledFrame(header)
        XCTAssertEqual(large.midY, origin.midY, accuracy: 1)
        XCTAssertEqual(app.frame.maxX - origin.maxX, 20, accuracy: 1)
        XCTAssertEqual(origin.width, 56, accuracy: 1)
        XCTAssertEqual(origin.height, 56, accuracy: 1)
        XCTAssertEqual(find(app, "home.subtitle").frame.minX, header.frame.minX, accuracy: 1)
        app.swipeUp()
        XCTAssertLessThan(settledFrame(header).height, large.height)
        XCTAssertEqual(mark.frame.minY, origin.minY, accuracy: 0.5)
        XCTAssertEqual(mark.frame.maxX, origin.maxX, accuracy: 0.5)
        XCTAssertEqual(mark.frame.midY, header.frame.midY, accuracy: 1)
        XCTAssertEqual(mark.frame.width, 44, accuracy: 1)
        XCTAssertFalse(app.staticTexts["home.subtitle"].exists)
        app.swipeDown()
        XCTAssertEqual(settledFrame(header).midY, origin.midY, accuracy: 1)
        XCTAssertEqual(mark.frame, origin)
        let today = find(app, "tab.today"), tasks = find(app, "tab.tasks")
        @MainActor func center(_ element: XCUIElement) -> XCUICoordinate {
            element.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        }
        center(tasks).press(forDuration: 0.15, thenDragTo: center(tasks).withOffset(CGVector(dx: 0, dy: -66)))
        XCTAssertTrue(today.isSelected)
        center(today).press(forDuration: 0.15, thenDragTo: center(tasks))
        XCTAssertTrue(tasks.wait(for: \.isSelected, toEqual: true, timeout: 4))
        for target in ["assistant.open", "add"] {
            center(tasks).press(forDuration: 0.15, thenDragTo: center(find(app, target)))
            XCTAssertTrue(tasks.isSelected)
            XCTAssertTrue(today.isHittable)
            XCTAssertFalse(app.descendants(matching: .any)["assistant.input"].exists)
            XCTAssertFalse(app.descendants(matching: .any)["task.card"].exists)
        }
    }

    @MainActor private func checkBrowseToolbar(_ app: XCUIApplication, folder: Bool = false) {
        let trailing = find(app, folder ? "folder.menu" : "filter")
        let rect = settledFrame(trailing)
        let bar = app.navigationBars.firstMatch
        let back = find(app, "back")
        let title = find(app, folder ? "folder.title" : "task.page.title")
        metrics52("TITLE", bar.frame.midX, title.frame.minX, title.frame.midX, title.frame.maxX,
                  back.frame.maxX, rect.minX)
        XCTAssertTrue(trailing.isHittable && back.isHittable)
        XCTAssertEqual(rect.midY, back.frame.midY, accuracy: 2)
        XCTAssertLessThan(bar.frame.maxX - rect.midX, 64)
        // The folder text is preceded by a 15–18 pt icon and a 5 pt gap.
        XCTAssertEqual(title.frame.midX, bar.frame.midX + (folder ? 11 : 0), accuracy: 3)
        if !folder {
            let box = title.frame.insetBy(dx: -14, dy: -3).intersection(bar.frame)
            let pair = Pixels.nativeInk(.title, in: box, app: app)
            metrics52("CENTER", bar.frame.midX, pair.minX, pair.midX, pair.maxX, pair.height)
            XCTAssertGreaterThan(pair.width, 32)
            XCTAssertEqual(pair.midX, bar.frame.midX, accuracy: 3)
        }
        XCTAssertLessThan(title.frame.maxX, rect.minX)
        XCTAssertGreaterThan(title.frame.minX, back.frame.maxX)
        XCTAssertEqual(app.descendants(matching: .any).matching(identifier: "selection.start").count, 0)
        XCTAssertFalse(bar.buttons["多选"].exists)
        XCTAssertFalse(app.buttons["selection.done"].exists)
        XCTAssertFalse(app.buttons["selection.all"].exists)
        // No second trailing control, even if it has no label or is disabled.
        let extras = bar.buttons.allElementsBoundByIndex.filter {
            $0.frame.midX > title.frame.maxX && $0.frame.maxX <= rect.minX
        }
        XCTAssertTrue(extras.isEmpty)
    }

    @MainActor private func exerciseListSelection(_ route: String) {
        let app = boot()
        tap(app, "tab.tasks")
        let entry = find(app, route)
        for _ in 0..<5 where !entry.isHittable {
            if entry.frame.midY < app.frame.midY { app.swipeDown() } else { app.swipeUp() }
        }
        tap(app, route)
        let folder = route.hasPrefix("folder.")
        checkBrowseToolbar(app, folder: folder)
        // Probe the former button position for a transparent hit region as well.
        let trailing = find(app, folder ? "folder.menu" : "filter")
        trailing.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0.5))
            .withOffset(CGVector(dx: -26, dy: 0)).tap()
        XCTAssertFalse(app.buttons["selection.done"].exists)
        XCTAssertTrue(trailing.isHittable)

        let buttons = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "task.todo-"))
        XCTAssertTrue(buttons.firstMatch.waitForExistence(timeout: 4))
        guard let first = buttons.allElementsBoundByIndex.first(where: { $0.isHittable }) else {
            XCTFail("No selectable task in \(route)")
            return
        }
        let id = String(first.identifier.dropFirst("task.".count))
        let row = app.buttons["task." + id]
        let check = app.buttons["check." + id]
        XCTAssertTrue(row.exists && check.exists)
        let completed = check.value as? String
        XCTAssertEqual(completed, route == "list.logbook" ? "已完成" : "未完成")
        let y = settledFrame(row).midY
        swipeToSelect(row)
        let circle = find(app, "selection.row." + id)
        XCTAssertTrue(circle.isSelected && circle.isHittable)
        XCTAssertFalse(trailing.exists)
        XCTAssertFalse(check.isEnabled)
        XCTAssertEqual(settledFrame(row).midY, y, accuracy: 0.5)
        XCTAssertEqual(find(app, "selection.count").label, "已选 1")
        let bulk = ["selection.time", "selection.move", "selection.delete", "selection.more"]
        for key in bulk { XCTAssertTrue(find(app, key).isEnabled) }
        tap(app, "selection.row." + id)
        XCTAssertFalse(circle.isSelected)
        XCTAssertEqual(find(app, "selection.count").label, "已选 0")
        for key in bulk { XCTAssertFalse(find(app, key).isEnabled) }
        tap(app, "selection.all")
        XCTAssertTrue(circle.isSelected)
        XCTAssertEqual(find(app, "selection.all").label, "取消全选")
        tap(app, "selection.all")
        XCTAssertEqual(find(app, "selection.count").label, "已选 0")
        tap(app, "selection.row." + id)
        tap(app, "selection.done")
        checkBrowseToolbar(app, folder: folder)
        XCTAssertFalse(circle.exists)
        XCTAssertTrue(check.isEnabled)
        XCTAssertEqual(check.value as? String, completed)
        XCTAssertEqual(settledFrame(row).midY, y, accuracy: 0.5)
        tap(app, "back")
        XCTAssertTrue(find(app, "tab.tasks").isSelected)
        XCTAssertFalse(app.buttons["selection.done"].exists)
    }

    @MainActor func testSelectionInbox() { exerciseListSelection("list.inbox") }
    @MainActor func testSelectionToday() { exerciseListSelection("list.today") }
    @MainActor func testSelectionUpcoming() { exerciseListSelection("list.upcoming") }
    @MainActor func testSelectionAnytime() { exerciseListSelection("list.anytime") }
    @MainActor func testSelectionSomeday() { exerciseListSelection("list.someday") }
    @MainActor func testSelectionLogbook() { exerciseListSelection("list.logbook") }
    @MainActor func testSelectionProject() { exerciseListSelection("folder.project.project-0") }
    @MainActor func testSelectionArea() { exerciseListSelection("folder.area.area-0") }
    @MainActor func testSelectionTag() { exerciseListSelection("folder.tag.tag-0") }

    @MainActor func testSelectionTodayPreview() {
        let app = boot()
        swipeToSelect(find(app, "home.task.todo-0"))
        XCTAssertTrue(find(app, "selection.row.todo-0").isSelected)
        XCTAssertEqual(find(app, "selection.count").label, "已选 1")
        tap(app, "selection.done")
        checkBrowseToolbar(app)
        XCTAssertEqual(find(app, "check.todo-0").value as? String, "未完成")
        tap(app, "back")
        XCTAssertTrue(find(app, "tab.tasks").isSelected)
    }

    @MainActor func testFilterAndPureSelection260() {
        let app = boot()
        tap(app, "today.all")
        checkBrowseToolbar(app)
        let filter = find(app, "filter")
        let back = find(app, "back")
        let baseline = settledFrame(filter)
        print("D51 FILTER \(baseline) back \(back.frame)")
        continueAfterFailure = true
        XCTAssertEqual(baseline.width, 44, accuracy: 1)
        XCTAssertEqual(filter.frame.height, 44, accuracy: 1)
        XCTAssertEqual(filter.frame.midY, back.frame.midY, accuracy: 1)
        continueAfterFailure = false
        filter.tap()
        tap(app, "filter.project:project-0")
        let strip = find(app, "filter.current")
        XCTAssertTrue(strip.label.contains("产品发布"))
        print("D51 ACTIVE FILTER \(filter.frame)")
        continueAfterFailure = true
        XCTAssertEqual(filter.frame.width, 44, accuracy: 1)
        XCTAssertEqual(filter.frame.height, 44, accuracy: 1)
        XCTAssertEqual(filter.frame.midY, baseline.midY, accuracy: 1)
        continueAfterFailure = false
        let row = find(app, "task.todo-0"), check = find(app, "check.todo-0")
        let second = find(app, "task.todo-1")
        let y = settledFrame(row).midY, nextY = settledFrame(second).midY
        let completion = check.value as? String
        XCTAssertEqual(completion, "未完成")
        checkBrowseToolbar(app)
        swipeToSelect(row)
        XCTAssertTrue(find(app, "selection.row.todo-0").isSelected)
        XCTAssertEqual(find(app, "selection.count").label, "已选 1")
        XCTAssertEqual(settledFrame(row).midY, y, accuracy: 0.5)
        XCTAssertEqual(settledFrame(second).midY, nextY, accuracy: 0.5)
        tap(app, "selection.row.todo-0")
        XCTAssertEqual(find(app, "selection.count").label, "已选 0")
        XCTAssertEqual(settledFrame(row).midY, y, accuracy: 0.5)
        XCTAssertEqual(settledFrame(second).midY, nextY, accuracy: 0.5)
        XCTAssertFalse(check.isEnabled)
        check.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertEqual(find(app, "selection.count").label, "已选 0")
        tap(app, "selection.row.todo-0")
        XCTAssertEqual(check.value as? String, completion)
        XCTAssertEqual(find(app, "selection.count").label, "已选 1")
        tap(app, "selection.delete")
        XCTAssertTrue(app.alerts.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "共 3 项")).firstMatch
            .waitForExistence(timeout: 3))
        app.alerts.buttons["取消"].tap()
        XCTAssertTrue(find(app, "selection.row.todo-0").isSelected)
        tap(app, "selection.all")
        XCTAssertEqual(find(app, "selection.all").label, "取消全选")
        tap(app, "selection.all")
        XCTAssertEqual(find(app, "selection.count").label, "已选 0")
        tap(app, "selection.all")
        tap(app, "selection.more")
        tap(app, "selection.clear")
        XCTAssertEqual(find(app, "selection.count").label, "已选 0")
        tap(app, "selection.done")
        checkBrowseToolbar(app)
        XCTAssertTrue(strip.exists)
        XCTAssertEqual(settledFrame(row).midY, y, accuracy: 0.5)
        XCTAssertEqual(settledFrame(second).midY, nextY, accuracy: 0.5)
        XCTAssertEqual(check.value as? String, completion)
        tap(app, "filter.clear")
        XCTAssertTrue(strip.waitForNonExistence(timeout: 3))
        XCTAssertEqual(filter.value as? String, "全部")
        checkBrowseToolbar(app)

        // Repeat the corrected gestures here so this focused run needs no
        // unrelated order/stock screenshots from testSwipeAndOrder.
        let normal = settledFrame(row)
        let left = row.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.5))
        let right = row.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5))
        left.press(forDuration: 0.04, thenDragTo: right, withVelocity: .slow, thenHoldForDuration: 0.06)
        XCTAssertTrue(find(app, "schedule.evening").isHittable)
        XCTAssertFalse(app.buttons["selection.done"].exists)
        tap(app, "panel.close")
        XCTAssertEqual(settledFrame(row).midY, normal.midY, accuracy: 0.5)
        right.press(forDuration: 0.04, thenDragTo: left, withVelocity: .slow, thenHoldForDuration: 0.06)
        XCTAssertTrue(find(app, "selection.row.todo-0").isSelected)
        XCTAssertFalse(app.descendants(matching: .any)["schedule.evening"].exists)
        XCTAssertEqual(settledFrame(row).midY, normal.midY, accuracy: 0.5)
        tap(app, "selection.done")
        checkBrowseToolbar(app)
        let edge = app.coordinate(withNormalizedOffset: .zero).withOffset(
            CGVector(dx: 16, dy: settledFrame(row).midY - app.frame.minY))
        edge.press(forDuration: 0.04, thenDragTo: edge.withOffset(CGVector(dx: app.frame.width * 0.7, dy: 0)))
        // openList switches to the Tasks tab before pushing Today. A single
        // edge pop must expose that directory without scheduling this row.
        XCTAssertTrue(find(app, "list.today").isHittable)
        XCTAssertTrue(find(app, "tab.tasks").isSelected)
        XCTAssertTrue(row.waitForNonExistence(timeout: 3))
        XCTAssertTrue(filter.waitForNonExistence(timeout: 3))
        XCTAssertFalse(app.descendants(matching: .any)["schedule.evening"].exists)
        XCTAssertFalse(app.buttons["selection.done"].exists)
        tap(app, "tab.today")
        XCTAssertTrue(find(app, "today.all").isHittable)
    }

    @MainActor func testSwipeAndOrder() {
        let app = boot()
        tap(app, "tab.tasks")
        tap(app, "list.today")
        let task = find(app, "task.todo-0")
        // Send one real horizontal stroke inside the settled row. Its endpoints
        // stay outside the system back-swipe strip and off the checkbox.
        let frame = settledFrame(task)
        XCTAssertTrue(task.isHittable)
        let left = task.coordinate(withNormalizedOffset: CGVector(dx: 0.20, dy: 0.5))
        let right = task.coordinate(withNormalizedOffset: CGVector(dx: 0.80, dy: 0.5))
        XCTAssertGreaterThan(frame.minX + frame.width * 0.20, 56)
        XCTAssertGreaterThan(frame.width * 0.60, 104)
        left.press(forDuration: 0.04, thenDragTo: right, withVelocity: .slow, thenHoldForDuration: 0.06)
        let evening = find(app, "schedule.evening")
        XCTAssertTrue(evening.isHittable)
        capture("swipe-time")
        tap(app, "panel.close")
        XCTAssertTrue(evening.waitForNonExistence(timeout: 3))
        XCTAssertEqual(settledFrame(task).midY, frame.midY, accuracy: 1)
        XCTAssertTrue(task.isHittable)
        right.press(forDuration: 0.04, thenDragTo: left, withVelocity: .slow, thenHoldForDuration: 0.06)
        _ = find(app, "selection.time")
        XCTAssertFalse(evening.exists)
        XCTAssertEqual(settledFrame(task).midY, frame.midY, accuracy: 0.5)
        XCTAssertTrue(find(app, "selection.row.todo-0").isSelected)
        capture("swipe-select")
        tap(app, "selection.done")
        tap(app, "back")
        tap(app, "tab.journal")
        dragAndUndo(
            app, source: "stock.stock-0", destination: "stock.stock-2", artifact: "company-order",
            undo: "undo.order")
    }
    @MainActor func testDirectorySwipeAndProtection() {
        let app = boot()
        tap(app, "tab.tasks")
        XCTAssertTrue(find(app, "list.today").label.contains("今天"))
        let project = find(app, "folder.project.project-0")
        project.swipeRight()
        _ = find(app, "swipe.status")
        XCTAssertFalse(app.descendants(matching: .any)["swipe.visibility"].exists)
        tap(app, "swipe.edit")
        tap(app, "group.cancel")
        project.swipeLeft()
        _ = find(app, "swipe.delete")
        find(app, "list.today").coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertFalse(app.buttons["swipe.delete"].exists)
        XCTAssertTrue(project.isHittable)
        tap(app, "catalog.project")
        for (index, id) in ["project:project-0", "area:area-0", "tag:tag-0"].enumerated() {
            tap(app, "directory." + String(index))
            let row = find(app, "manage." + id)
            row.swipeLeft()
            if index > 0 { XCTAssertFalse(app.buttons["swipe.more"].exists) }
            tap(app, "swipe.delete")
            _ = find(app, "folder.confirm")
            tap(app, "folder.cancel")
            XCTAssertTrue(row.isHittable)
            row.swipeRight()
            tap(app, "swipe.edit")
            XCTAssertFalse(app.staticTexts["上级标签"].exists)
            tap(app, "group.cancel")
        }
    }
    // D: the background is intentionally hidden from VoiceOver while editing.
    // Compare its visible text pixels instead of exposing inactive controls to tests.
    @MainActor private func textPixels(_ rect: CGRect) throws -> [UInt8] {
        let screen = XCUIScreen.main.screenshot().image
        let region = rect.applying(CGAffineTransform(scaleX: screen.scale, y: screen.scale)).integral
        let image = try XCTUnwrap(screen.cgImage?.cropping(to: region))
        var bytes = [UInt8](repeating: 0, count: image.width * image.height)
        try bytes.withUnsafeMutableBytes { (buffer: UnsafeMutableRawBufferPointer) in
            let context = try XCTUnwrap(CGContext(
                data: buffer.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8,
                bytesPerRow: image.width, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
        return bytes
    }
    @MainActor func testDProjectCardPreservesHeaderAndNote() throws {
        let app = boot()
        tap(app, "tab.tasks")
        tap(app, "folder.project.project-0")
        let notes = find(app, "folder.notes")
        let title = find(app, "folder.title")
        XCTAssertTrue(title.waitForExistence(timeout: 3))
        XCTAssertEqual(title.label, "产品发布")
        XCTAssertTrue(notes.label.contains("核对样品"))
        let titleRect = title.frame
        let noteRect = notes.frame.insetBy(dx: 0, dy: 5)
        let original = try [titleRect, noteRect].map { try textPixels($0) }
        for id in ["task.todo-1", "task.todo-0"] {
            let row = find(app, id)
            let y = row.frame.midY
            // The editor intentionally hides the underlying list from VoiceOver.
            // Preserve all three rendered states for pixel registration and check
            // that the next group, its controls and the following row all return.
            let adjacent = id == "task.todo-0"
                ? ["stage.section-1", "stage.menu.section-1", "check.todo-1", "task.todo-1"] : []
            let resting = adjacent.map { find(app, $0).frame }
            if !adjacent.isEmpty { layoutEvidence("b50-project-before") }
            if id == "task.todo-1" { XCTAssertTrue(row.label.contains("联系供应商")) }
            tap(app, id)
            let card = find(app, "task.card")
            capture("D-project-" + id)
            XCTAssertGreaterThanOrEqual(card.frame.minY, noteRect.maxY)
            verifyInlineTitle(app)
            if !adjacent.isEmpty {
                print("D50 PROJECT_ROWS before=\(resting) editor=\(card.frame)")
                layoutEvidence("b50-project-expanded")
            }
            XCTAssertTrue(card.frame.contains(find(app, "task.owner").frame))
            for (index, rect) in [titleRect, noteRect].enumerated() {
                let pixels = try textPixels(rect)
                let old = original[index]
                guard pixels.count == old.count else { return XCTFail("Screen scale changed") }
                let text = old.indices.filter { old[$0] < 185 }
                XCTAssertGreaterThan(text.count, 30)
                let matched = text.filter { abs(Int(old[$0]) - Int(pixels[$0])) < 24 }
                XCTAssertGreaterThan(matched.count, text.count * 8 / 10)
            }
            dismissCard(app)
            XCTAssertEqual(find(app, id).frame.midY, y, accuracy: 2)
            if !adjacent.isEmpty {
                _ = settledFrame(find(app, adjacent[0]))
                for (key, frame) in zip(adjacent, resting) {
                    let restored = find(app, key).frame
                    XCTAssertEqual(restored.midY, frame.midY, accuracy: 1, key)
                    XCTAssertEqual(restored.midX, frame.midX, accuracy: 1, key)
                }
                layoutEvidence("b50-project-restored")
            }
        }
        tap(app, "task.todo-1")
        let field = find(app, "task.notes")
        field.tap()
        field.typeText(String(repeating: "Long note for scrolling. ", count: 12))
        let card = find(app, "task.card")
        XCTAssertGreaterThanOrEqual(card.frame.minY, noteRect.maxY)
        if app.keyboards.firstMatch.exists {
            XCTAssertLessThanOrEqual(card.frame.maxY, app.keyboards.firstMatch.frame.minY + 2)
        }
        card.swipeUp()
        XCTAssertTrue(find(app, "task.deadline").isHittable)
        dismissCard(app)
        tap(app, "task.todo-1")
        let savedField = find(app, "task.notes")
        XCTAssertTrue((savedField.value as? String)?.contains("Long note") == true)
        savedField.tap()
        savedField.typeText("OutsideSave")
        // A single tap outside must save even while the notes field is focused.
        XCTAssertTrue(find(app, "task.card").exists)
        dismissCard(app)
        tap(app, "task.todo-1")
        let current = find(app, "task.notes").value as? String
        XCTAssertTrue(current?.contains("Long note") == true)
        XCTAssertTrue(current?.contains("OutsideSave") == true)
        dismissCard(app)
        let tail = find(app, "task.todo-15")
        for _ in 0..<3 where !tail.isHittable { app.swipeUp() }
        XCTAssertTrue(tail.isHittable)
        let tailY = tail.frame.midY
        tail.tap()
        let tailCard = settledFrame(find(app, "task.card"))
        let move = find(app, "selection.move").frame
        layoutEvidence("project-edit")
        print("D49 TAIL \(tailCard) MOVE \(move)")
        XCTAssertGreaterThanOrEqual(tailCard.minY, titleRect.maxY)
        XCTAssertLessThan(tailCard.maxY, move.minY)
        dismissCard(app)
        XCTAssertEqual(find(app, "task.todo-15").frame.midY, tailY, accuracy: 2)
    }
    @MainActor func testDCatalogModes() {
        let app = boot()
        tap(app, "tab.tasks")
        tap(app, "catalog.project")
        _ = find(app, "status.project-0")
        let project = find(app, "manage.project:project-0")
        project.swipeRight()
        _ = find(app, "swipe.edit")
        XCTAssertFalse(app.descendants(matching: .any)["swipe.status"].exists)
        tap(app, "swipe.edit")
        tap(app, "group.cancel")
        tap(app, "catalog.edit")
        XCTAssertFalse(app.buttons["status.project-0"].exists)
        project.swipeRight()
        _ = find(app, "swipe.status")
        XCTAssertFalse(app.buttons["swipe.edit"].exists)
        outside(app)
        project.coordinate(withNormalizedOffset: CGVector(dx: 0.94, dy: 0.5)).tap()
        tap(app, "group.cancel")
        for (index, key) in [(1, "area:area-0"), (2, "tag:tag-0")] {
            tap(app, "directory." + String(index))
            tap(app, "catalog.edit")
            let row = find(app, "manage." + key)
            row.swipeRight()
            XCTAssertFalse(app.buttons["swipe.edit"].exists)
            tap(app, "manage." + key)
            tap(app, "group.cancel")
            row.swipeLeft()
            tap(app, "swipe.delete")
            tap(app, "folder.cancel")
        }
    }
    @MainActor func testDPickerDragDoesNotReorder() {
        let app = boot()
        @MainActor func verify(_ a: String, _ b: String) {
            let first = find(app, a)
            let second = find(app, b)
            XCTAssertLessThan(first.frame.midY, second.frame.midY)
            let from = first.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            let to = second.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.85))
            from.press(forDuration: 0.65, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0.2)
            XCTAssertFalse(app.buttons["undo"].exists)
            XCTAssertLessThan(first.frame.midY, second.frame.midY)
        }
        tap(app, "today.all")
        let filter = find(app, "filter")
        let deadline = Date().addingTimeInterval(4)
        while filter.frame.maxX > app.frame.maxX && Date() < deadline { Thread.sleep(forTimeInterval: 0.05) }
        XCTAssertLessThanOrEqual(filter.frame.maxX, app.frame.maxX)
        tap(app, "filter")
        let first = find(app, "filter.project:project-0"), second = find(app, "filter.project:project-1")
        XCTAssertLessThan(first.frame.midY, second.frame.midY)
        first.tap()
        XCTAssertTrue(first.waitForNonExistence(timeout: 3))
        XCTAssertTrue(find(app, "filter.current").label.contains("产品发布"))
        tap(app, "filter")
        XCTAssertLessThan(find(app, "filter.project:project-0").frame.midY,
                          find(app, "filter.project:project-1").frame.midY)
        XCTAssertFalse(app.buttons["undo"].exists)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.04, dy: 0.92)).tap()
        XCTAssertTrue(first.waitForNonExistence(timeout: 3))
        XCTAssertTrue(find(app, "filter.current").label.contains("产品发布"))
        tap(app, "filter.clear")
        XCTAssertEqual(find(app, "filter").value as? String, "全部")
        verifyChat(app)
        tap(app, "add")
        tap(app, "task.owner")
        verify("owner.project.project-0", "owner.project.project-1")
        tap(app, "panel.close")
        tap(app, "task.tags")
        verify("tag.tag-0", "tag.tag-1")
        find(app, "tag.tag-0").swipeRight()
        tap(app, "swipe.edit")
        tap(app, "group.cancel")
        tap(app, "tag.tag-0")
        tap(app, "panel.close")
        let card = find(app, "task.card")
        tap(app, "task.cancel")
        let discard = app.alerts.buttons["放弃修改"]
        if discard.waitForExistence(timeout: 1) {
            discard.tap()
            XCTAssertTrue(discard.waitForNonExistence(timeout: 3))
        }
        XCTAssertTrue(card.waitForNonExistence(timeout: 3))
        swipeToSelect(find(app, "task.todo-0"))
        tap(app, "selection.more")
        tap(app, "batch.tags")
        verify("tag.tag-0", "tag.tag-1")
        tap(app, "panel.close")
        tap(app, "selection.done")
    }
    // Keep both ends of the single stroke on the row's title. The default
    // XCTest fling can cross the native navigation and checkbox gesture areas.
    @MainActor private func swipeToSelect(_ row: XCUIElement) {
        let frame = settledFrame(row)
        XCTAssertTrue(row.isHittable)
        XCTAssertGreaterThan(frame.minX + 0.20 * frame.width, 56)
        XCTAssertGreaterThan(0.60 * frame.width, 104)
        let start = row.coordinate(withNormalizedOffset: CGVector(dx: 0.80, dy: 0.5))
        let end = row.coordinate(withNormalizedOffset: CGVector(dx: 0.20, dy: 0.5))
        print("D50 SELECT_SWIPE row=\(frame) distance=\(0.60 * frame.width)")
        start.press(forDuration: 0.04, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.06)
    }

    @MainActor func testDBatchRequiresExplicitTarget() {
        let app = boot()
        tap(app, "tab.tasks")
        tap(app, "folder.project.project-0")
        let row = find(app, "task.todo-0")
        XCTAssertTrue(row.wait(for: \.isHittable, toEqual: true, timeout: 5))
        swipeToSelect(row)
        // The single-task editor also has a Move button. Wait for the bulk toolbar and selection.
        XCTAssertTrue(find(app, "selection.done").isEnabled)
        XCTAssertTrue(app.staticTexts["已选 1"].waitForExistence(timeout: 5))
        XCTAssertTrue(find(app, "selection.time").isEnabled)
        tap(app, "selection.move")
        XCTAssertFalse(find(app, "batch.commit").isEnabled)
        tap(app, "batch.project.project-0")
        XCTAssertFalse(find(app, "batch.commit").isEnabled)
        tap(app, "batch.section.section-0")
        XCTAssertFalse(find(app, "batch.commit").isEnabled)
        tap(app, "batch.reset")
        tap(app, "batch.inbox")
        XCTAssertTrue(find(app, "batch.target").label.contains("收件箱"))
        XCTAssertTrue(find(app, "batch.commit").isEnabled)
        tap(app, "batch.reset")
        tap(app, "batch.unassigned")
        XCTAssertEqual(find(app, "batch.target").label, "无归属")
        tap(app, "panel.close")
        tap(app, "selection.row.todo-1")
        tap(app, "selection.move")
        XCTAssertFalse(find(app, "batch.commit").isEnabled)
        tap(app, "batch.project.project-0")
        tap(app, "batch.section.none")
        XCTAssertTrue(find(app, "batch.target").label.contains("未分组"))
        tap(app, "batch.reset")
        tap(app, "batch.project.project-1")
        tap(app, "batch.section.section-1")
        XCTAssertTrue(find(app, "batch.target").label.contains("个人成长 · 作品整理"))
        XCTAssertTrue(find(app, "batch.impact").label.contains("2 项"))
        tap(app, "batch.commit")
        _ = find(app, "undo")
        XCTAssertFalse(app.buttons["task.todo-0"].exists)
        XCTAssertFalse(app.buttons["task.todo-1"].exists)
        tap(app, "undo")
        tap(app, "task.todo-0")
        tap(app, "selection.move")
        _ = find(app, "owner.project.project-0")
        XCTAssertTrue(find(app, "owner.inbox").isEnabled)
        XCTAssertFalse(app.buttons["batch.commit"].exists)
        tap(app, "panel.close")
        dismissCard(app)
    }

    @MainActor func testProjectCalendarAndCardTools() {
        let app = boot()
        tap(app, "tab.tasks")
        verifyChat(app)
        tap(app, "catalog.project")
        tap(app, "add")
        let field = find(app, "project.deadline")
        XCTAssertTrue(field.label.contains("未设置"))
        field.tap()
        tap(app, "project.date.cancel")
        XCTAssertTrue(field.label.contains("未设置"))
        field.tap()
        tap(app, "project.date.today")
        XCTAssertFalse(field.label.contains("未设置"))
        field.tap()
        tap(app, "project.date.clear")
        XCTAssertTrue(field.label.contains("未设置"))
        tap(app, "group.cancel")
        tap(app, "back")
        tap(app, "folder.project.project-0")
        tap(app, "project.sections")
        XCTAssertFalse(app.buttons["task.todo-0"].exists)
        XCTAssertFalse(app.buttons["stage.add.section-0"].exists)
        tap(app, "project.sections")
        let target = find(app, "stage.section-0")
        let from = find(app, "add").coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        from.press(forDuration: 0.05, thenDragTo: target.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)))
        let card = find(app, "task.card")
        let owner = find(app, "task.owner")
        XCTAssertTrue((owner.value as? String)?.contains("资料准备") == true)
        XCTAssertTrue(card.frame.contains(owner.frame))
        XCTAssertFalse(app.descendants(matching: .any)["task.location"].exists)
        tap(app, "task.owner")
        _ = find(app, "owner.project.project-0")
        tap(app, "panel.close")
        tap(app, "task.cancel")
        XCTAssertTrue(find(app, "task.todo-0").exists)
    }
    @MainActor func testChecklistLiftAndOutsideSave() {
        let app = boot()
        let titleEnd = find(app, "today.section.title").frame.maxY
        tap(app, "home.task.todo-0")
        let editor = find(app, "task.card").frame
        verifyInlineTitle(app)
        verifyPageEdges(editor, in: app, root: true)
        XCTAssertGreaterThanOrEqual(editor.minY, titleEnd + 9)
        let first = find(app, "check.handle.child-0-0")
        let second = find(app, "check.handle.child-0-1")
        let field = find(app, "checklist.child-0-0")
        verifyChecklistIndent(app, field: field)
        // ChecklistLift moves only after crossing the destination midpoint.
        let start = first.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let end = second.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.8))
        start.press(forDuration: 0.65, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.2)
        XCTAssertGreaterThan(first.frame.midY, second.frame.midY)
        verifyChecklistIndent(app, field: field)
        dismissCard(app)
        tap(app, "home.task.todo-0")
        XCTAssertGreaterThan(find(app, "check.handle.child-0-0").frame.midY,
                             find(app, "check.handle.child-0-1").frame.midY)
    }
    // I: investment forms and visibility
    @MainActor func testInvestmentSearchAndTradeRevision() {
        let app = boot()
        tap(app, "today.records")
        tap(app, "section.reviews")
        tap(app, "records.find")
        _ = find(app, "records.cancel")
        XCTAssertFalse(app.buttons["records.find"].exists)
        tap(app, "records.cancel")
        _ = find(app, "records.find")
        XCTAssertTrue(find(app, "section.reviews").isSelected)
        tap(app, "record.entry:record-0")
        XCTAssertTrue(find(app, "reader.edit").label.contains("编辑"))
        XCTAssertFalse(app.buttons["补交割"].exists)
        tap(app, "back")
        tap(app, "back")
        tap(app, "tab.journal")
        tap(app, "stock.stock-0")
        tap(app, "section.trades")
        verifyChat(app)
        tap(app, "back")
        openTrade(app)
        let price = find(app, "trade.price")
        if !find(app, "trade.sample").isHittable { price.swipeUp() }
        tap(app, "trade.sample")
        tap(app, "editor.save")
        _ = find(app, "trade.revise")
        XCTAssertFalse(app.buttons["editor.cancel"].exists)
        XCTAssertEqual(find(app, "editor.save").label, "确认保存")
        tap(app, "trade.revise")
        XCTAssertEqual(find(app, "trade.price").value as? String, "28")
        tap(app, "editor.cancel")
    }

    @MainActor func testInvestmentMarketAndVisibility() {
        let app = boot()
        tap(app, "tab.journal")
        verifyChat(app)
        tap(app, "add")
        let editor = find(app, "editor.form")
        let form = find(app, "editor.surface").frame
        capture("company-form-safe-area")
        verifyPageEdges(form, in: app)
        verifyPageEdges(editor.scrollViews.firstMatch.frame, in: app)
        XCTAssertEqual(find(app, "editor.cancel").frame.minX, form.minX + 12, accuracy: 2)
        XCTAssertEqual(find(app, "editor.save").frame.maxX, form.maxX - 12, accuracy: 2)
        if app.frame.width == 430 && app.frame.height == 932 {
            XCTAssertEqual(form.minY - app.frame.minY, 83, accuracy: 3)
        }
        tap(app, "company.manual")
        XCTAssertFalse(app.buttons["newKind.1"].exists)
        tap(app, "company.market.1")
        XCTAssertEqual(find(app, "company.currency").value as? String, "HKD")
        tap(app, "company.market.3")
        XCTAssertEqual(find(app, "company.currency").value as? String, "HKD")
        tap(app, "editor.cancel")
        find(app, "stock.stock-2").swipeRight()
        tap(app, "swipe.edit")
        tap(app, "company.hide")
        tap(app, "editor.save")
        let gone = NSPredicate(format: "exists == false")
        let hidden = XCTNSPredicateExpectation(predicate: gone, object: app.buttons["stock.stock-2"])
        XCTAssertEqual(XCTWaiter.wait(for: [hidden], timeout: 3), .completed)
        tap(app, "tab.today")
        tap(app, "settings")
        let tracking = find(app, "settings.公司管理")
        for _ in 0..<4 where !tracking.isHittable { app.swipeUp() }
        tap(app, "settings.公司管理")
        tap(app, "track.hidden")
        tap(app, "track.restore.stock-2")
        let restored = XCTNSPredicateExpectation(predicate: gone, object: app.buttons["track.restore.stock-2"])
        XCTAssertEqual(XCTWaiter.wait(for: [restored], timeout: 3), .completed)
        tap(app, "track.hidden")
        _ = find(app, "track.edit.stock-2")
        tap(app, "back")
        tap(app, "settings.投资工具")
        XCTAssertTrue(app.staticTexts["添加第一组观测"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["tools.new"].exists)
        XCTAssertFalse(app.buttons["add"].exists)
        tap(app, "study.compose")
        _ = find(app, "tool.name")
        tap(app, "editor.cancel")
    }

    @MainActor func testPeriodAndCompanyActions() {
        let app = boot()
        tap(app, "tab.journal")
        tap(app, "period.day")
        XCTAssertEqual(find(app, "period.title").label, "单日证券盈亏")
        XCTAssertTrue(find(app, "period.value").label.contains("¥"))
        XCTAssertEqual(find(app, "period.date").label, "2026-12-18")
        XCTAssertEqual(find(app, "period.day.state").label, "暂无日内走势")
        tap(app, "period.3")
        XCTAssertEqual(find(app, "period.title").label, "本年收益率")
        XCTAssertFalse(app.staticTexts["period.day.state"].exists)
        XCTAssertTrue(find(app, "period.3").isSelected)
        let stock = find(app, "stock.stock-0")
        stock.swipeRight()
        _ = find(app, "swipe.trade")
        _ = find(app, "swipe.plan")
        tap(app, "swipe.edit")
        tap(app, "editor.cancel")
        stock.swipeLeft()
        tap(app, "swipe.delete")
        XCTAssertFalse(app.buttons["stock.confirm"].exists)
        tap(app, "stock.cancel")
        XCTAssertTrue(stock.isHittable)
        tap(app, "holding.1")
        find(app, "stock.stock-3").swipeLeft()
        _ = find(app, "swipe.tracking")
        _ = find(app, "swipe.delete")
    }
    @MainActor func testSourceAndPlans() {
        let app = boot()
        XCTAssertFalse(app.buttons["today.proposals"].exists)
        tap(app, "settings")
        XCTAssertFalse(app.buttons["settings.从思源创建"].exists)
        tap(app, "back")
        tap(app, "tab.journal")
        verifyChat(app)
        tap(app, "add")
        _ = find(app, "company.lookup")
        capture("50-stock-create")
        tap(app, "company.manual")
        _ = find(app, "company.name")
        tap(app, "editor.cancel")
    }
}
