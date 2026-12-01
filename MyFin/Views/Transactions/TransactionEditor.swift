import SwiftUI
import SwiftData
import UserNotifications

struct TransactionEditor: View {
    var existing: FinTransaction? = nil
    var presetKind: TxKind = .expense
    var presetAccountID: UUID? = nil
    var prefill: TxPrefill? = nil

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Query(sort: \Account.sortOrder) private var accounts: [Account]
    @Query(sort: \FinCategory.sortOrder) private var categories: [FinCategory]

    @State private var kind: TxKind = .expense
    @State private var amountText = ""
    @State private var toAmountText = ""
    @State private var accountID: UUID?
    @State private var toAccountID: UUID?
    @State private var category = ""
    @State private var merchant = ""
    @State private var note = ""
    @State private var date = Date()
    @State private var loaded = false
    @State private var confirmDelete = false

    private var activeAccounts: [Account] { accounts.filter { !$0.isArchived } }
    private var fromAccount: Account? { accounts.first { $0.id == accountID } }
    private var toAccount: Account? { accounts.first { $0.id == toAccountID } }
    /// An existing operation keeps its own currency (a 10 USD purchase on a UZS card stays 10 USD) unless the
    /// account is changed.
    private var currency: String {
        if let t = existing, t.accountID == accountID { return t.currency }
        return fromAccount?.currency ?? "UZS"
    }
    private var needsToAmount: Bool {
        kind == .transfer && toAccount != nil && toAccount?.currency != fromAccount?.currency
    }
    private var kindCategories: [FinCategory] { categories.filter { $0.kind == kind } }

