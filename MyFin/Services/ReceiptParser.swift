import Foundation

struct ReceiptInfo {
    var url: String
    var date: Date?
    var total: Double?
    var store: String
    var items: [String]
}

/// Reads Uzbek fiscal receipts: the ofd.soliq.uz page text and OCR of paper receipts or receipt screenshots.
///
/// What real receipts look like:
/// - total: "TO'LOV UCHUN: 37 960,00", "Jami to'lov 136,520.00", "JAMI 42,000", "Итого к оплате";
/// - paid lines repeat it: "To'landi (Click): 136 520,00", "Bank kartalari 136,520.00", "Naqd pul 0.00";
/// - every item carries "Shu jumladan QQS 12%: 1 713,21" — never a total;
/// - codes that are not money: "Sh.k./MXIK 4780022622270/02202003001091001", "Qadaq kodi 1632942",
///   "Sh.k / SKU 110244", "FM: 16420211629245", STIR, dates, times, "450ml", "2dona".
enum ReceiptParser {
    static func isReceiptURL(_ s: String) -> Bool {
        let l = s.lowercased()
        return l.hasPrefix("http") && (l.contains("soliq.uz") || l.contains("ofd.uz"))
    }

    static func date(from url: String) -> Date? {
        guard let c = URLComponents(string: url)?.queryItems?.first(where: { $0.name == "c" })?.value,
              c.count >= 12, c.allSatisfy(\.isNumber) else { return nil }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "Asia/Tashkent")
        if c.count >= 14 {
            f.dateFormat = "yyyyMMddHHmmss"
            return f.date(from: String(c.prefix(14)))
        }
        f.dateFormat = "yyyyMMddHHmm"
        return f.date(from: String(c.prefix(12)))
    }

    // MARK: Line kinds

    private static func re(_ p: String) -> NSRegularExpression {
        try! NSRegularExpression(pattern: p, options: [.caseInsensitive])
    }
    private static func has(_ r: NSRegularExpression, _ s: String) -> Bool {
        r.firstMatch(in: s, range: NSRange(location: 0, length: (s as NSString).length)) != nil
    }

    private static let apos = "['‘’ʻʼ`]?"
    private static let strongTotal = re(#"(?<!\p{L})(?:t?[o0]\#(apos)lov\s+uchun|jami\s+t[o0]\#(apos)lov|umumiy\s+summa|jami\s+summa|итого\s+к\s+оплате|к\s+оплате|total\s+due|grand\s+total)(?!\p{L})"#)
    private static let weakTotal = re(#"(?<!\p{L})(?:jami|итого?|всего|total|u?chun\s*:)(?!\p{L})"#)
    private static let paid = re(#"(?<!\p{L})(?:t[o0]\#(apos)landi|оплачено|bank\s+kart\p{L}*|naqd(?:\s+pul)?|наличн\p{L}*|безнал\p{L}*|plastik(?:\s+karta)?|humo|uzcard|click|payme|uzum)(?!\p{L})"#)
    private static let tax = re(#"(?<!\p{L})(?:qqs|ндс|vat|jumladan|в\s+т\.\s*ч|sh\.?\s?j)(?!\p{L})"#)
    private static let discount = re(#"(?<!\p{L})(?:chegirma|скидк\p{L}*|discount|обслуживан\p{L}*|xizmat\s+haqi|service|qaytim|сдача|bonus\p{L}*|бонус\p{L}*|keshbek|cashback)(?!\p{L})"#)
    /// Lines whose numbers are codes, never money.
    private static let meta = re(#"(?<!\p{L})(?:stir|inn|инн|mxik|ikpu|икпу|sku|sh\.?\s?k|qad[aoq]{1,3}\s*k[oa]d\p{L}*|k[oa]di|fm|fb|fp|fn|gv|zn|rrn|s/n|s/r|versiya|kassa|kassir|касса|кассир|terminal|терминал|smena|смена|chek\s*(?:№|n|raqami)|чек\s*№|savdo\s+cheki|tel|telefon|телефон|manzil|адрес|ko\#(apos)chasi|uy|mk)(?!\p{L})"#)
    private static let header = re(#"(?<!\p{L})(?:nomi|наименован\p{L}*)(?!\p{L})"#)

    // MARK: Amounts

    /// Not money: dates, times, percents, phones, units glued to numbers, "№ 153", codes of 8+ digits, "/13106".
    private static let notMoney = re([
        #"\d{1,2}[./-]\d{1,2}[./-]\d{2,4}"#, #"\d{4}-\d{2}-\d{2}"#,
        #"(?<!\d)\d{1,2}:\d{2}(?::\d{2})?(?!\d)"#,
        #"\d+(?:[.,]\d+)?\s?%"#,
        #"\+?998[\d\s()-]{7,}\d"#, #"\+\s?\d[\d\s()-]{7,}\d"#,
        #"(?<![\d.,])\d+(?:[.,]\d+)?\s?(?:kg|кг|gr?|гр?|ml|мл|l|л|шт|dona|pcs|mm|sm|см|мм)(?!\p{L})"#,
        #"(?<![\d.,])\d+(?=\p{L})"#,
        #"(?:№|#|(?<!\p{L})N)\s*:?\s*\d+"#,
        #"(?<![\d.,])\d{8,}(?!\d)"#,
        #"/\s*\d+"#,
    ].joined(separator: "|"))
    /// "136 520,00", "136,520.00", "42,000", "5000", "4 090,00": thousands groups of three, optional tiyin.
    private static let amountRE = try! NSRegularExpression(
        pattern: #"(?<![\d.,])(\d{1,3}(?:[ \x{00A0}\x{202F}.,'’]\d{3})+(?:[.,]\d{1,2})?|\d+(?:[.,]\d{1,2})?)(?!\d)"#)

    struct Amount { var value: Double; var formatted: Bool }

    /// `plain`: also accept ungrouped whole numbers of 6+ digits (only next to a total label).
    static func amounts(in line: String, plain: Bool = false) -> [Amount] {
        let ns = line as NSString
        let cleaned = notMoney.stringByReplacingMatches(in: line, range: NSRange(location: 0, length: ns.length),
                                                        withTemplate: " ")
        let cs = cleaned as NSString
        return amountRE.matches(in: cleaned, range: NSRange(location: 0, length: cs.length)).compactMap { m in
            let raw = cs.substring(with: m.range(at: 1))
            guard let v = SMSParser.parseNumber(raw), v > 0, v < 1_000_000_000 else { return nil }
            // A long run of digits with no grouping and no tiyin is an article number, not a price.
            let grouped = raw.contains { " \u{00A0}\u{202F},.'’".contains($0) }
            if !grouped && raw.count >= 6 && !plain { return nil }
            return Amount(value: v, formatted: grouped)
        }
    }

    /// Kept for callers that only need the numbers.
    static func numbers(in line: String) -> [Double] { amounts(in: line).map(\.value) }

    // MARK: Detection

    /// A fiscal receipt names its tax, seller or fiscal module; a bank screen does not.
    static func looksLikeReceipt(_ text: String) -> Bool {
        let low = text.lowercased()
        let fiscal = ["qqs", "stir", "mxik", "ikpu", "fiskal", "фискал", "инн", "ндс", "fm:", "sh.k", "kassir", "кассир",
                      "savdo cheki"]
        let other = ["uchun", "jami", "chek", "итого", "to'landi", "to‘landi", "kassa", "касса", "naqd", "bank kart"]
        let f = fiscal.filter { low.contains($0) }.count
        return f >= 2 || (f >= 1 && other.contains { low.contains($0) })
    }

    /// The text has a line that names the total (the page has finished loading).
    static func hasTotal(_ text: String) -> Bool {
        lines(of: text).contains { has(strongTotal, $0) || (has(weakTotal, $0) && !has(tax, $0)) }
    }

    private static func lines(of text: String) -> [String] {
        text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    // MARK: Parse

    static func parse(text: String, url: String) -> ReceiptInfo {
        let lines = lines(of: text)
        let (total, totalIndex) = findTotal(lines)
        let store = findStore(lines)
        let items = findItems(lines, end: totalIndex ?? lines.count, store: store)
        return ReceiptInfo(url: url, date: date(from: url), total: total, store: String(store.prefix(50)), items: items)
    }

    private static func moneyOnLine(_ lines: [String], _ i: Int, plain: Bool = false) -> [Amount] {
        has(meta, lines[i]) ? [] : amounts(in: lines[i], plain: plain)
    }

    /// The amount a label line points to: on the line itself, else alone on the next line.
    private static func labelled(_ lines: [String], _ i: Int) -> Double? {
        if let v = moneyOnLine(lines, i, plain: true).last(where: { $0.value >= 100 })?.value { return v }
        guard i + 1 < lines.count else { return nil }
        let next = lines[i + 1]
        guard !has(tax, next), !has(strongTotal, next), !has(weakTotal, next), !has(discount, next) else { return nil }
        let letters = next.unicodeScalars.filter { CharacterSet.letters.contains($0) }.count
        guard letters <= 4 else { return nil }
        return moneyOnLine(lines, i + 1, plain: true).first(where: { $0.value >= 100 })?.value
    }

    private static func findTotal(_ lines: [String]) -> (Double?, Int?) {
        var strong: [(Int, Double)] = []
        var weak: [(Int, Double)] = []
        var paidValues: [(kind: String, value: Double)] = []
        for (i, l) in lines.enumerated() {
            let isTax = has(tax, l), isDiscount = has(discount, l)
            if has(strongTotal, l), !isTax, let v = labelled(lines, i) { strong.append((i, v)); continue }
            if has(weakTotal, l), !isTax, !isDiscount, let v = labelled(lines, i) { weak.append((i, v)); continue }
            if has(paid, l), !isTax, !isDiscount, let v = moneyOnLine(lines, i).last?.value {
                let low = l.lowercased()
                let kind = low.contains("naqd") || low.contains("налич") ? "cash"
                    : low.contains("landi") || low.contains("оплачено") ? "paid" : "card"
                paidValues.append((kind, v))
            }
        }
        let paidTotal: Double? = {
            if let p = paidValues.last(where: { $0.kind == "paid" }) { return p.value }
            let cash = paidValues.filter { $0.kind == "cash" }.map(\.value).max() ?? 0
            let card = paidValues.filter { $0.kind == "card" }.map(\.value).max() ?? 0
            return cash + card > 0 ? cash + card : nil
        }()
        func pick(_ c: [(Int, Double)]) -> (Double?, Int?) {
            guard !c.isEmpty else { return (nil, nil) }
            // A value the paid lines confirm wins; otherwise the last label (a subtotal comes before the total).
            if let p = paidTotal, let hit = c.last(where: { abs($0.1 - p) < 0.01 }) { return (hit.1, hit.0) }
            let last = c[c.count - 1]
            return (last.1, last.0)
        }
        if !strong.isEmpty { return pick(strong) }
        if !weak.isEmpty { return pick(weak) }
        if let p = paidTotal { return (p, nil) }

        // No label at all: an amount printed twice (total and paid), else the largest formatted amount.
        var counts: [Double: Int] = [:]
        var formatted: [Double] = []
        for (i, l) in lines.enumerated() where !has(tax, l) && !has(discount, l) {
            for a in moneyOnLine(lines, i) where a.value >= 100 {
                counts[a.value, default: 0] += 1
                if a.formatted { formatted.append(a.value) }
            }
        }
        if let twice = counts.filter({ $0.value >= 2 }).keys.max() { return (twice, nil) }
        return (formatted.max(), nil)
    }

    // MARK: Store

    private static let brands: [(key: String, name: String)] = [
        ("korzinka", "Korzinka"), ("makro", "Makro"), ("havas", "Havas"), ("baraka", "Baraka Market"),
        ("carrefour", "Carrefour"), ("uzum market", "Uzum Market"), ("evos", "EVOS"), ("oqtepa", "Oqtepa Lavash"),
        ("bellissimo", "Bellissimo"), ("safia", "Safia"), ("kfc", "KFC"), ("max way", "Max Way"),
        ("les ailes", "Les Ailes"), ("feed up", "Feed Up"), ("mediapark", "Mediapark"), ("texnomart", "Texnomart"),
        ("asaxiy", "Asaxiy"), ("chopar", "Chopar Pizza"), ("starbucks", "Starbucks"), ("anglesey", "Korzinka"),
    ]
    static let companyMarkers = ["mchj", "мчж", "ооо", "ooo", " xk", "хк", "yatt", "ятт", "llc", "mas'uliyati", "jsc", " aj", " ao"]

    private static func findStore(_ lines: [String]) -> String {
        let head = lines.prefix(10)
        for l in head {
            let low = l.lowercased()
            if let b = brands.first(where: { low.contains($0.key) }) { return b.name }
        }
        if let company = head.first(where: { l in
            let low = " " + l.lowercased()
            return companyMarkers.contains { low.contains($0) } && l.count <= 80
        }) { return company }
        return head.first(where: looksLikeName) ?? ""
    }

    // MARK: Items

    static func looksLikeName(_ line: String) -> Bool {
        guard line.count >= 3 && line.count <= 80 else { return false }
        if has(meta, line) || has(tax, line) || has(strongTotal, line) || has(weakTotal, line)
            || has(paid, line) || has(discount, line) || has(header, line) { return false }
        let letters = line.unicodeScalars.filter { CharacterSet.letters.contains($0) }.count
        return letters >= 3 && Double(letters) / Double(max(line.count, 1)) > 0.5
    }

    private static let numbered = re(#"^\s*\d{1,3}\s*[.)]\s*(\S.*)$"#)
    private static let trailingMoney = re(#"(?:\s|\t)*(?:\d+\s*(?:\p{L}{1,5}\.?)?\s*[x×*]\s*)?(?:\d{1,3}(?:[ .,]\d{3})+|\d+)(?:[.,]\d{1,2})?(?:\s*=\s*[\d .,]+)?\s*$"#)

    private static func clean(_ name: String) -> String {
        var s = name.components(separatedBy: "\t").first ?? name
        let ns = s as NSString
        s = trailingMoney.stringByReplacingMatches(in: s, range: NSRange(location: 0, length: ns.length), withTemplate: "")
        return String(s.trimmingCharacters(in: CharacterSet(charactersIn: " .,:;-*=")).prefix(60))
    }

    private static func findItems(_ lines: [String], end: Int, store: String) -> [String] {
        var items: [String] = []
        func add(_ raw: String) {
            let n = clean(raw)
            guard n.count >= 2, n != store, !items.contains(n) else { return }
            items.append(n)
        }
        let body = Array(lines.prefix(end))

        // Electronic receipt table: "Nomi  Soni  Narxi" then rows.
        if let h = body.firstIndex(where: { has(header, $0) }) {
            for l in body[(h + 1)...] {
                let cells = l.components(separatedBy: "\t").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                guard cells.count >= 2, !amounts(in: cells.last!).isEmpty, looksLikeName(cells[0]) else { continue }
                add(cells[0])
                if items.count >= 8 { return items }
            }
            if !items.isEmpty { return items }
        }

        // Paper receipts number their items: "1. Huzurbaxsh Halls 33g".
        for l in body {
            let ns = l as NSString
            if let m = numbered.firstMatch(in: l, range: NSRange(location: 0, length: ns.length)) {
                let rest = ns.substring(with: m.range(at: 1))
                if looksLikeName(clean(rest)) { add(rest) }
                if items.count >= 8 { return items }
            }
        }
        if !items.isEmpty { return items }

        // Otherwise the item name opens each block that ends with its "Shu jumladan QQS" line.
        var blockStart = 0
        for (i, l) in body.enumerated() where has(tax, l) {
            if let name = body[blockStart..<i].first(where: { looksLikeName(clean($0)) }) { add(name) }
            blockStart = i + 1
            if items.count >= 8 { return items }
        }
        if !items.isEmpty { return items }

        // Last: table rows without a header, "Coca-Cola 1.5L <tab> 1 <tab> 12 000.00".
        for l in body {
            let cells = l.components(separatedBy: "\t").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            guard cells.count >= 2, looksLikeName(cells[0]),
                  !amounts(in: cells.dropFirst().joined(separator: " ")).isEmpty else { continue }
            add(cells[0])
            if items.count >= 8 { break }
        }
        return items
    }
}
