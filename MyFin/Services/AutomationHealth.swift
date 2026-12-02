import Foundation
import SwiftData

/// iOS never says when a Shortcuts automation was skipped or stopped working. The only signal is silence: a card
/// that used to get bank messages every few days suddenly gets none. This watches for that.
enum AutomationHealth {
    static let noticeKind = "automationQuiet"
    /// A card counts as quiet after this long without a bank message …
    static let quietAfter: TimeInterval = 3 * 24 * 3600
    /// … but only if it was busy before: at least this many bank-reported operations in the 30 days up to its
    /// last message. A rarely used card (a salary card) stays silent without a warning.
    static let busyCount = 6

    struct Quiet {
        let account: Account
        let lastMessage: Date
    }

    /// Bank-reported = written by an SMS or a bank app notification (not by hand, Apple Pay or a receipt).
    static func isBankReported(_ t: FinTransaction) -> Bool {
        t.source == .sms || t.source == .notification
    }

    static func lastBankMessage(for account: Account, in txs: [FinTransaction]) -> Date? {
        txs.filter { isBankReported($0) && ($0.accountID == account.id || $0.toAccountID == account.id) }
            .map(\.date).max()
    }

    static func quietCards(ctx: ModelContext, now: Date = Date()) -> [Quiet] {
        let accounts = ((try? ctx.fetch(FetchDescriptor<Account>(sortBy: [SortDescriptor(\.sortOrder)]))) ?? [])
            .filter { $0.kind == .card && !$0.isArchived }
        let txs = (try? ctx.fetch(FetchDescriptor<FinTransaction>())) ?? []
        return accounts.compactMap { a in
            let mine = txs.filter { isBankReported($0) && ($0.accountID == a.id || $0.toAccountID == a.id) }
            guard let last = mine.map(\.date).max(), now.timeIntervalSince(last) >= quietAfter else { return nil }
            let monthBefore = last.addingTimeInterval(-30 * 24 * 3600)
            guard mine.filter({ $0.date >= monthBefore }).count >= busyCount else { return nil }
            return Quiet(account: a, lastMessage: last)
        }
    }

    static func days(since date: Date, now: Date = Date()) -> Int {
        max(1, Int(now.timeIntervalSince(date) / (24 * 3600)))
    }

    /// One notice per quiet spell of a card (keyed by the card's last message), in the bell inbox.
    @MainActor @discardableResult
    static func checkAndNotify(ctx: ModelContext, now: Date = Date()) -> [AppNotice] {
        let existing = ((try? ctx.fetch(FetchDescriptor<AppNotice>())) ?? []).filter { $0.kind == noticeKind }
        var added: [AppNotice] = []
        for q in quietCards(ctx: ctx, now: now) {
            let name = q.account.displayName
            guard !existing.contains(where: { abs($0.periodStart.timeIntervalSince(q.lastMessage)) < 1 && $0.title.contains(name) })
            else { continue }
            let n = AppNotice(
                kind: noticeKind,
                title: "\(name): \(days(since: q.lastMessage, now: now)) kundan beri bank xabari yo'q",
                body: "Oxirgi xabar \(q.lastMessage.uzShort) da kelgan. Odatda bu kartadan xabar tez-tez keladi — avtomatizatsiya ishga tushmay qolgan bo'lishi mumkin. Avtomatizatsiya → Jurnal'ni tekshiring; yozilmay qolgan SMS'ni nusxalab “Nusxalangan xabarni qo'shish” bilan qo'shing.",
                periodStart: q.lastMessage,
                createdAt: now)
            ctx.insert(n)
            added.append(n)
        }
        if !added.isEmpty {
            try? ctx.save()
            Reports.updateBadge(ctx)
        }
        return added
    }

    // MARK: Channels

    /// When each kind of automation last called MyFin (kept apart from the 30-entry journal, which can be cleared).
    static func markCall(source: String, at date: Date = Date()) {
        guard !Sandbox.active else { return }
        UserDefaults.standard.set(date.timeIntervalSince1970, forKey: "autoLast-\(source)")
    }

    static func lastCall(source: String) -> Date? {
        let t = UserDefaults.standard.double(forKey: "autoLast-\(source)")
        return t > 0 ? Date(timeIntervalSince1970: t) : nil
    }
}
