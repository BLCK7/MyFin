import XCTest

/// Walks every screen, sheet and main button of MyFin on the simulator and saves a screenshot of each step to
/// `$SIMULATOR_HOST_HOME/uishots` (collected by CI). Failures are recorded but the walk continues, so one run shows
/// everything that is wrong.
final class MyFinUITests: XCTestCase {
    private var app: XCUIApplication!
    private var shotIndex = 0
    private var prefix = "x"

    private static let shotsDir: URL = {
        let home = ProcessInfo.processInfo.environment["SIMULATOR_HOST_HOME"] ?? NSTemporaryDirectory()
        let url = URL(fileURLWithPath: home).appendingPathComponent("uishots")
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()

    override func setUp() {
        continueAfterFailure = true
        app = XCUIApplication()
    }

    // MARK: Helpers

    private func shot(_ name: String) {
        let s = XCUIScreen.main.screenshot()
        shotIndex += 1
        let file = Self.shotsDir.appendingPathComponent(String(format: "%@-%02d-%@.png", prefix, shotIndex, name))
        try? s.pngRepresentation.write(to: file)
        let a = XCTAttachment(screenshot: s)
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    /// First element of the query that can actually be tapped (other tabs keep their views alive but hidden).
    /// Lowest y a tap can safely land on. The floating "Operatsiya qo'shish" capsule (and the tab bar beside or
    /// below it) covers the bottom of every tab screen; XCTest reports only its label's frame, so keep a margin.
    /// Under a sheet the capsule is not hittable and nothing covers the sheet's bottom.
    private func bottomLimit() -> CGFloat {
        let h = app.windows.firstMatch.frame.height
        let screen = h > 300 ? h : 874
        let acc = app.buttons["accessoryAdd"]
        if acc.exists && acc.isHittable {
            let f = acc.frame
            if f.height > 0 && f.minY > screen * 0.6 { return f.minY - 26 }
        }
        return screen - 30
    }

    private func debugDump(_ query: XCUIElementQuery, _ what: String) {
        var lines = ["DEBUG \(what): limit=\(bottomLimit()) window=\(app.windows.firstMatch.frame)"]
        let acc = app.buttons["accessoryAdd"]
        lines.append("  accessory exists=\(acc.exists) hittable=\(acc.exists && acc.isHittable) frame=\(acc.exists ? acc.frame : .zero)")
        let bar = app.tabBars.firstMatch
        lines.append("  tabbar exists=\(bar.exists) frame=\(bar.exists ? bar.frame : .zero)")
        for i in 0..<min(query.count, 8) {
            let e = query.element(boundBy: i)
            lines.append("  [\(i)] \(e.elementType.rawValue) '\(e.label.prefix(40))' exists=\(e.exists) hittable=\(e.exists && e.isHittable) frame=\(e.exists ? e.frame : .zero)")
        }
        print(lines.joined(separator: "\n"))
    }

    private func hittable(_ query: XCUIElementQuery, timeout: TimeInterval, maxScrolls: Int = 5) -> XCUIElement? {
        let start = Date()
        let end = start.addingTimeInterval(timeout)
        var scrolls = 0
        while true {
            let n = min(query.count, 25)
            let limit = bottomLimit()
            for i in 0..<n {
                let e = query.element(boundBy: i)
                if e.exists && e.isHittable && e.frame.midY < limit && e.frame.midY > 50 { return e }
            }
            if Date() >= end { return nil }
            // Give the screen a moment to appear, then scroll: lazy lists keep off-screen rows out of the tree.
            // The loop always checks once more after the last scroll.
            if Date().timeIntervalSince(start) > 1.5 && scrolls < maxScrolls {
                app.swipeUp()
                scrolls += 1
            } else {
                usleep(400_000)
            }
        }
    }

    @discardableResult
    private func tap(_ query: XCUIElementQuery, _ what: String, timeout: TimeInterval = 6, maxScrolls: Int = 5,
                     file: StaticString = #filePath, line: UInt = #line) -> Bool {
        guard let e = hittable(query, timeout: timeout, maxScrolls: maxScrolls) else {
            debugDump(query, what)
            XCTFail("Topilmadi: \(what)", file: file, line: line)
            shot("MISSING-\(what.replacingOccurrences(of: " ", with: "_"))")
            return false
        }
        e.tap()
        return true
    }

    @discardableResult
    private func tap(_ element: XCUIElement, _ what: String, timeout: TimeInterval = 6,
                     file: StaticString = #filePath, line: UInt = #line) -> Bool {
        guard element.waitForExistence(timeout: timeout), element.isHittable else {
            XCTFail("Topilmadi: \(what)", file: file, line: line)
            shot("MISSING-\(what.replacingOccurrences(of: " ", with: "_"))")
            return false
        }
        element.tap()
        return true
    }

    private func buttons(_ label: String) -> XCUIElementQuery {
        app.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@", label))
    }

    private func button(_ label: String) -> XCUIElement { buttons(label).firstMatch }

    private func exactButtons(_ label: String) -> XCUIElementQuery {
        app.buttons.matching(NSPredicate(format: "label == %@", label))
    }

    private func texts(_ label: String) -> XCUIElementQuery {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS[c] %@", label))
    }

    /// Closes the number pad / keyboard with the "Tayyor" key above it.
    private func hideKeyboard() {
        let done = app.buttons["Tayyor"]
        if done.exists && done.isHittable { done.tap(); sleep(1) }
    }

    private func visible(_ label: String) -> Bool {
        let q = texts(label)
        for i in 0..<min(q.count, 25) where q.element(boundBy: i).isHittable { return true }
        return false
    }

    private func tab(_ name: String) {
        // A scrolled screen collapses the tab bar to the current tab's icon; tapping it brings all tabs back.
        for _ in 0..<4 {
            let b = app.tabBars.buttons[name]
            if b.exists && b.isHittable { b.tap(); sleep(1); return }
            let all = app.tabBars.buttons
            var tapped = false
            for i in 0..<min(all.count, 6) where all.element(boundBy: i).isHittable {
                all.element(boundBy: i).tap()
                tapped = true
                break
            }
            if !tapped { app.swipeDown() }
            sleep(1)
        }
        tap(app.tabBars.buttons[name], "tab \(name)")
        sleep(1)
    }

    private func back() {
        let b = app.navigationBars.buttons.element(boundBy: 0)
        if b.waitForExistence(timeout: 3) { b.tap() } else { app.swipeRight() }
        sleep(1)
    }

    private func closeSheet(_ label: String = "Bekor") {
        let q = exactButtons(label)
        var done = false
        for i in 0..<min(q.count, 10) where q.element(boundBy: i).isHittable {
            q.element(boundBy: i).tap()
            done = true
            break
        }
        if !done { app.swipeDown(velocity: .fast) }
        sleep(1)
    }

    private func typePIN(_ pin: String) {
        for d in pin {
            let key = app.buttons[String(d)].firstMatch
            if key.waitForExistence(timeout: 3) { key.tap() } else { XCTFail("PIN tugmasi yo'q: \(d)") }
        }
    }

    private func launchDemo() {
        app.launchArguments = ["-uitest", "-uitest-demo"]
        app.launch()
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 15), "Asosiy ekran ochilmadi")
        sleep(2)
    }

