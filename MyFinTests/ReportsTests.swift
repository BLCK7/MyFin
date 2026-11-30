import XCTest
import SwiftData
@testable import MyFin

@MainActor
final class ReportsTests: XCTestCase {
    private var container: ModelContainer!
    private var ctx: ModelContext!
    private var card: Account!
    private let cal = Calendar(identifier: .gregorian)

    override func setUp() async throws {
        Sandbox.active = true
        container = try ModelContainer(for: DataStore.schema, configurations: [ModelConfiguration(isStoredInMemoryOnly: true)])
        ctx = container.mainContext
        SeedData.seedIfNeeded(ctx)
        card = Account(name: "Humo", kind: .card, bank: "TBC", cardLast4: "9300", balance: 10_000_000, sortOrder: 0)
        ctx.insert(card)
        try ctx.save()
    }

    override func tearDown() async throws {
        Sandbox.active = false
        container = nil
        ctx = nil
    }

    private func date(_ y: Int, _ m: Int, _ d: Int) -> Date {
        cal.date(from: DateComponents(year: y, month: m, day: d, hour: 12))!
    }

    private func add(_ kind: TxKind, _ amount: Double, _ cat: String, _ merchant: String, _ d: Date,
                     source: TxSource = .manual) {
        FinanceEngine.addTransaction(kind: kind, amount: amount, currency: "UZS", accountID: card.id,
                                     category: cat, merchant: merchant, date: d, source: source, ctx: ctx)
    }

    private func seedOctober() {
        add(.income, 5_000_000, "Maosh", "Ish haqi", date(2026, 10, 5))
        add(.expense, 300_000, "Oziq-ovqat", "Korzinka", date(2026, 10, 3))
        add(.expense, 200_000, "Oziq-ovqat", "Korzinka", date(2026, 10, 20))
        add(.expense, 100_000, "Transport", "Yandex Go", date(2026, 10, 11))
        // Not spending: savings goal, a debt given, an own transfer.
        add(.expense, 1_000_000, "Jamg'arma", "Yangi telefon", date(2026, 10, 7), source: .goal)
        add(.expense, 400_000, "Qarz", "Ali", date(2026, 10, 8), source: .debt)
        FinanceEngine.addTransaction(kind: .transfer, amount: 250_000, currency: "UZS", accountID: card.id,
                                     toAccountID: card.id, toAmount: 250_000, date: date(2026, 10, 9), ctx: ctx)
        // September, to compare with.
        add(.expense, 400_000, "Oziq-ovqat", "Makro", date(2026, 9, 14))
    }

    private var all: [FinTransaction] { (try? ctx.fetch(FetchDescriptor<FinTransaction>())) ?? [] }

    func testMonthTotalsAndShares() {
        seedOctober()
        let r = Reports.build(month: date(2026, 10, 15), transactions: all, categories: FinanceEngine.categories(ctx),
                              rates: RateStore.shared, base: "UZS", cal: cal)
        XCTAssertEqual(r.income, 5_000_000, accuracy: 0.01)
        XCTAssertEqual(r.expense, 600_000, accuracy: 0.01)
        XCTAssertEqual(r.net, 4_400_000, accuracy: 0.01)
        XCTAssertEqual(r.expenseSlices.map(\.name), ["Oziq-ovqat", "Transport"])
        XCTAssertEqual(r.share(r.expenseSlices[0]), 500_000.0 / 600_000 * 100, accuracy: 0.01)
        XCTAssertEqual(r.topMerchants.first?.name, "Korzinka")
        XCTAssertEqual(r.topMerchants.first?.count, 2)
        XCTAssertEqual(r.biggest.first?.amount, 300_000)
        XCTAssertEqual(r.expenseChange ?? 0, 50, accuracy: 0.01)
        XCTAssertEqual(r.days, 31)
        XCTAssertEqual(r.dailyExpense, 600_000.0 / 31, accuracy: 0.01)
    }

    func testReportsAreCreatedOncePerFinishedMonth() {
        seedOctober()
        let now = date(2026, 11, 2)
        let added = Reports.generateIfNeeded(ctx: ctx, base: "UZS", now: now, cal: cal)
        XCTAssertEqual(added.map(\.title).count, 2)
        XCTAssertEqual(added.map { cal.component(.month, from: $0.periodStart) }, [9, 10])
        XCTAssertTrue(added.last!.body.contains("Eng ko'p: Oziq-ovqat"), added.last!.body)
        XCTAssertEqual(Reports.unreadCount(ctx), 2)

        XCTAssertTrue(Reports.generateIfNeeded(ctx: ctx, base: "UZS", now: now, cal: cal).isEmpty)
        Reports.markAllRead(ctx: ctx)
        XCTAssertEqual(Reports.unreadCount(ctx), 0)
    }

    func testNoReportForEmptyMonthOrCurrentMonth() {
        add(.expense, 50_000, "Transport", "Taxi", date(2026, 11, 1))
        let added = Reports.generateIfNeeded(ctx: ctx, base: "UZS", now: date(2026, 11, 20), cal: cal)
        XCTAssertTrue(added.isEmpty)
    }
}
