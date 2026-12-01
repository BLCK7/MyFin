import Foundation
import SwiftData

/// Savings are a pot outside the accounts: an expense in "Jamg'arma" puts money in, an income in
/// "Jamg'armadan" takes it out. The balance is always recomputed from those operations, so editing or
/// deleting one of them corrects it.
@MainActor
enum Savings {
    struct Balance {
        var total: Double = 0
        var byCurrency: [String: Double] = [:]
        var monthIn: Double = 0
        var monthOut: Double = 0
    }

    struct Point: Identifiable {
        let date: Date
        let value: Double
        var id: Date { date }
    }

    static func balance(_ txs: [FinTransaction], rates: RateStore, base: String, month: Date = Date()) -> Balance {
        var b = Balance()
        let cal = Calendar.current
        for t in txs where t.isSavings {
            let sign: Double = t.isSavingsDeposit ? 1 : -1
            b.byCurrency[t.currency, default: 0] += sign * t.amount
            let v = rates.convert(t.amount, from: t.currency, to: base)
            b.total += sign * v
            if cal.isDate(t.date, equalTo: month, toGranularity: .month) {
                if sign > 0 { b.monthIn += v } else { b.monthOut += v }
            }
        }
        b.byCurrency = b.byCurrency.filter { abs($0.value) >= 0.005 }
        return b
    }

    static func history(_ txs: [FinTransaction]) -> [FinTransaction] {
        txs.filter(\.isSavings).sorted { $0.date > $1.date }
    }

    /// The balance after each operation, oldest first (for the chart).
    static func timeline(_ txs: [FinTransaction], rates: RateStore, base: String) -> [Point] {
        var running = 0.0
        return txs.filter(\.isSavings).sorted { $0.date < $1.date }.map { t in
            let v = rates.convert(t.amount, from: t.currency, to: base)
            running += t.isSavingsDeposit ? v : -v
            return Point(date: t.date, value: running)
        }
    }

    /// Puts money in (`deposit`) or takes it out. With no account the money was not in any account:
    /// savings you already had, or taken out in cash you do not track.
    @discardableResult
    static func move(deposit: Bool, amount: Double, currency: String, accountID: UUID?, note: String,
                     date: Date = Date(), ctx: ModelContext) -> FinTransaction {
        FinanceEngine.addTransaction(kind: deposit ? .expense : .income, amount: amount, currency: currency,
                                     accountID: accountID,
                                     category: deposit ? SeedData.goalCategory : SeedData.savingsOutCategory,
                                     merchant: "Jamg'arma", note: note, date: date,
                                     applyToBalance: accountID != nil, ctx: ctx)
    }
}
