import XCTest
import SwiftData
@testable import MyFin

@MainActor
final class SavingsTests: XCTestCase {
    private var container: ModelContainer!
    private var ctx: ModelContext!
    private var card: Account!
    private var dollars: Account!

    override func setUp() async throws {
        Sandbox.active = true
        UserDefaults.standard.removeObject(forKey: "seedVersion")
        container = try ModelContainer(for: DataStore.schema, configurations: [ModelConfiguration(isStoredInMemoryOnly: true)])
        ctx = container.mainContext
        SeedData.seedIfNeeded(ctx)
        card = Account(name: "Humo", kind: .card, bank: "TBC", cardLast4: "9300", balance: 2_000_000, sortOrder: 0)
        dollars = Account(name: "Naqd dollar", kind: .cash, currency: "USD", balance: 500, sortOrder: 1)
        ctx.insert(card)
        ctx.insert(dollars)
        try ctx.save()
    }

    override func tearDown() async throws {
        Sandbox.active = false
        container = nil
        ctx = nil
    }

    private var txs: [FinTransaction] { (try? ctx.fetch(FetchDescriptor<FinTransaction>())) ?? [] }

    private func summary() -> FinanceSummary {
        let accounts = (try? ctx.fetch(FetchDescriptor<Account>())) ?? []
        return FinanceEngine.summary(accounts: accounts, transactions: txs, debts: [], rates: RateStore.shared, base: "UZS")
    }

    func testWithdrawalCategoryIsSeeded() {
        let cats = FinanceEngine.categories(ctx)
        XCTAssertTrue(cats.contains { $0.name == SeedData.savingsOutCategory && $0.kind == .income })
        XCTAssertTrue(cats.contains { $0.name == SeedData.goalCategory && $0.kind == .expense })
    }

    /// Choosing "Jamg'arma" for an expense in the normal editor moves money into savings.
    func testExpenseInSavingsCategoryIsNotSpending() {
        FinanceEngine.addTransaction(kind: .expense, amount: 300_000, currency: "UZS", accountID: card.id,
                                     category: SeedData.goalCategory, ctx: ctx)
        FinanceEngine.addTransaction(kind: .expense, amount: 50_000, currency: "UZS", accountID: card.id,
                                     category: "Oziq-ovqat", ctx: ctx)
        let s = summary()
        XCTAssertEqual(s.monthExpense, 50_000, accuracy: 0.01)
        XCTAssertEqual(s.savings, 300_000, accuracy: 0.01)
        XCTAssertEqual(card.balance, 1_650_000, accuracy: 0.01)
        let b = Savings.balance(txs, rates: RateStore.shared, base: "UZS")
        XCTAssertEqual(b.total, 300_000, accuracy: 0.01)
        XCTAssertEqual(b.monthIn, 300_000, accuracy: 0.01)
    }

    func testDepositAndWithdrawKeepNetWorth() {
        let before = summary().netWorth
        Savings.move(deposit: true, amount: 500_000, currency: "UZS", accountID: card.id, note: "", ctx: ctx)
        XCTAssertEqual(summary().netWorth, before - 500_000, accuracy: 0.01)
        Savings.move(deposit: false, amount: 200_000, currency: "UZS", accountID: card.id, note: "", ctx: ctx)
        let s = summary()
        XCTAssertEqual(s.netWorth, before - 300_000, accuracy: 0.01)
        XCTAssertEqual(s.savings, 300_000, accuracy: 0.01)
        XCTAssertEqual(s.monthIncome, 0, accuracy: 0.01)
        XCTAssertEqual(s.monthExpense, 0, accuracy: 0.01)
        XCTAssertEqual(card.balance, 1_700_000, accuracy: 0.01)
        let b = Savings.balance(txs, rates: RateStore.shared, base: "UZS")
        XCTAssertEqual(b.monthIn, 500_000, accuracy: 0.01)
        XCTAssertEqual(b.monthOut, 200_000, accuracy: 0.01)
        XCTAssertEqual(Savings.history(txs).count, 2)
    }

    /// Savings you already had (not from any account) raise net worth and leave accounts alone.
    func testExistingSavingsWithoutAccount() {
        let before = summary()
        Savings.move(deposit: true, amount: 1_000_000, currency: "UZS", accountID: nil, note: "Uyda", ctx: ctx)
        let after = summary()
        XCTAssertEqual(after.totalAssets, before.totalAssets, accuracy: 0.01)
        XCTAssertEqual(after.netWorth, before.netWorth, accuracy: 0.01)
    }

    func testSavingsPerCurrencyAndDeletion() {
        Savings.move(deposit: true, amount: 100, currency: "USD", accountID: dollars.id, note: "", ctx: ctx)
        let uzs = Savings.move(deposit: true, amount: 250_000, currency: "UZS", accountID: card.id, note: "", ctx: ctx)
        var b = Savings.balance(txs, rates: RateStore.shared, base: "UZS")
        XCTAssertEqual(b.byCurrency["USD"] ?? 0, 100, accuracy: 0.001)
        XCTAssertEqual(b.byCurrency["UZS"] ?? 0, 250_000, accuracy: 0.01)
        XCTAssertEqual(dollars.balance, 400, accuracy: 0.001)

        FinanceEngine.delete(uzs, ctx: ctx)
        b = Savings.balance(txs, rates: RateStore.shared, base: "UZS")
        XCTAssertNil(b.byCurrency["UZS"])
        XCTAssertEqual(card.balance, 2_000_000, accuracy: 0.01)
    }

    func testTimelineRunsOldestFirst() {
        let d1 = Date(timeIntervalSinceNow: -3 * 86_400), d2 = Date(timeIntervalSinceNow: -86_400)
        Savings.move(deposit: false, amount: 100_000, currency: "UZS", accountID: card.id, note: "", date: d2, ctx: ctx)
        Savings.move(deposit: true, amount: 400_000, currency: "UZS", accountID: card.id, note: "", date: d1, ctx: ctx)
        let points = Savings.timeline(txs, rates: RateStore.shared, base: "UZS")
        XCTAssertEqual(points.map(\.value), [400_000, 300_000])
    }
}
