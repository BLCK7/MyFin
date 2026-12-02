import Foundation
import SwiftData
import UserNotifications

struct MerchantTotal: Identifiable {
    let name: String
    let amount: Double
    let count: Int
    var id: String { name }
}

/// One month in numbers. Debt moves, goal savings and own transfers are not income or spending.
struct MonthlyReportData {
    var month: Date
    var income: Double = 0
    var expense: Double = 0
    var expenseSlices: [CategorySlice] = []
    var incomeSlices: [CategorySlice] = []
    var topMerchants: [MerchantTotal] = []
    var biggest: [FinTransaction] = []
    var count = 0
    /// Put into savings minus taken out, this month.
    var saved: Double = 0
    var previousExpense: Double = 0
    var previousIncome: Double = 0
    var days = 30

    var net: Double { income - expense }
    var dailyExpense: Double { expense / Double(max(days, 1)) }
    var isEmpty: Bool { count == 0 }

    /// Change of spending against the month before, in percent; nil when there is nothing to compare.
    var expenseChange: Double? {
        previousExpense > 0 ? (expense - previousExpense) / previousExpense * 100 : nil
    }

    func share(_ s: CategorySlice) -> Double { expense > 0 ? s.amount / expense * 100 : 0 }
}

@MainActor
enum Reports {
    static let kind = "monthlyReport"
    static let reminderID = "monthly-report"

    static func monthStart(_ d: Date, cal: Calendar = .current) -> Date {
        cal.date(from: cal.dateComponents([.year, .month], from: d)) ?? d
    }

    static func build(month: Date, transactions: [FinTransaction], categories: [FinCategory], accounts: [Account] = [],
                      rates: RateStore, base: String, cal: Calendar = .current) -> MonthlyReportData {
        let linked = Savings.linkedIDs(accounts)
        let start = monthStart(month, cal: cal)
        let end = cal.date(byAdding: .month, value: 1, to: start) ?? start
        let prevStart = cal.date(byAdding: .month, value: -1, to: start) ?? start
        var r = MonthlyReportData(month: start)
        // A finished month averages over all its days, the current one over the days so far.
        let now = Date()
        if end <= now {
            r.days = cal.range(of: .day, in: .month, for: start)?.count ?? 30
        } else {
            r.days = max(1, (cal.dateComponents([.day], from: start, to: cal.startOfDay(for: max(now, start))).day ?? 0) + 1)
        }

        var expenseByCat: [String: Double] = [:]
        var incomeByCat: [String: Double] = [:]
        var merchants: [String: (Double, Int)] = [:]
        var expenses: [FinTransaction] = []
        for t in transactions {
            let v = rates.convert(t.amount, from: t.currency, to: base)
            if t.date >= prevStart && t.date < start {
                if t.countsAsExpense { r.previousExpense += v }
                if t.countsAsIncome { r.previousIncome += v }
                continue
            }
            guard t.date >= start && t.date < end else { continue }
            // Savings grew by: pot deposits − withdrawals, plus money in/out of cards linked to savings.
            r.saved += Savings.effect(t, linked: linked, accounts: accounts, rates: rates, base: base)
            if t.countsAsExpense {
                r.expense += v
                r.count += 1
                expenseByCat[t.categoryName.isEmpty ? "Boshqa xarajat" : t.categoryName, default: 0] += v
                let m = t.merchant.trimmingCharacters(in: .whitespaces)
                if !m.isEmpty {
                    let cur = merchants[m] ?? (0, 0)
                    merchants[m] = (cur.0 + v, cur.1 + 1)
                }
                expenses.append(t)
            } else if t.countsAsIncome {
                r.income += v
                r.count += 1
                incomeByCat[t.categoryName.isEmpty ? "Boshqa kirim" : t.categoryName, default: 0] += v
            }
        }
        let byName = Dictionary(categories.map { ($0.name, $0) }, uniquingKeysWith: { a, _ in a })
        func slices(_ d: [String: Double]) -> [CategorySlice] {
            d.map { name, amount in
                let c = byName[name]
                return CategorySlice(name: name, amount: amount, colorHex: c?.colorHex ?? "#94A3B8", icon: c?.icon ?? "tag.fill")
            }
            .sorted { $0.amount > $1.amount }
        }
        r.expenseSlices = slices(expenseByCat)
        r.incomeSlices = slices(incomeByCat)
        r.topMerchants = merchants.map { MerchantTotal(name: $0.key, amount: $0.value.0, count: $0.value.1) }
            .sorted { $0.amount > $1.amount }
            .prefix(5).map { $0 }
        r.biggest = expenses.sorted {
            rates.convert($0.amount, from: $0.currency, to: base) > rates.convert($1.amount, from: $1.currency, to: base)
        }
        .prefix(5).map { $0 }
        return r
    }

