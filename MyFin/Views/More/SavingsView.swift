import SwiftUI
import SwiftData
import Charts

/// Savings: the pot (cash, dollars) and the cards linked to it — how much, putting money in or taking it out,
/// and every move so far, including the linked cards' own incomes and purchases.
struct SavingsView: View {
    @Query(sort: \FinTransaction.date, order: .reverse) private var transactions: [FinTransaction]
    @Query(sort: \Account.sortOrder) private var accounts: [Account]
    @Environment(RateStore.self) private var rates
    @AppStorage("baseCurrency") private var base = "UZS"
    @AppStorage("hideAmounts") private var hide = false
    @State private var moving: SavingsMove?
    @State private var editing: FinTransaction?

    private var balance: Savings.Balance { Savings.balance(transactions, accounts: accounts, rates: rates, base: base) }
    private var history: [Savings.Entry] { Savings.history(transactions, accounts: accounts) }

    var body: some View {
        let b = balance
        let items = history
        ScrollView {
            VStack(spacing: 16) {
                header(b)
                parts(b)
                HStack(spacing: 12) {
                    Button { moving = SavingsMove(deposit: true) } label: {
                        Label("Qo'shish", systemImage: "plus.circle.fill").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.glassProminent)
                    .accessibilityIdentifier("savingsDeposit")
                    Button { moving = SavingsMove(deposit: false) } label: {
                        Label("Olish", systemImage: "minus.circle.fill").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.glass)
                    .accessibilityIdentifier("savingsWithdraw")
                }
                .controlSize(.large)

                let points = Savings.timeline(transactions, accounts: accounts, rates: rates, base: base)
                if points.count >= 2 { chart(points) }

                VStack(alignment: .leading, spacing: 10) {
                    SectionHeader(title: "Tarix")
                    if items.isEmpty {
                        GlassCard {
                            Text("Hali hech narsa yo'q. “Qo'shish”ni bosing yoki chiqim qilayotganda “Jamg'arma” kategoriyasini tanlang — pul shu yerga o'tadi. Jamg'armadan olganda kirimda “Jamg'armadan” kategoriyasini tanlang. Kartani ham ulash mumkin: Hisoblar → karta → “Jamg'armaga ulangan”.")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    } else {
                        GlassCard(padding: 6) {
                            VStack(spacing: 0) {
                                ForEach(items) { e in
                                    Button {
                                        if e.tx.isSavings {
                                            moving = SavingsMove(deposit: e.tx.isSavingsDeposit, existing: e.tx)
                                        } else {
                                            editing = e.tx
                                        }
                                    } label: {
                                        row(e)
                                    }
                                    .buttonStyle(.plain)
                                    if e.id != items.last?.id { Divider().padding(.leading, 56) }
                                }
                            }
                        }
                    }
                }
            }
            .padding(.horizontal)
            .padding(.bottom, 32)
        }
        .screenBackground()
        .navigationTitle("Jamg'arma")
        .sheet(item: $moving) { m in SavingsMoveSheet(move: m) }
        .sheet(item: $editing) { TransactionEditor(existing: $0) }
    }

    private func header(_ b: Savings.Balance) -> some View {
        GlassCard(padding: 20, radius: 30, tint: Color(hex: "#7C3AED")) {
            VStack(alignment: .leading, spacing: 12) {
                Label("Jamg'armada", systemImage: "tray.full.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                AmountText(value: b.total, currency: base, font: .system(size: 36, weight: .bold, design: .rounded))
                    .accessibilityIdentifier("savingsTotal")
                Divider().opacity(0.4)
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Shu oy qo'shildi").font(.caption).foregroundStyle(.secondary)
                        AmountText(value: b.monthIn, currency: base, font: .subheadline.weight(.semibold), color: Palette.income)
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 2) {
                        Text("Shu oy olindi").font(.caption).foregroundStyle(.secondary)
                        AmountText(value: b.monthOut, currency: base, font: .subheadline.weight(.semibold), color: Palette.expense)
                    }
                }
            }
        }
    }

    /// Where the savings are: cash, dollars, each linked card.
    private func parts(_ b: Savings.Balance) -> some View {
        GlassCard(padding: 6) {
            VStack(spacing: 0) {
                let cashKeys = b.cash.keys.sorted { $0 == base ? true : ($1 == base ? false : $0 < $1) }
                partRow(icon: "banknote.fill", color: "#10B981", title: "Naqd", subtitle: "Uydagi jamg'arma") {
                    VStack(alignment: .trailing, spacing: 2) {
                        if cashKeys.isEmpty {
                            AmountText(value: 0, currency: base, font: .subheadline.weight(.bold))
                        }
                        ForEach(cashKeys, id: \.self) { c in
                            AmountText(value: b.cash[c] ?? 0, currency: c, font: .subheadline.weight(.bold))
                        }
                    }
                }
                .accessibilityIdentifier("savingsPartCash")
                Divider().padding(.leading, 56)
                partRow(icon: "dollarsign.circle.fill", color: "#22C55E", title: "Dollar",
                        subtitle: b.dollars == 0 ? "Naqd dollar" : "≈ " + Money.format(rates.convert(b.dollars, from: "USD", to: base), base)) {
                    AmountText(value: b.dollars, currency: "USD", font: .subheadline.weight(.bold))
                }
                .accessibilityIdentifier("savingsPartDollar")
                if b.cards.isEmpty {
                    Divider().padding(.leading, 56)
                    partRow(icon: "creditcard.fill", color: "#7C8CFF", title: "Karta",
                            subtitle: "Ulash: Hisoblar → karta → “Jamg'armaga ulangan”") { EmptyView() }
                } else {
                    ForEach(b.cards) { c in
                        Divider().padding(.leading, 56)
                        partRow(icon: "creditcard.fill", color: c.account.colorHex, title: c.account.displayName,
                                subtitle: "Karta · jamg'armaga ulangan") {
                            AmountText(value: c.account.balance, currency: c.account.currency, font: .subheadline.weight(.bold))
                        }
                        .accessibilityIdentifier("savingsPartCard")
                    }
                }
            }
        }
    }