    private var isValid: Bool {
        guard let a = parseAmount(amountText), a > 0, accountID != nil else { return false }
        if kind == .transfer {
            guard let to = toAccountID, to != accountID else { return false }
        }
        return true
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Turi", selection: $kind) {
                        ForEach(TxKind.allCases) { k in
                            Text(k.title).tag(k)
                        }
                    }
                    .pickerStyle(.segmented)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                }

                Section("Summa") {
                    AmountField(title: "0", text: $amountText, currency: currency)
                }

                // Right under the amount, so the number pad never hides the shop and the note.
                if kind != .transfer { details }

                Section(kind == .transfer ? "Qayerdan" : "Hisob") {
                    accountPicker(selection: $accountID, exclude: nil)
                }

                if kind == .transfer {
                    Section("Qayerga") {
                        accountPicker(selection: $toAccountID, exclude: accountID)
                    }
                    if needsToAmount, let to = toAccount {
                        Section {
                            AmountField(title: "Tushadigan summa", text: $toAmountText, currency: to.currency)
                        } header: {
                            Text("Tushadigan summa (\(to.currency))")
                        } footer: {
                            Text("Bo'sh qoldirilsa, MB kursi bo'yicha hisoblanadi.")
                        }
                    }
                } else {
                    Section {
                        CategoryGrid(categories: kindCategories, selection: $category)
                    } header: {
                        Text("Kategoriya")
                    } footer: {
                        if kind == .expense && category == SeedData.goalCategory {
                            Label("Bu pul jamg'armaga qo'shiladi va chiqim hisoblanmaydi. Ko'rish: Ko'proq → Jamg'arma.",
                                  systemImage: "tray.and.arrow.down.fill")
                        } else if kind == .income && category == SeedData.savingsOutCategory {
                            Label("Bu pul jamg'armadan olinadi va kirim hisoblanmaydi.", systemImage: "tray.and.arrow.up.fill")
                        }
                    }
                }

                if kind == .transfer { details }

                if let src = existing?.source ?? prefill?.source, src != .manual {
                    let raw = existing?.rawText ?? prefill?.rawText ?? ""
                    Section("Manba") {
                        Label(src.title, systemImage: src.icon)
                        if existing?.provisional == true {
                            Label("Bank hali tasdiqlamagan: faqat to'lov ilovasi yoki Wallet xabar bergan. Bank xabari kelsa, avtomatik birlashadi.",
                                  systemImage: "clock.badge.questionmark")
                                .font(.caption)
                                .foregroundStyle(Palette.warning)
                        }
                        if let url = Self.receiptURL(in: raw) {
                            Link(destination: url) {
                                Label("Elektron chekni ochish", systemImage: "doc.text.magnifyingglass")
                            }
                        }
                        if !raw.isEmpty {
                            Text(raw).font(.caption).foregroundStyle(.secondary).lineLimit(8)
                        }
                    }
                }

                if existing != nil {
                    Section {
                        Button("Operatsiyani o'chirish", role: .destructive) { confirmDelete = true }
                    }
                }
            }
            .keyboardAware()
            .navigationTitle(existing == nil ? "Yangi operatsiya" : "Tahrirlash")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Bekor") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Saqlash") { save() }
                        .disabled(!isValid)
                }
            }
            .confirmationDialog("O'chirilsinmi?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("O'chirish", role: .destructive) {
                    guard let existing else { return dismiss() }
                    let ctx = context
                    dismiss()
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(450))
                        FinanceEngine.delete(existing, ctx: ctx)
                    }
                }
            } message: {
                Text("Hisob balansi ham mos ravishda qaytariladi.")
            }
            .onAppear(perform: load)
            .onChange(of: kind) { _, newKind in
                if !kindCategories.contains(where: { $0.name == category }) {
                    category = newKind == .income ? "Boshqa kirim" : (newKind == .expense ? "Boshqa xarajat" : "")
                }
            }
        }
        .presentationDetents([.large])
    }

    private var details: some View {
        Section("Tafsilotlar") {
            if kind != .transfer {
                TextField(kind == .income ? "Kimdan / manba" : "Do'kon yoki xizmat", text: $merchant)
            }
            TextField("Izoh: nima uchun? (masalan, tushlik, onamga)", text: $note, axis: .vertical)
            DatePicker("Sana", selection: $date)
        }
    }

    @ViewBuilder
    private func accountPicker(selection: Binding<UUID?>, exclude: UUID?) -> some View {
        if activeAccounts.isEmpty {
            Text("Avval “Hisoblar” bo'limida hisob qo'shing").foregroundStyle(.secondary)
        } else {
            Picker("Hisob", selection: selection) {
                Text("Tanlang").tag(UUID?.none)
                ForEach(activeAccounts.filter { $0.id != exclude }) { a in
                    Label("\(a.displayName) · \(Money.format(a.balance, a.currency))", systemImage: a.kind.icon)
                        .tag(UUID?.some(a.id))
                }
            }
            .pickerStyle(.navigationLink)
        }
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        if let t = existing {
            kind = t.kind
            amountText = Money.editString(t.amount, t.currency)
            toAmountText = t.toAmount > 0 ? Money.editString(t.toAmount, toAccount?.currency ?? t.currency) : ""
            accountID = t.accountID
            toAccountID = t.toAccountID
            category = t.categoryName
            merchant = t.merchant
            note = t.note
            date = t.date
        } else if let p = prefill {
            kind = p.kind
            accountID = p.accountID ?? presetAccountID ?? FinanceEngine.defaultAutomationAccount(context)?.id
            if let a = p.amount {
                let target = accounts.first { $0.id == accountID }?.currency ?? p.currency
                let value = RateStore.shared.convert(a, from: p.currency, to: target)
                amountText = Money.editString(value, target)
            }
            category = p.category.isEmpty ? (p.kind == .income ? "Boshqa kirim" : "Boshqa xarajat") : p.category
            merchant = p.merchant
            note = p.note
            date = p.date
        } else {
            kind = presetKind
            accountID = presetAccountID ?? FinanceEngine.defaultAutomationAccount(context)?.id
            category = presetKind == .income ? "Boshqa kirim" : "Boshqa xarajat"
        }
    }

    static func receiptURL(in raw: String) -> URL? {
        guard let r = raw.range(of: #"https?://\S+"#, options: .regularExpression) else { return nil }
        let s = String(raw[r])
        return ReceiptParser.isReceiptURL(s) ? URL(string: s) : nil
    }

    private func save() {
        guard let amount = parseAmount(amountText), amount > 0 else { return }
        let toAmount = parseAmount(toAmountText) ?? 0
        let cat = kind == .transfer ? "" : (category.isEmpty ? FinanceEngine.guessCategory(text: merchant, kind: kind, ctx: context) : category)
        if let t = existing {
            let previousCategory = t.categoryName
            let accountChanged = t.accountID != accountID
            if t.balanceApplied { FinanceEngine.applyEffect(of: t, sign: -1, ctx: context) }
            t.kind = kind
            t.amount = amount
            t.currency = currency
            t.accountID = accountID
            t.toAccountID = kind == .transfer ? toAccountID : nil
            t.toAmount = kind == .transfer ? toAmount : 0
            t.categoryName = cat
            t.merchant = kind == .transfer ? "" : merchant
            t.note = note
            t.date = date
            t.balanceApplied = true
            if (t.needsReview || t.source != .manual) && previousCategory != cat && !cat.isEmpty {
                FinanceEngine.learn(category: cat, from: t, ctx: context)
            }
            t.needsReview = false
            // Choosing the card by hand settles where an unconfirmed payment belongs; a category or note edit
            // leaves it open so the bank's message can still merge into it.
            if accountChanged { t.provisional = false }
            FinanceEngine.applyEffect(of: t, sign: 1, ctx: context)
            try? context.save()
            UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: ["review-\(t.id.uuidString)"])
            WidgetSync.schedule(context)
        } else {
            FinanceEngine.addTransaction(kind: kind, amount: amount, currency: currency, accountID: accountID,
                                         toAccountID: kind == .transfer ? toAccountID : nil, toAmount: toAmount,
                                         category: cat, merchant: kind == .transfer ? "" : merchant, note: note,
                                         date: date, source: prefill?.source ?? .manual,
                                         rawText: prefill?.rawText ?? "", ctx: context)
        }
        Haptics.success()
        dismiss()
    }
}

struct CategoryGrid: View {
    let categories: [FinCategory]
    @Binding var selection: String

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 12) {
            ForEach(categories) { c in
                Button {
                    selection = c.name
                } label: {
                    VStack(spacing: 6) {
                        IconBadge(icon: c.icon, color: Color(hex: c.colorHex), size: 42)
                            .overlay {
                                if selection == c.name {
                                    RoundedRectangle(cornerRadius: 14).stroke(Color.primary, lineWidth: 2.5)
                                        .padding(-3)
                                }
                            }
                        Text(c.name)
                            .font(.caption2)
                            .lineLimit(2)
                            .multilineTextAlignment(.center)
                            .foregroundStyle(selection == c.name ? Color.primary : Color.secondary)
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.vertical, 6)
    }
}