    static func title(for month: Date) -> String { "\(month.uzMonthYear) hisoboti" }

    static func summaryLine(_ r: MonthlyReportData, base: String) -> String {
        var s = "Kirim \(Money.format(r.income, base)) · Chiqim \(Money.format(r.expense, base))"
        if let top = r.expenseSlices.first {
            s += ". Eng ko'p: \(top.name) — \(Int(r.share(top).rounded()))%"
        }
        return s + "."
    }

    /// Adds a report for each finished month (up to the last three) that had operations and has no report yet.
    @discardableResult
    static func generateIfNeeded(ctx: ModelContext, rates: RateStore = .shared, base: String? = nil,
                                 now: Date = Date(), cal: Calendar = .current) -> [AppNotice] {
        let base = base ?? (UserDefaults.standard.string(forKey: "baseCurrency") ?? "UZS")
        let current = monthStart(now, cal: cal)
        let existing = (try? ctx.fetch(FetchDescriptor<AppNotice>())) ?? []
        let done = Set(existing.filter { $0.kind == kind }.map { monthStart($0.periodStart, cal: cal) })
        let txs = (try? ctx.fetch(FetchDescriptor<FinTransaction>())) ?? []
        let cats = FinanceEngine.categories(ctx)
        var added: [AppNotice] = []
        for back in (1...3).reversed() {
            guard let month = cal.date(byAdding: .month, value: -back, to: current), !done.contains(month) else { continue }
            let r = build(month: month, transactions: txs, categories: cats, accounts: FinanceEngine.accounts(ctx),
                          rates: rates, base: base, cal: cal)
            guard !r.isEmpty else { continue }
            let n = AppNotice(kind: kind, title: title(for: month), body: summaryLine(r, base: base), periodStart: month,
                              createdAt: now)
            ctx.insert(n)
            added.append(n)
        }
        if !added.isEmpty { try? ctx.save() }
        updateBadge(ctx)
        return added
    }

    static func unreadCount(_ ctx: ModelContext) -> Int {
        (try? ctx.fetchCount(FetchDescriptor<AppNotice>(predicate: #Predicate { !$0.isRead }))) ?? 0
    }

    /// The app icon shows the number of unread messages, like Messages does.
    static func updateBadge(_ ctx: ModelContext) {
        guard !Sandbox.active else { return }
        UNUserNotificationCenter.current().setBadgeCount(unreadCount(ctx))
    }

    static func markRead(_ n: AppNotice, ctx: ModelContext) {
        guard !n.isRead else { return }
        n.isRead = true
        try? ctx.save()
        updateBadge(ctx)
    }

    static func markAllRead(ctx: ModelContext) {
        let all = (try? ctx.fetch(FetchDescriptor<AppNotice>(predicate: #Predicate { !$0.isRead }))) ?? []
        all.forEach { $0.isRead = true }
        try? ctx.save()
        updateBadge(ctx)
    }

    /// On the 1st of every month at 9:00, when the month before is complete.
    static func scheduleReminder(enabled: Bool) {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [reminderID])
        guard enabled, !Sandbox.active else { return }
        let content = UNMutableNotificationContent()
        content.title = "Oylik hisobot tayyor"
        content.body = "O'tgan oyda qancha kirim va chiqim bo'ldi, pul eng ko'p nimalarga ketdi — ko'rish uchun bosing."
        content.sound = .default
        content.badge = 1
        content.userInfo = ["open": "notices"]
        var comps = DateComponents()
        comps.day = 1
        comps.hour = 9
        let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: true)
        center.add(UNNotificationRequest(identifier: reminderID, content: content, trigger: trigger))
    }
}
