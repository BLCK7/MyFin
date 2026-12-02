import SwiftUI
import SwiftData
import Charts

/// The bell on the home screen: unread count drawn in the corner, like Messages.
struct NoticesBell: View {
    @Query(filter: #Predicate<AppNotice> { !$0.isRead }) private var unread: [AppNotice]
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: unread.isEmpty ? "bell" : "bell.fill")
                .symbolEffect(.bounce, value: unread.count)
                .overlay(alignment: .topTrailing) {
                    if !unread.isEmpty {
                        Text(unread.count > 9 ? "9+" : "\(unread.count)")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 4)
                            .frame(minWidth: 16, minHeight: 16)
                            .background(Color.red, in: Capsule())
                            .offset(x: 9, y: -7)
                            .accessibilityHidden(true)
                    }
                }
        }
        .accessibilityLabel(unread.isEmpty ? "Bildirishnomalar" : "Bildirishnomalar, \(unread.count) ta yangi")
        .accessibilityIdentifier("noticesBell")
    }
}

struct NoticesView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \AppNotice.createdAt, order: .reverse) private var notices: [AppNotice]
    @AppStorage("monthlyReportNotify") private var notify = true

    var body: some View {
        List {
            Section {
                NavigationLink {
                    MonthlyReportView(month: Reports.monthStart(Date()))
                } label: {
                    Label("Joriy oy (\(Date().uzMonthYear)) — hozirgacha", systemImage: "chart.pie")
                }
            }
            if notices.isEmpty {
                Section {
                    ContentUnavailableView("Hozircha xabar yo'q", systemImage: "bell.slash",
                                           description: Text("Har oy boshida o'tgan oyning hisoboti shu yerga keladi."))
                }
            } else {
                Section("Xabarlar") {
                    ForEach(notices) { n in
                        NavigationLink {
                            if n.kind == AutomationHealth.noticeKind {
                                AutomationView()
                                    .onAppear { Reports.markRead(n, ctx: context) }
                            } else {
                                MonthlyReportView(month: n.periodStart)
                                    .onAppear { Reports.markRead(n, ctx: context) }
                            }
                        } label: {
                            row(n)
                        }
                    }
                    .onDelete { idx in
                        idx.map { notices[$0] }.forEach { context.delete($0) }
                        try? context.save()
                        Reports.updateBadge(context)
                    }
                }
            }
            Section {
                Toggle("Oy boshida bildirishnoma", isOn: $notify)
            } footer: {
                Text("Har oyning 1-kuni soat 9:00 da o'tgan oyning to'liq hisoboti keladi.")
            }
        }
        .scrollContentBackground(.hidden)
        .screenBackground()
        .navigationTitle("Bildirishnomalar")
        .toolbar {
            if notices.contains(where: { !$0.isRead }) {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Hammasi o'qildi") { Reports.markAllRead(ctx: context) }
                }
            }
        }
        .onChange(of: notify) { _, on in Reports.scheduleReminder(enabled: on) }
    }

    private func row(_ n: AppNotice) -> some View {
        HStack(alignment: .top, spacing: 12) {
            if n.kind == AutomationHealth.noticeKind {
                IconBadge(icon: "antenna.radiowaves.left.and.right.slash", color: Palette.warning, size: 38)
            } else {
                IconBadge(icon: "chart.pie.fill", color: Palette.accent, size: 38)
            }
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text(n.title).font(.subheadline.weight(n.isRead ? .regular : .semibold))
                    Spacer()
                    if !n.isRead { Circle().fill(Color.red).frame(width: 8, height: 8) }
                }
                Text(n.body).font(.caption).foregroundStyle(.secondary).lineLimit(3)
                Text(n.createdAt.uzDate).font(.caption2).foregroundStyle(.tertiary)
            }
        }
        .padding(.vertical, 2)
    }
}

struct MonthlyReportView: View {
    let month: Date
    @Query private var transactions: [FinTransaction]
    @Query(sort: \FinCategory.sortOrder) private var categories: [FinCategory]
    @Query(sort: \Account.sortOrder) private var accounts: [Account]
    @Environment(RateStore.self) private var rates
    @AppStorage("baseCurrency") private var base = "UZS"
    @State private var selectedAngle: Double?

    private var report: MonthlyReportData {
        Reports.build(month: month, transactions: transactions, categories: categories, accounts: accounts,
                      rates: rates, base: base)
    }

    var body: some View {
        let r = report
        ScrollView {
            VStack(spacing: 14) {
                totals(r)
                if r.expense > 0 {
                    donut(r)
                    categoryList(r)
                }
                if !r.topMerchants.isEmpty { merchants(r) }
                if !r.biggest.isEmpty { biggest(r) }
                if !r.incomeSlices.isEmpty { income(r) }
                if r.isEmpty {
                    ContentUnavailableView("Bu oyda operatsiya yo'q", systemImage: "tray")
                }
            }
            .padding(.horizontal)
            .padding(.bottom, 32)
        }
        .screenBackground()
        .navigationTitle(month.uzMonthYear)
        .navigationBarTitleDisplayMode(.inline)
    }

