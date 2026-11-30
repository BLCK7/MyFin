import XCTest
import SwiftData
@testable import MyFin

/// Receipt layouts modelled on real Uzbek fiscal receipts (paper OCR, ofd.soliq.uz page, cafe bill).
@MainActor
final class ReceiptTests: XCTestCase {

    /// Paper receipt: numbered items, per-item VAT, product codes, "TO'LOV UCHUN" total and the paid line.
    let paper = """
    «Fresh Food» MChJ XK
    K012 Korzinka - Chilonzor
    Toshkent, Bunyodkor ko'chasi, 7-uy
    STIR: 301234567\tS/N: ABC-20240101-000321
    KASSIR: o'z o'ziga xizmat\tPOS N 4
    SAVDO CHEKI N 912\t12/11/2026 18:05:44
    1. Sut Musaffo 3.2% 1l
    2dona*13 500,00 = 27 000,00
    Молоко Musaffo 3,2% 1л
    Shu jumladan QQS 12%: 2 892,86
    Sh.k./MXIK\t47801234/01401001001000000
    Qadaq kodi\t1632942
    2. Non Buxanka\t4 500,00
    Хлеб буханка
    Shu jumladan QQS 12%: 482,14
    3. Pomidor\t1,25 kg\t23 750,00
    Shu jumladan QQS 12%: 2 544,64
    TO'LOV UCHUN:\t55 250,00
    Shu jumladan QQS\t5 919,64
    To'landi (Humo):\t55 250,00
    """

    /// Electronic receipt page: a "Nomi / Soni / Narxi" table, payment lines, "Jami to'lov".
    let page = """
    "SUPER MARKET PLUS" MChJ
    STIR: 309876543
    Chek raqami: 4521
    Nomi\tSoni\tNarxi
    Shokolad Alpen Gold 90g\t2\t25,980.00
    Choy Ahmad 100 paket\t1\t42,500.00
    Paket\t1\t300.00
    QQS qiymati\t7,355.36
    Naqd pul\t0.00
    Bank kartalari\t68,780.00
    Jami to'lov\t68,780.00
    """

    /// Small fiscal printer: "1*6,000=6,000" lines, codes of 6–17 digits, "JAMI".
    let small = """
    STIR: 312000111\tC-№: 55120
    Chek №:\t3011\t05.11.2026
    KASSA:\tKassa-2\t09:12
    Somsa\t1*6,000=6,000
    sh.j qqs 0%\t0
    Sh.k / SKU\t110244
    MXIK\t02106999999000000
    Qadaq kodi\t1632942
    Kompot\t2*4,500=9,000
    sh.j qqs 0%\t0
    MXIK\t02202003001006014
    JAMI\t15,000
    SHU JUMLADAN QQS\t0
    Bank kartasi turi\tShaxsiy
    FM: 16420211629245\tFB: 344038933636
    """

    func testPaperReceipt() {
        let info = ReceiptParser.parse(text: paper, url: "")
        XCTAssertEqual(info.total, 55_250)
        XCTAssertEqual(info.store, "Korzinka")
        XCTAssertEqual(info.items, ["Sut Musaffo 3.2% 1l", "Non Buxanka", "Pomidor"])
    }

    func testReceiptPage() {
        let info = ReceiptParser.parse(text: page, url: "")
        XCTAssertEqual(info.total, 68_780)
        XCTAssertTrue(info.store.contains("SUPER MARKET PLUS"), info.store)
        XCTAssertEqual(info.items, ["Shokolad Alpen Gold 90g", "Choy Ahmad 100 paket", "Paket"])
    }

    func testSmallPrinterReceiptIgnoresCodes() {
        let info = ReceiptParser.parse(text: small, url: "")
        XCTAssertEqual(info.total, 15_000)
        XCTAssertEqual(info.items, ["Somsa", "Kompot"])
    }

    func testCafeBillTotalAfterService() {
        let text = """
        Кафе "Оазис"
        Плов\t2\t90 000
        Чай\t1\t8 000
        Подытог\t98 000
        Обслуживание 10%\t9 800
        Итого к оплате\t107 800
        """
        XCTAssertEqual(ReceiptParser.parse(text: text, url: "").total, 107_800)
    }