    private func partRow<Trailing: View>(icon: String, color: String, title: String, subtitle: String,
                                         @ViewBuilder trailing: () -> Trailing) -> some View {
        HStack(spacing: 12) {
            IconBadge(icon: icon, color: Color(hex: color), size: 38)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.semibold)).lineLimit(1)
                Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer()
            trailing()
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 10)
    }

    private func chart(_ points: [Savings.Point]) -> some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 8) {
                Text("O'sish").font(.headline)
                Chart(points) { p in
                    AreaMark(x: .value("Sana", p.date), y: .value("Jamg'arma", p.value))
                        .interpolationMethod(.stepEnd)
                        .foregroundStyle(Color(hex: "#7C3AED").opacity(0.25).gradient)
                    LineMark(x: .value("Sana", p.date), y: .value("Jamg'arma", p.value))
                        .interpolationMethod(.stepEnd)
                        .foregroundStyle(Color(hex: "#7C3AED"))
                }
                .chartYAxis {
                    AxisMarks { v in
                        AxisGridLine()
                        AxisValueLabel { if let d = v.as(Double.self) { Text(Money.compact(d)) } }
                    }
                }
                .frame(height: 160)
            }
        }
    }

    private func row(_ e: Savings.Entry) -> some View {
        let t = e.tx
        let name = e.account?.displayName
        let title: String
        let detail: String?
        let icon: String
        let color: Color
        switch e.kind {
        case .potIn:
            title = "Qo'shildi"; detail = name.map { "← " + $0 } ?? "Hisobsiz"
            icon = "tray.and.arrow.down.fill"; color = Palette.income
        case .potOut:
            title = "Olindi"; detail = name.map { "→ " + $0 } ?? "Hisobsiz"
            icon = "tray.and.arrow.up.fill"; color = Palette.expense
        case .cardIn:
            title = t.kind == .transfer ? "O'tkazma" : (t.merchant.isEmpty ? (t.categoryName.isEmpty ? "Kirim" : t.categoryName) : t.merchant)
            detail = name.map { "→ " + $0 }
            icon = "arrow.down.circle.fill"; color = Palette.income
        case .cardOut:
            title = t.kind == .transfer ? "O'tkazma" : (t.merchant.isEmpty ? (t.categoryName.isEmpty ? "Chiqim" : t.categoryName) : t.merchant)
            detail = name.map { "← " + $0 }
            icon = "arrow.up.circle.fill"; color = Palette.expense
        case .inside:
            title = "Jamg'arma ichida"
            if t.kind == .transfer {
                let to = accounts.first { $0.id == t.toAccountID }?.displayName ?? ""
                detail = (name ?? "") + " → " + to
            } else {
                detail = name.map { t.isSavingsWithdrawal || t.kind == .income ? "Naqddan → " + $0 : $0 + " → naqd" }
            }
            icon = "arrow.left.arrow.right.circle.fill"; color = .secondary
        }
        return HStack(spacing: 12) {
            IconBadge(icon: icon, color: color, size: 38)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.subheadline.weight(.semibold)).lineLimit(1)
                Text([detail, t.note.isEmpty ? nil : t.note].compactMap { $0 }.joined(separator: " · "))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Text(t.date.uzDate).font(.caption2).foregroundStyle(.tertiary)
            }
            Spacer()
            if e.sign == 0 {
                AmountText(value: e.amount, currency: t.currency, font: .subheadline.weight(.bold), color: .secondary)
            } else {
                AmountText(value: e.sign * e.amount,
                           currency: e.kind == .cardIn && t.kind == .transfer ? (e.account?.currency ?? t.currency) : t.currency,
                           font: .subheadline.weight(.bold), signed: true, color: color)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 10)
        .contentShape(Rectangle())
    }
}

struct SavingsMove: Identifiable {
    var deposit: Bool
    var existing: FinTransaction? = nil
    let id = UUID()
}