    private func totals(_ r: MonthlyReportData) -> some View {
        GlassCard(padding: 18, tint: Palette.accent) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    stat("Kirim", r.income, Palette.income, "arrow.down.circle.fill")
                    stat("Chiqim", r.expense, Palette.expense, "arrow.up.circle.fill")
                }
                Divider().opacity(0.3)
                HStack {
                    Text("Farq").font(.subheadline).foregroundStyle(.secondary)
                    Spacer()
                    AmountText(value: r.net, currency: base, font: .headline, signed: true,
                               color: r.net >= 0 ? Palette.income : Palette.expense)
                }
                if abs(r.saved) >= 0.01 {
                    HStack {
                        Label(r.saved >= 0 ? "Jamg'armaga qo'shildi" : "Jamg'armadan olindi", systemImage: "tray.full.fill")
                            .font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        AmountText(value: abs(r.saved), currency: base, font: .caption.weight(.semibold),
                                   color: Color(hex: "#7C3AED"))
                    }
                }
                HStack {
                    Text("Kuniga o'rtacha chiqim").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    AmountText(value: r.dailyExpense, currency: base, font: .caption.weight(.semibold))
                }
                if let ch = r.expenseChange {
                    Label(ch >= 0 ? "Chiqim o'tgan oydan \(Int(ch.rounded()))% ko'p"
                                  : "Chiqim o'tgan oydan \(Int((-ch).rounded()))% kam",
                          systemImage: ch >= 0 ? "arrow.up.right" : "arrow.down.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(ch >= 0 ? Palette.expense : Palette.income)
                }
            }
        }
    }

    private func stat(_ title: String, _ value: Double, _ color: Color, _ icon: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(title, systemImage: icon).font(.caption.weight(.semibold)).foregroundStyle(color)
            AmountText(value: value, currency: base, font: .title3.weight(.bold))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The slice under the finger, else the biggest one.
    private func focused(_ r: MonthlyReportData) -> CategorySlice? {
        guard let a = selectedAngle else { return r.expenseSlices.first }
        var acc = 0.0
        for s in r.expenseSlices {
            acc += s.amount
            if a <= acc { return s }
        }
        return r.expenseSlices.last
    }

    private func donut(_ r: MonthlyReportData) -> some View {
        let f = focused(r)
        return GlassCard {
            VStack(alignment: .leading, spacing: 12) {
                Text("Pul nimalarga ketdi").font(.headline)
                ZStack {
                    Chart(r.expenseSlices) { s in
                        SectorMark(angle: .value("Summa", s.amount),
                                   innerRadius: .ratio(0.62),
                                   outerRadius: .ratio(s.name == f?.name ? 1 : 0.92),
                                   angularInset: 1.5)
                            .cornerRadius(5)
                            .foregroundStyle(Color(hex: s.colorHex))
                    }
                    .chartAngleSelection(value: $selectedAngle)
                    .frame(height: 240)
                    if let f {
                        VStack(spacing: 2) {
                            Image(systemName: f.icon).foregroundStyle(Color(hex: f.colorHex))
                            Text(f.name).font(.caption.weight(.semibold)).lineLimit(1)
                            AmountText(value: f.amount, currency: base, font: .subheadline.weight(.bold))
                            Text("\(Int(r.share(f).rounded()))%").font(.caption2).foregroundStyle(.secondary)
                        }
                        .frame(width: 120)
                    }
                }
                if let top = r.expenseSlices.first {
                    Label("Eng ko'p: \(top.name) — \(Int(r.share(top).rounded()))%", systemImage: "crown.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Palette.warning)
                }
            }
        }
    }

    private func categoryList(_ r: MonthlyReportData) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "Kategoriyalar bo'yicha")
            GlassCard(padding: 12) {
                VStack(spacing: 12) {
                    ForEach(Array(r.expenseSlices.enumerated()), id: \.element.id) { i, s in
                        HStack(spacing: 10) {
                            IconBadge(icon: s.icon, color: Color(hex: s.colorHex), size: 32)
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text(s.name).font(.subheadline.weight(i < 3 ? .semibold : .regular)).lineLimit(1)
                                    Spacer()
                                    AmountText(value: s.amount, currency: base, font: .subheadline.weight(.semibold))
                                }
                                ProgressCapsule(progress: r.share(s) / 100, color: Color(hex: s.colorHex))
                                    .frame(height: 5)
                            }
                            Text("\(Int(r.share(s).rounded()))%")
                                .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                .frame(width: 38, alignment: .trailing)
                        }
                    }
                }
            }
        }
    }

    private func merchants(_ r: MonthlyReportData) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "Eng ko'p pul ketgan joylar")
            GlassCard(padding: 12) {
                VStack(spacing: 10) {
                    ForEach(Array(r.topMerchants.enumerated()), id: \.element.id) { i, m in
                        HStack {
                            Text("\(i + 1)").font(.caption.weight(.bold)).foregroundStyle(.secondary).frame(width: 18)
                            Text(m.name).font(.subheadline).lineLimit(1)
                            Text("· \(m.count) marta").font(.caption).foregroundStyle(.secondary)
                            Spacer()
                            AmountText(value: m.amount, currency: base, font: .subheadline.weight(.semibold))
                        }
                    }
                }
            }
        }
    }

    private func biggest(_ r: MonthlyReportData) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "Eng katta xarajatlar")
            GlassCard(padding: 12) {
                VStack(spacing: 10) {
                    ForEach(r.biggest) { t in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(t.merchant.isEmpty ? t.categoryName : t.merchant).font(.subheadline).lineLimit(1)
                                Text("\(t.date.uzDay) · \(t.categoryName)").font(.caption2).foregroundStyle(.secondary)
                            }
                            Spacer()
                            AmountText(value: -t.amount, currency: t.currency, font: .subheadline.weight(.semibold), signed: true)
                        }
                    }
                }
            }
        }
    }

    private func income(_ r: MonthlyReportData) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "Kirim manbalari")
            GlassCard(padding: 12) {
                VStack(spacing: 10) {
                    ForEach(r.incomeSlices) { s in
                        HStack(spacing: 10) {
                            IconBadge(icon: s.icon, color: Color(hex: s.colorHex), size: 28)
                            Text(s.name).font(.subheadline)
                            Spacer()
                            AmountText(value: s.amount, currency: base, font: .subheadline.weight(.semibold),
                                       color: Palette.income)
                        }
                    }
                }
            }
        }
    }
}