    func testPaidLineWhenTotalLabelLost() {
        let text = """
        Sh.k./MXIK 47801234/01401001001000000
        Qadaq kodi 1632942
        Non 4 500,00
        Sut 13 500,00
        To'landi 18 000,00
        """
        XCTAssertEqual(ReceiptParser.parse(text: text, url: "").total, 18_000)
    }

    func testRepeatedAmountWithoutLabels() {
        let text = "Non 4 500,00\nSut 13 500,00\n18 000,00\nQadaq kodi 1632942\n18 000,00"
        XCTAssertEqual(ReceiptParser.parse(text: text, url: "").total, 18_000)
    }

    func testOfdPageWithTotalOnNextLine() {
        let url = "https://ofd.soliq.uz/check?t=UZ170703100597&r=2421&c=20230104121801&s=514343190161"
        let text = "\"KORZINKA\" MChJ\nSTIR: 123456789\nCoca-Cola 1.5L\t1\t12 000.00\nJami to'lov:\n18 000.00 so'm\nQQS 12%:\t1 928.57"
        let info = ReceiptParser.parse(text: text, url: url)
        XCTAssertEqual(info.total, 18_000)
        XCTAssertNotNil(info.date)
    }

    func testDetection() {
        XCTAssertTrue(ReceiptParser.looksLikeReceipt(paper))
        XCTAssertTrue(ReceiptParser.looksLikeReceipt(page))
        XCTAssertTrue(ReceiptParser.looksLikeReceipt(small))
        XCTAssertFalse(ReceiptParser.looksLikeReceipt("Pul yechish, karta: *7758. 3,000.00 UZS. Balans: 2,530.34 UZS."))
        XCTAssertFalse(ReceiptParser.looksLikeReceipt("Korzinka\t−45 000 so'm\nChek\nTBC Visa ·7758"))
        XCTAssertTrue(ReceiptParser.hasTotal(paper))
        XCTAssertFalse(ReceiptParser.hasTotal("Yuklanmoqda…\nSTIR: 123456789"))
    }

    func testAmountsSkipNonMoney() {
        XCTAssertEqual(ReceiptParser.numbers(in: "SAVDO CHEKI N 912\t12/11/2026 18:05:44"), [])
        XCTAssertEqual(ReceiptParser.numbers(in: "Shu jumladan QQS 12%: 2 892,86"), [2_892.86])
        XCTAssertEqual(ReceiptParser.numbers(in: "Qadaq kodi\t1632942"), [])
        XCTAssertEqual(ReceiptParser.numbers(in: "Bank kartalari\t136,520.00"), [136_520])
        XCTAssertEqual(ReceiptParser.numbers(in: "Ichimlik 450ml\t11 990,00"), [11_990])
    }

    // MARK: Screenshot of a receipt (Back Tap)

    func testReceiptScreenshotAttachesToBankPayment() throws {
        Sandbox.active = true
        defer { Sandbox.active = false }
        let container = try ModelContainer(for: DataStore.schema, configurations: [ModelConfiguration(isStoredInMemoryOnly: true)])
        let ctx = container.mainContext
        SeedData.seedIfNeeded(ctx)
        let card = Account(name: "Humo", kind: .card, bank: "TBC", cardLast4: "9300", balance: 500_000, sortOrder: 0)
        ctx.insert(card)
        try ctx.save()
        FinanceEngine.addTransaction(kind: .expense, amount: 55_250, currency: "UZS", accountID: card.id,
                                     source: .sms, rawText: "[SMS] HUMOCARD *9300: oplata 55250.00 UZS", ctx: ctx)

        let r = FinanceEngine.processScreenshotText(paper, ctx: ctx)
        let txs = try ctx.fetch(FetchDescriptor<FinTransaction>())
        XCTAssertEqual(txs.count, 1, r)
        XCTAssertEqual(txs[0].merchant, "Korzinka")
        XCTAssertTrue(txs[0].rawText.contains("Chek rasmi"))
        XCTAssertEqual(card.balance, 444_750, accuracy: 0.01)
    }
}
