import Foundation
import SwiftData

/// Savings have two parts:
/// - the pot outside the accounts: an expense in "Jamg'arma" puts money in, an income in "Jamg'armadan" takes it
///   out (cash at home, dollars …). Its balance is always recomputed from those operations, so editing or deleting
///   one of them corrects it;
/// - cards the owner linked to savings (`Account.savingsLinked`): their balance is savings, never the total balance.
///   Their incomes and purchases stay normal income and expense in reports — here they only move the savings.
@MainActor
enum Savings {
    struct Card: Identifiable {
        let account: Account
        var id: UUID { account.id }
    }

    struct Balance {
        /// Everything in savings, in the base currency.
        var total: Double = 0
        /// The pot, per currency (what can be taken out of it).
        var byCurrency: [String: Double] = [:]
        /// The pot in cash other than dollars, per currency.
        var cash: [String: Double] = [:]
        /// The pot in dollars.
        var dollars: Double = 0
        var cards: [Card] = []
        var monthIn: Double = 0
        var monthOut: Double = 0
    }

    /// One line of savings history.
    struct Entry: Identifiable {
        enum Kind { case potIn, potOut, cardIn, cardOut, inside }
        let tx: FinTransaction
        let kind: Kind
        /// The account on the other side (pot moves) or the linked card (card operations).
        let account: Account?
        var id: UUID { tx.id }
        var sign: Double {
            switch kind {
            case .potIn, .cardIn: return 1
            case .potOut, .cardOut: return -1
            case .inside: return 0
            }
        }
        /// Shown amount and currency: what reached or left savings.
        var amount: Double { kind == .cardIn && tx.kind == .transfer && tx.toAmount > 0 ? tx.toAmount : tx.amount }
    }

    struct Point: Identifiable {
        let date: Date
        let value: Double
        var id: Date { date }
    }

    static func linkedIDs(_ accounts: [Account]) -> Set<UUID> {
        Set(accounts.filter { $0.savingsLinked && !$0.isArchived }.map(\.id))
    }

    /// How a transaction moves savings, in the base currency: + in, − out, 0 for none or a move inside savings
    /// (pot ↔ linked card).
    static func effect(_ t: FinTransaction, linked: Set<UUID>, accounts: [Account], rates: RateStore, base: String) -> Double {
        let v = rates.convert(t.amount, from: t.currency, to: base)
        var e = 0.0
        if t.isSavingsDeposit { e += v }
        if t.isSavingsWithdrawal { e -= v }
        let fromLinked = t.accountID.map(linked.contains) ?? false
        switch t.kind {
        case .income: if fromLinked { e += v }
        case .expense: if fromLinked { e -= v }
        case .transfer:
            if fromLinked { e -= v }
            if let to = t.toAccountID, linked.contains(to) {
                let dest = accounts.first { $0.id == to }
                e += t.toAmount > 0 ? rates.convert(t.toAmount, from: dest?.currency ?? t.currency, to: base) : v
            }
        }
        return abs(e) < 0.005 ? 0 : e
    }

    static func balance(_ txs: [FinTransaction], accounts: [Account], rates: RateStore, base: String,
                        month: Date = Date()) -> Balance {
        var b = Balance()
        let cal = Calendar.current
        let linked = linkedIDs(accounts)
        for t in txs {
            if t.isSavings {
                let sign: Double = t.isSavingsDeposit ? 1 : -1
                b.byCurrency[t.currency, default: 0] += sign * t.amount
            }
            guard cal.isDate(t.date, equalTo: month, toGranularity: .month) else { continue }
            let e = effect(t, linked: linked, accounts: accounts, rates: rates, base: base)
            if e > 0 { b.monthIn += e } else if e < 0 { b.monthOut -= e }
        }
        b.byCurrency = b.byCurrency.filter { abs($0.value) >= 0.005 }
        for (c, v) in b.byCurrency {
            b.total += rates.convert(v, from: c, to: base)
            if c == "USD" { b.dollars = v } else { b.cash[c] = v }
        }
        for a in accounts where a.savingsLinked && !a.isArchived {
            b.cards.append(Card(account: a))
            b.total += rates.convert(a.balance, from: a.currency, to: base)
        }
        return b
    }

    static func history(_ txs: [FinTransaction], accounts: [Account]) -> [Entry] {
        let linked = linkedIDs(accounts)
        func acc(_ id: UUID?) -> Account? { id.flatMap { i in accounts.first { $0.id == i } } }
        var out: [Entry] = []
        for t in txs {
            let fromLinked = t.accountID.map(linked.contains) ?? false
            let toLinked = t.toAccountID.map(linked.contains) ?? false
            if t.isSavings {
                // Pot ↔ linked card: inside savings.
                out.append(Entry(tx: t, kind: fromLinked ? .inside : (t.isSavingsDeposit ? .potIn : .potOut),
                                 account: acc(t.accountID)))
                continue
            }
            switch t.kind {
            case .income where fromLinked:
                out.append(Entry(tx: t, kind: .cardIn, account: acc(t.accountID)))
            case .expense where fromLinked:
                out.append(Entry(tx: t, kind: .cardOut, account: acc(t.accountID)))
            case .transfer where fromLinked && toLinked:
                out.append(Entry(tx: t, kind: .inside, account: acc(t.accountID)))
            case .transfer where fromLinked:
                out.append(Entry(tx: t, kind: .cardOut, account: acc(t.accountID)))
            case .transfer where toLinked:
                out.append(Entry(tx: t, kind: .cardIn, account: acc(t.toAccountID)))
            default:
                break
            }
        }
        return out.sorted { $0.tx.date > $1.tx.date }
    }

    /// Savings after each operation, oldest first (for the chart). It ends at today's total; earlier points
    /// are worked back from it, so balances set by a bank message (not by an operation) are not lost.
    static func timeline(_ txs: [FinTransaction], accounts: [Account], rates: RateStore, base: String) -> [Point] {
        let linked = linkedIDs(accounts)
        let moves = txs.compactMap { t -> (Date, Double)? in
            let e = effect(t, linked: linked, accounts: accounts, rates: rates, base: base)
            return e == 0 ? nil : (t.date, e)
        }
        .sorted { $0.0 < $1.0 }
        let total = balance(txs, accounts: accounts, rates: rates, base: base).total
        var running = total - moves.reduce(0) { $0 + $1.1 }
        var points: [Point] = []
        if let first = moves.first, abs(running) >= 0.005 {
            points.append(Point(date: first.0.addingTimeInterval(-3600), value: running))
        }
        for m in moves {
            running += m.1
            points.append(Point(date: m.0, value: running))
        }
        return points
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