    // MARK: Flows

    func test01Onboarding() {
        prefix = "a-onboarding"
        app.launchArguments = ["-uitest"]
        app.launch()
        sleep(2)
        shot("welcome")
        sleep(2)
        // The first tap can land while the welcome screen is still animating in; retry until the next page shows.
        for _ in 0..<3 {
            tap(button("Boshlash"), "Boshlash")
            if app.textFields.firstMatch.waitForExistence(timeout: 3) { break }
        }
        let name = app.textFields.firstMatch
        if name.waitForExistence(timeout: 4) {
            name.tap()
            name.typeText("Saminov")
        }
        shot("profile")
        tap(button("Davom etish"), "Davom etish 1")
        sleep(1)
        let cash = app.textFields.firstMatch
        if cash.waitForExistence(timeout: 4) {
            cash.tap()
            cash.typeText("250000")
        }
        shot("cash")
        tap(button("Davom etish"), "Davom etish 2")
        sleep(1)
        shot("cards")
        if button("Karta qo'shish").waitForExistence(timeout: 3) && button("Karta qo'shish").isHittable {
            button("Karta qo'shish").tap()
            sleep(1)
            shot("card-form")
            let fields = app.textFields
            if fields.count > 2 {
                fields.element(boundBy: 1).tap(); fields.element(boundBy: 1).typeText("TBC")
                hideKeyboard()
                fields.element(boundBy: 2).tap(); fields.element(boundBy: 2).typeText("7758")
                hideKeyboard()
            }
            shot("card-form-filled")
            if exactButtons("Qo'shish").firstMatch.exists { exactButtons("Qo'shish").firstMatch.tap() } else { closeSheet() }
            sleep(1)
            shot("cards-added")
        }
        tap(button("Davom etish"), "Davom etish 3")
        sleep(1)
        shot("debts")
        tap(button("Davom etish"), "Davom etish 4")
        sleep(1)
        shot("security")
        tap(button("PIN-kod o'rnatish"), "PIN o'rnatish")
        sleep(1)
        shot("pin-new")
        typePIN("135790")
        sleep(1)
        shot("pin-confirm")
        typePIN("135790")
        sleep(2)
        shot("pin-done")
        let notif = app.switches.matching(NSPredicate(format: "label CONTAINS[c] %@", "Eslatmalar")).firstMatch
        if notif.exists, (notif.value as? String) == "1" { notif.tap() }
        tap(button("Tayyor"), "Tayyor")
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 10), "Onboarding'dan keyin asosiy ekran chiqmadi")
        sleep(2)
        shot("home-after-onboarding")
    }

    func test02MainScreens() {
        prefix = "b-main"
        launchDemo()
        shot("dashboard")
        app.swipeUp()
        sleep(1)
        shot("dashboard-scrolled")
        app.swipeUp()
        sleep(1)
        shot("dashboard-bottom")

        tab("Operatsiyalar")
        shot("transactions")
        tap(texts("Korzinka"), "Korzinka operatsiyasi")
        sleep(1)
        shot("tx-editor")
        closeSheet()

        tab("Hisoblar")
        shot("accounts")
        tap(texts("•••• 7758"), "Visa kartasi")
        sleep(1)
        shot("account-detail")
        tap(button("Tahrirlash"), "Hisobni tahrirlash")
        sleep(1)
        shot("account-editor")
        closeSheet()
        tap(button("To'g'rilash"), "Balansni to'g'rilash")
        sleep(1)
        shot("account-adjust-alert")
        closeSheet("Bekor")
        back()

        tab("Qarzlar")
        shot("debts")
        tap(buttons("Menga qarzdor"), "Menga qarzdor segmenti")
        sleep(1)
        shot("debts-owed-to-me")
        tap(texts("Ali"), "Ali qarzi")
        sleep(1)
        shot("debt-detail")
        back()
    }

    func test03AddOperationAndCapture() {
        prefix = "c-add"
        launchDemo()
        tap(button("Operatsiya qo'shish"), "Operatsiya qo'shish")
        sleep(1)
        shot("new-tx")
        let amount = app.textFields.firstMatch
        if amount.waitForExistence(timeout: 4) {
            amount.tap()
            amount.typeText("12500")
        }
        if app.keyboards.firstMatch.exists {
            XCTAssertTrue(app.buttons["Tayyor"].exists, "Klaviaturada “Tayyor” tugmasi yo'q")
        }
        hideKeyboard()
        tap(texts("Kafe va restoran"), "Kafe kategoriyasi")
        shot("new-tx-filled")
        // With the number pad open, the shop and note fields stay above it.
        amount.tap()
        sleep(1)
        let kb = app.keyboards.firstMatch
        if kb.exists {
            shot("new-tx-keyboard")
            for prefix in ["Do'kon", "Izoh"] {
                let f = app.descendants(matching: .any)
                    .matching(NSPredicate(format: "placeholderValue BEGINSWITH %@", prefix)).firstMatch
                XCTAssertTrue(f.exists, "\(prefix) maydoni topilmadi")
                if f.exists {
                    XCTAssertLessThan(f.frame.maxY, kb.frame.minY + 1, "\(prefix) maydoni raqam klaviaturasi ostida qoldi")
                }
            }
            // "Tayyor" closes the pad; then the rest of the form scrolls.
            hideKeyboard()
            XCTAssertFalse(app.keyboards.firstMatch.exists, "“Tayyor” raqam klaviaturasini yopmadi")
            for _ in 0..<2 { app.swipeUp() }
            sleep(1)
            shot("new-tx-after-done")
        }
        tap(button("Saqlash"), "Saqlash")
        sleep(2)
        tab("Operatsiyalar")
        XCTAssertNotNil(hittable(texts("Kafe va restoran"), timeout: 5), "Yangi operatsiya ro'yxatda yo'q")
        shot("tx-list-after-add")

        tap(app.buttons["Chekni skanerlash"], "QR tugmasi")
        sleep(2)
        shot("qr-sheet")
        closeSheet("Yopish")

        tap(app.buttons["Skrinshotdan qo'shish"], "Skrinshot tugmasi")
        sleep(3)
        shot("photo-picker")
        let cancel = app.buttons["Cancel"].exists ? app.buttons["Cancel"] : app.buttons["Close"]
        if cancel.waitForExistence(timeout: 3) { cancel.tap() } else { app.swipeDown(velocity: .fast) }
        sleep(1)
        shot("photo-sheet-idle")
        closeSheet("Yopish")
    }

    func test04MoreSections() {
        prefix = "d-more"
        launchDemo()
        tab("Ko'proq")
        shot("more")
        for title in ["Tahlil", "Limitlar", "Jamg'arma", "Doimiy to'lovlar", "Kategoriyalar", "Valyuta kurslari"] {
            if tap(texts(title), title) {
                sleep(1)
                shot(title.replacingOccurrences(of: " ", with: "_").replacingOccurrences(of: "'", with: ""))
                back()
            }
        }
        tap(texts("Kartalarni avtomatik kuzatish"), "Avtomatizatsiya")
        sleep(1)
        shot("automation")
        app.swipeUp()
        shot("automation-2")
        tap(exactButtons("Sinash"), "Sinash", timeout: 40, maxScrolls: 14)
        sleep(1)
        app.swipeUp()
        shot("sandbox-result")
        app.swipeUp()
        shot("sandbox-result-2")
        back()

        tap(texts("Sozlamalar"), "Sozlamalar")
        sleep(1)
        shot("settings")
        app.swipeUp()
        shot("settings-2")
        back()
    }

    func test05VaultAndLock() {
        prefix = "e-security"
        launchDemo()
        tab("Ko'proq")
        tap(texts("Shaxsiy seyf"), "Seyf")
        sleep(1)
        shot("vault-gate")
        tap(button("PIN-kod bilan ochish"), "PIN bilan ochish")
        sleep(1)
        typePIN("135790")
        sleep(2)
        shot("vault-list")
        tap(texts("Pasport (demo)"), "Pasport yozuvi")
        sleep(2)
        shot("vault-detail")
        back()
        sleep(1)

        // Bank card: CVV stays hidden until the PIN is given again.
        tap(texts("TBC Visa (demo)"), "Karta yozuvi")
        sleep(2)
        shot("vault-card")
        XCTAssertFalse(visible("123"), "CVV ochiq ko'rinib turibdi")
        tap(app.buttons["cvvReveal"], "CVV ochish")
        sleep(1)
        shot("vault-cvv-pin")
        typePIN("135790")
        sleep(2)
        shot("vault-cvv-shown")
        XCTAssertTrue(visible("123"), "PIN'dan keyin CVV ko'rinmadi")
        tap(app.buttons["Amallar"], "Amallar menyusi")
        sleep(1)
        tap(buttons("Tahrirlash"), "Tahrirlash")
        sleep(2)
        shot("vault-card-editor")
        app.swipeUp()
        sleep(1)
        shot("vault-card-editor-2")
        closeSheet("Bekor")
        sleep(1)
        back()
        back()

        tap(texts("Sozlamalar"), "Sozlamalar")
        sleep(1)
        tap(buttons("Hozir qulflash"), "Hozir qulflash")
        if !app.buttons["0"].waitForExistence(timeout: 4) {
            print("DEBUG lock not shown, retrying\n\(app.debugDescription.prefix(6000))")
            tap(buttons("Hozir qulflash"), "Hozir qulflash (2)")
            _ = app.buttons["0"].waitForExistence(timeout: 4)
        }
        sleep(1)
        shot("lock-screen")
        XCTAssertTrue(buttons("PIN-kodni unutdingizmi?").firstMatch.exists, "PIN tiklash tugmasi yo'q")
        typePIN("000000")
        sleep(1)
        shot("lock-wrong-pin")
        typePIN("135790")
        sleep(2)
        shot("unlocked")
        XCTAssertTrue(app.tabBars.firstMatch.isHittable, "PIN kiritilgandan keyin ilova ochilmadi")
    }

    func test06ReviewInboxAndDelete() {
        prefix = "f-review"
        launchDemo()
        XCTAssertTrue(texts("Izoh kutmoqda").firstMatch.waitForExistence(timeout: 5), "Izoh kutayotganlar kartasi yo'q")
        shot("inbox")
        tap(app.buttons["reviewClearAll"], "Hammasi ko'rildi")
        sleep(1)
        XCTAssertFalse(visible("Izoh kutmoqda"), "Izoh kartasi yopilmadi")
        shot("inbox-cleared")

        tab("Operatsiyalar")
        tap(texts("Korzinka"), "Korzinka")
        sleep(1)
        tap(buttons("Operatsiyani o'chirish"), "O'chirish", timeout: 8)
        sleep(1)
        shot("delete-confirm")
        tap(exactButtons("O'chirish"), "O'chirishni tasdiqlash")
        sleep(2)
        XCTAssertFalse(visible("Korzinka"), "Operatsiya o'chmadi")
        shot("after-delete")

        tab("Hisoblar")
        tap(texts("•••• 7675"), "Uzum kartasi")
        sleep(1)
        tap(buttons("Tahrirlash"), "Tahrirlash")
        sleep(1)
        tap(buttons("Hisobni o'chirish"), "Hisobni o'chirish", timeout: 8)
        sleep(1)
        tap(exactButtons("O'chirish"), "Hisob o'chirishni tasdiqlash")
        sleep(3)
        shot("after-account-delete")
        XCTAssertFalse(visible("•••• 7675"), "Hisob o'chmadi")
        XCTAssertTrue(app.tabBars.firstMatch.exists, "Hisob o'chirilgandan keyin ilova yopildi")
    }

    func test08Savings() {
        prefix = "h-savings"
        launchDemo()
        let strip = app.buttons["savingsStrip"]
        XCTAssertTrue(strip.waitForExistence(timeout: 8), "Bosh ekranda jamg'arma kartasi yo'q")
        shot("home")
        tap(strip, "Jamg'arma kartasi")
        sleep(2)
        shot("savings")
        XCTAssertTrue(visible("1 050 000"), "Jamg'arma jami 1 050 000 bo'lishi kerak")

        tap(app.buttons["savingsDeposit"], "Qo'shish")
        sleep(1)
        let amount = app.textFields.firstMatch
        if amount.waitForExistence(timeout: 4) { amount.tap(); amount.typeText("200000") }
        hideKeyboard()
        shot("deposit-sheet")
        tap(button("Saqlash"), "Saqlash")
        sleep(2)
        XCTAssertTrue(visible("1 250 000"), "Qo'shilgandan keyin jami 1 250 000 bo'lishi kerak")

        tap(app.buttons["savingsWithdraw"], "Olish")
        sleep(1)
        let out = app.textFields.firstMatch
        if out.waitForExistence(timeout: 4) { out.tap(); out.typeText("100000") }
        hideKeyboard()
        shot("withdraw-sheet")
        tap(button("Saqlash"), "Saqlash")
        sleep(2)
        XCTAssertTrue(visible("1 150 000"), "Olingandan keyin jami 1 150 000 bo'lishi kerak")
        shot("savings-after")
        app.swipeUp()
        sleep(1)
        shot("savings-history")
    }

    /// A tap on empty space closes the keyboard / number pad, and a button tapped while it is open still works.
    func test09KeyboardClosesOnTap() {
        prefix = "i-keyboard"
        launchDemo()

        func keyboardGone() -> Bool {
            for _ in 0..<6 {
                if !app.keyboards.firstMatch.exists { return true }
                usleep(500_000)
            }
            return false
        }

        // New operation. The dismissing taps never scroll (maxScrolls 0): a swipe would close the pad by itself.
        tap(button("Operatsiya qo'shish"), "Operatsiya qo'shish")
        sleep(1)
        let amount = app.textFields.firstMatch
        XCTAssertTrue(amount.waitForExistence(timeout: 4), "Summa maydoni yo'q")
        amount.tap()
        amount.typeText("7359")
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 3), "Raqam klaviaturasi ochilmadi")
        shot("numpad-open")
        // Number pad open → tap the "Tafsilotlar" header (plain text).
        tap(texts("Tafsilotlar"), "Tafsilotlar sarlavhasi", maxScrolls: 0)
        XCTAssertTrue(keyboardGone(), "Bo'sh joyga bosilganda raqam klaviaturasi yopilmadi")
        shot("numpad-closed")

        // Number pad open → "Saqlash" is tapped: the pad closes and the operation is saved in the same tap.
        amount.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 3), "Raqam klaviaturasi qayta ochilmadi")
        tap(button("Saqlash"), "Saqlash")
        XCTAssertTrue(keyboardGone(), "Tugma bosilganda klaviatura yopilmadi")
        sleep(2)
        tab("Operatsiyalar")
        XCTAssertNotNil(hittable(texts("7 359"), timeout: 5), "Klaviatura ochiq paytda bosilgan “Saqlash” operatsiyani saqlamadi")

        // Automation sandbox: multi-line editor (Return adds a line) → tap the description text.
        tab("Ko'proq")
        tap(texts("Kartalarni avtomatik kuzatish"), "Avtomatizatsiya")
        sleep(1)
        let editor = app.textViews.firstMatch
        XCTAssertNotNil(hittable(app.textViews, timeout: 20, maxScrolls: 14), "Sinov stoli maydoni topilmadi")
        editor.tap()
        editor.typeText("\n[SMS] test")
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 3), "Klaviatura ochilmadi")
        XCTAssertTrue(app.buttons["Tayyor"].exists, "Sinov stolida “Tayyor” tugmasi yo'q")
        shot("sandbox-keyboard")
        // The card's description, or the screen title if the editor pushed it out of view.
        let blank = texts("Xabarlarni ketma-ket yozing").firstMatch
        if blank.exists && blank.isHittable {
            blank.tap()
        } else {
            tap(app.navigationBars.staticTexts["Avtomatizatsiya"].firstMatch, "Ekran sarlavhasi")
        }
        XCTAssertTrue(keyboardGone(), "Sinov stolida bo'sh joyga bosilganda klaviatura yopilmadi")
        shot("sandbox-closed")
        back()

        // Currency converter: number pad → tap the "Konvertor" title.
        tap(texts("Valyuta kurslari"), "Valyuta kurslari")
        sleep(1)
        let conv = app.textFields.firstMatch
        XCTAssertNotNil(hittable(app.textFields, timeout: 6), "Konvertor maydoni topilmadi")
        conv.tap()
        conv.typeText("100")
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 3), "Konvertorda klaviatura ochilmadi")
        tap(texts("Konvertor"), "Konvertor sarlavhasi", maxScrolls: 0)
        XCTAssertTrue(keyboardGone(), "Konvertorda bo'sh joyga bosilganda klaviatura yopilmadi")
        shot("converter-closed")
    }

    /// A copied bank SMS is pasted on the Automation screen and recorded like the automation would.
    func test10PasteMessage() {
        prefix = "j-paste"
        launchDemo()
        tab("Ko'proq")
        tap(texts("Kartalarni avtomatik kuzatish"), "Avtomatizatsiya")
        sleep(1)
        XCTAssertNotNil(hittable(texts("Holat"), timeout: 6), "Holat kartasi yo'q")
        XCTAssertNotNil(hittable(texts("Bank SMS"), timeout: 4), "SMS kanali ko'rsatilmadi")
        UIPasteboard.general.string = "HUMOCARD *9300: oplata 2000.00 UZS; Korzinka; 01-12-26 18:57;  Dostupno: 48000.00 UZS"
        var paste = app.buttons["pasteMessage"]
        if !paste.waitForExistence(timeout: 6) {
            paste = app.buttons.matching(NSPredicate(format: "label IN %@", ["Paste", "Joylash", "Qo'yish", "Вставить"])).firstMatch
        }
        XCTAssertTrue(paste.waitForExistence(timeout: 3), "“Qo'yish” tugmasi yo'q")
        shot("status")
        paste.tap()
        let result = app.staticTexts["pasteResult"]
        XCTAssertTrue(result.waitForExistence(timeout: 8), "Qo'yilgan xabar natijasi chiqmadi")
        XCTAssertTrue(result.label.contains("Humo"), "Natija: \(result.label)")
        XCTAssertFalse(result.label.contains("topilmadi"), "Natija: \(result.label)")
        shot("pasted")
        back()
        tab("Operatsiyalar")
        XCTAssertNotNil(hittable(texts("2 000"), timeout: 5), "Qo'yilgan SMS operatsiyasi ro'yxatda yo'q")
    }

    /// A card linked to savings: its money moves from the total balance to Jamg'arma (shown under "Karta").
    func test11SavingsLinkedCard() {
        prefix = "k-linked"
        launchDemo()
        tab("Hisoblar")
        tap(texts("•••• 9300"), "Humo kartasi")
        sleep(1)
        tap(button("Tahrirlash"), "Hisobni tahrirlash")
        sleep(1)
        guard let sw = hittable(app.switches.matching(identifier: "savingsLinkedToggle"), timeout: 8, maxScrolls: 6) else {
            return XCTFail("“Jamg'armaga ulangan” tugmasi yo'q")
        }
        sw.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        sleep(1)
        XCTAssertEqual(sw.value as? String, "1", "Jamg'armaga ulash yoqilmadi")
        shot("editor-linked")
        tap(button("Saqlash"), "Saqlash")
        sleep(2)
        back()
        sleep(1)
        shot("accounts-linked")

        tab("Ko'proq")
        tap(texts("Jamg'arma"), "Jamg'arma")
        sleep(2)
        shot("savings-parts")
        XCTAssertTrue(visible("Humo •9300"), "Jamg'armada ulangan karta ko'rinmadi")
        XCTAssertTrue(visible("Naqd"), "Jamg'armada “Naqd” qismi yo'q")
        XCTAssertTrue(visible("Dollar"), "Jamg'armada “Dollar” qismi yo'q")
        app.swipeUp()
        sleep(1)
        shot("savings-history")
    }

    func test07MonthlyReport() {
        prefix = "g-report"
        launchDemo()
        let bell = app.buttons["noticesBell"]
        XCTAssertTrue(bell.waitForExistence(timeout: 8), "Qo'ng'iroqcha yo'q")
        XCTAssertTrue(bell.label.contains("1 ta yangi"), "Yangi xabar belgisi yo'q: \(bell.label)")
        shot("home-bell")
        tap(bell, "Bildirishnomalar")
        sleep(2)
        shot("notices")
        tap(texts("hisoboti"), "Oylik hisobot")
        sleep(3)
        shot("report")
        app.swipeUp()
        sleep(1)
        shot("report-2")
        app.swipeUp()
        sleep(1)
        shot("report-3")
        back()
        sleep(1)
        shot("notices-read")
        back()
        sleep(2)
        XCTAssertFalse(app.buttons["noticesBell"].label.contains("yangi"), "O'qilgandan keyin belgi qoldi")
        shot("home-bell-read")
    }
}
