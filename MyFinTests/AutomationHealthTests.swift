import XCTest
import SwiftData
@testable import MyFin

@MainActor
final class AutomationHealthTests: XCTestCase {
    private var container: ModelContainer!
    private var ctx: ModelContext!
    private var busy: Account!
    private var salary: Account!
    private let now = Date()

    override func setUp() async throws {
        Sandbox.active = true
        container = try ModelContainer(for: DataStore.schema, configurations: [ModelConfiguration(isStoredInMemoryOnly: true)])
        ctx = container.mainContext
        busy = Account(name: "Visa", kind: .card, bank: "TBC", cardLast4: "7758", balance: 100_000, sortOrder: 0)
        salary = Account(name: "Salary Humo", kind: .card, bank: "", cardLast4: "7169", balance: 100_000, sortOrder: 1)
        ctx.insert(busy)
        ctx.insert(salary)
        try ctx.save()
    }

    override func tearDown() async throws {
        Sandbox.active = false
        container = nil
        ctx = nil
    }

    private func add(_ acc: Account, daysAgo: Double, source: TxSource = .notification) {
        _ = FinanceEngine.addTransaction(kind: .expense, amount: 1000, currency: "UZS", accountID: acc.id,
                                         date: now.addingTimeInterval(-daysAgo * 24 * 3600), source: source,
                                         applyToBalance: false, ctx: ctx)
    }

    func testBusyCardGoingQuietIsReported() {
        for d in stride(from: 5.0, through: 20.0, by: 2) { add(busy, daysAgo: d) }
        let q = AutomationHealth.quietCards(ctx: ctx, now: now)
        XCTAssertEqual(q.count, 1)
        XCTAssertEqual(q.first?.account.id, busy.id)
        XCTAssertEqual(AutomationHealth.days(since: q[0].lastMessage, now: now), 5)
    }

    func testNoticeIsAddedOncePerQuietSpell() {
        for d in stride(from: 4.0, through: 18.0, by: 2) { add(busy, daysAgo: d) }
        XCTAssertEqual(AutomationHealth.checkAndNotify(ctx: ctx, now: now).count, 1)
        XCTAssertEqual(AutomationHealth.checkAndNotify(ctx: ctx, now: now.addingTimeInterval(3600)).count, 0)
        let notices = (try? ctx.fetch(FetchDescriptor<AppNotice>())) ?? []
        XCTAssertEqual(notices.count, 1)
        XCTAssertTrue(notices[0].title.contains("Visa •7758"), notices[0].title)
        // A new message ends the spell; a later silence is a new spell with its own notice.
        add(busy, daysAgo: 1)
        XCTAssertEqual(AutomationHealth.checkAndNotify(ctx: ctx, now: now).count, 0)
        XCTAssertEqual(AutomationHealth.checkAndNotify(ctx: ctx, now: now.addingTimeInterval(3 * 24 * 3600)).count, 1)
    }

    func testRarelyUsedCardStaysSilent() {
        add(salary, daysAgo: 10, source: .sms)
        add(salary, daysAgo: 25, source: .sms)
        XCTAssertTrue(AutomationHealth.quietCards(ctx: ctx, now: now).isEmpty)
    }

    func testRecentMessageIsNotQuiet() {
        for d in stride(from: 1.0, through: 15.0, by: 2) { add(busy, daysAgo: d) }
        XCTAssertTrue(AutomationHealth.quietCards(ctx: ctx, now: now).isEmpty)
    }

    func testHandEnteredOperationsDoNotCount() {
        for d in stride(from: 5.0, through: 20.0, by: 2) { add(busy, daysAgo: d, source: .manual) }
        XCTAssertTrue(AutomationHealth.quietCards(ctx: ctx, now: now).isEmpty)
    }
}
