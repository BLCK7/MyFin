import SwiftUI
import SwiftData
import Charts

/// One savings pot: how much is in it, putting money in or taking it out, and every move so far.
struct SavingsView: View {
    @Query(sort: \FinTransaction.date, order: .reverse) private var transactions: [FinTransaction]
    @Query(sort: \Account.sortOrder) private var accounts: [Account]
    @Environment(RateStore.self) private var rates
    @AppStorage("baseCurrency") private var base = "UZS"
    @AppStorage("hideAmounts") private var hide = false
    @State private var moving: SavingsMove?

    private var balance: Savings.Balance { Savings.balance(transactions, rates: rates, base: base) }
    private var history: [FinTransaction] { Savings.history(transactions) }

    var body: some View {
        let b = balance
        let items = history
        ScrollView {
            VStack(spacing: 16) {
                header(b)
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

                let points = Savings.timeline(transactions, rates: rates, base: base)
                if points.count >= 2 { chart(points) }

                VStack(alignment: .leading, spacing: 10) {
                    SectionHeader(title: "Tarix")
                    if items.isEmpty {
                        GlassCard {
                            Text("Hali hech narsa yo'q. “Qo'shish”ni bosing yoki chiqim qilayotganda “Jamg'arma” kategoriyasini tanlang — pul shu yerga o'tadi. Jamg'armadan olganda kirimda “Jamg'armadan” kategoriyasini tanlang.")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    } else {
                        GlassCard(padding: 6) {
                            VStack(spacing: 0) {
                                ForEach(items) { t in
                                    Button { moving = SavingsMove(deposit: t.isSavingsDeposit, existing: t) } label: {
                                        row(t)
                                    }
                                    .buttonStyle(.plain)
                                    if t.id != items.last?.id { Divider().padding(.leading, 56) }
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
    }

    private func header(_ b: Savings.Balance) -> some View {
        GlassCard(padding: 20, radius: 30, tint: Color(hex: "#7C3AED")) {
            VStack(alignment: .leading, spacing: 12) {
                Label("Jamg'armada", systemImage: "tray.full.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                AmountText(value: b.total, currency: base, font: .system(size: 36, weight: .bold, design: .rounded))
                    .accessibilityIdentifier("savingsTotal")
                if b.byCurrency.count > 1 || (b.byCurrency.count == 1 && b.byCurrency.keys.first != base) {
                    HStack(spacing: 14) {
                        ForEach(b.byCurrency.keys.sorted(), id: \.self) { c in
                            AmountText(value: b.byCurrency[c] ?? 0, currency: c, font: .subheadline.weight(.semibold))
                        }
                    }
                    .foregroundStyle(.secondary)
                }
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

    private func row(_ t: FinTransaction) -> some View {
        let isIn = t.isSavingsDeposit
        let account = accounts.first { $0.id == t.accountID }
        return HStack(spacing: 12) {
            IconBadge(icon: isIn ? "tray.and.arrow.down.fill" : "tray.and.arrow.up.fill",
                      color: isIn ? Palette.income : Palette.expense, size: 38)
            VStack(alignment: .leading, spacing: 3) {
                Text(isIn ? "Qo'shildi" : "Olindi").font(.subheadline.weight(.semibold))
                Text([account.map { (isIn ? "← " : "→ ") + $0.displayName } ?? "Hisobsiz",
                      t.note.isEmpty ? nil : t.note].compactMap { $0 }.joined(separator: " · "))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Text(t.date.uzDate).font(.caption2).foregroundStyle(.tertiary)
            }
            Spacer()
            AmountText(value: isIn ? t.amount : -t.amount, currency: t.currency, font: .subheadline.weight(.bold),
                       signed: true, color: isIn ? Palette.income : Palette.expense)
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
        var v = Savings.balance(transactions, rates: rates, base: base).byCurrency[currency] ?? 0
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
            accountID = active.first(where: { $0.kind == .cash })?.id ?? active.first?.id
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

/// Keeps fields reachable above the keyboard: extra room under the scroll content while it is shown,
/// drag-to-dismiss, and a "Tayyor" key (the number pad has no return key).
struct KeyboardAware: ViewModifier {
    @State private var height: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .contentMargins(.bottom, height, for: .scrollContent)
            .scrollDismissesKeyboard(.interactively)
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)) { n in
                guard let f = n.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
                let screenHeight = (n.object as? UIScreen)?.bounds.height ?? f.maxY
                height = f.minY >= screenHeight ? 0 : f.height
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
                height = 0
            }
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