/// Putting money in (from an account, or savings you already had) or taking it out (to an account).
struct SavingsMoveSheet: View {
    let move: SavingsMove
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Query(sort: \Account.sortOrder) private var accounts: [Account]
    @Query private var transactions: [FinTransaction]
    @Environment(RateStore.self) private var rates
    @AppStorage("baseCurrency") private var base = "UZS"
    @State private var amountText = ""
    @State private var accountID: UUID?
    @State private var currency = "UZS"
    @State private var note = ""
    @State private var date = Date()
    @State private var loaded = false
    @State private var confirmDelete = false

    private var deposit: Bool { move.deposit }
    private var active: [Account] { accounts.filter { !$0.isArchived } }
    private var account: Account? { active.first { $0.id == accountID } }
    private var amount: Double? { SMSParser.parseNumber(amountText.replacingOccurrences(of: " ", with: "")) }
    private var available: Double {
        var v = Savings.balance(transactions, accounts: accounts, rates: rates, base: base).byCurrency[currency] ?? 0
        if let e = move.existing, e.currency == currency { v += e.isSavingsDeposit ? -e.amount : e.amount }
        return v
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Summa") {
                    AmountField(title: "0", text: $amountText, currency: account?.currency ?? currency)
                        .accessibilityIdentifier("savingsAmount")
                }
                Section {
                    Picker(deposit ? "Qaysi hisobdan" : "Qaysi hisobga", selection: $accountID) {
                        Text(deposit ? "Hisobsiz — bor jamg'arma" : "Hisobsiz — naqd qo'lga").tag(UUID?.none)
                        ForEach(active) { a in
                            Text("\(a.displayName) · \(Money.format(a.balance, a.currency))").tag(UUID?.some(a.id))
                        }
                    }
                    .pickerStyle(.navigationLink)
                    if account == nil {
                        Picker("Valyuta", selection: $currency) {
                            ForEach(["UZS", "USD", "EUR", "RUB"], id: \.self) { Text($0).tag($0) }
                        }
                    }
                } header: {
                    Text(deposit ? "Qayerdan" : "Qayerga")
                } footer: {
                    if deposit {
                        Text(account == nil
                             ? "Hisoblardagi pul o'zgarmaydi: oldindan bor jamg'armangizni kiritish uchun."
                             : "Summa tanlangan hisobdan ayriladi va jamg'armaga qo'shiladi.")
                    } else {
                        Text("Jamg'armada \(Money.format(available, currency)) bor.")
                    }
                }
                Section {
                    TextField("Izoh (masalan, ta'til uchun)", text: $note, axis: .vertical)
                    DatePicker("Sana", selection: $date)
                }
                if move.existing != nil {
                    Section {
                        Button("O'chirish", role: .destructive) { confirmDelete = true }
                    }
                }
            }
            .keyboardAware()
            .navigationTitle(deposit ? "Jamg'armaga qo'shish" : "Jamg'armadan olish")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Bekor") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Saqlash", action: save).disabled((amount ?? 0) <= 0)
                }
            }
            .confirmationDialog("O'chirilsinmi?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("O'chirish", role: .destructive) {
                    guard let e = move.existing else { return }
                    let ctx = context
                    dismiss()
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(450))
                        FinanceEngine.delete(e, ctx: ctx)
                    }
                }
            } message: {
                Text("Hisob balansi ham qaytariladi.")
            }
            .onAppear(perform: load)
            .onChange(of: accountID) { _, _ in if let a = account { currency = a.currency } }
        }
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        if let e = move.existing {
            amountText = Money.editString(e.amount, e.currency)
            accountID = e.accountID
            currency = e.currency
            note = e.note
            date = e.date
        } else {
            // Saving usually comes from the account with the most money; taking out goes to cash.
            // Cards linked to savings are already savings, so they are never the default.
            let spendable = active.filter { !$0.savingsLinked }
            accountID = deposit
                ? spendable.max { rates.convert($0.balance, from: $0.currency, to: base) < rates.convert($1.balance, from: $1.currency, to: base) }?.id
                : (spendable.first(where: { $0.kind == .cash })?.id ?? spendable.first?.id)
            currency = account?.currency ?? base
        }
    }

    private func save() {
        guard let a = amount, a > 0 else { return }
        let cur = account?.currency ?? currency
        if let e = move.existing { FinanceEngine.delete(e, ctx: context) }
        Savings.move(deposit: deposit, amount: a, currency: cur, accountID: account?.id, note: note, date: date, ctx: context)
        Haptics.success()
        dismiss()
    }
}

/// The number pad has no return key and, while it is up, the form keeps snapping back to the amount
/// field, so the rows under the pad could not be reached. Starting to scroll now closes the keyboard,
/// and a "Tayyor" key closes it too.
struct KeyboardAware: ViewModifier {
    func body(content: Content) -> some View {
        content
            .scrollDismissesKeyboard(.immediately)
            // With the keyboard up, a swipe went to the sheet instead of the form, so nothing scrolled.
            .presentationContentInteraction(.scrolls)
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Tayyor") {
                        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                    }
                    .fontWeight(.semibold)
                }
            }
    }
}

extension View {
    func keyboardAware() -> some View { modifier(KeyboardAware()) }
}
