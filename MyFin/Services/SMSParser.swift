import Foundation

struct ParsedSMS: Equatable {
    var amount: Double?
    var currency: String
    var isIncome: Bool
    var last4: String?
    var balance: Double?
    var balanceCurrency: String?
    var merchant: String
    /// Set when the message has an amount but is not a completed card operation (OTP code, declined payment,
    /// promo, reminder). Such messages are logged and skipped.
    var ignoreReason: String? = nil
}

enum SMSParser {
    static let incomeKeys = [
        "popolnen", "zachislen", "postuplen", "poluchen", "vozvrat", "kirim", "tushdi", "tushum",
        "to'ldir", "toldir", "to‘ldir", "toʻldir", "to’ldir", "hisobga o", "kartaga", "na kartu",
        "credit", "refund", "qaytarildi", "qaytarish", "qabul qil", "received", "keldi", "tushirildi",
        "cashback", "keshbek", "keshbeк", "bekor qilin", "otmena", "reversal",
        "пополн", "зачисл", "поступл", "получен", "возврат", "кешбэк", "кэшбэк", "отмен"
    ]

    static let expenseKeys = [
        "pokupka", "oplata", "spisan", "snyat", "debit", "xarid", "to'lov", "tolov", "to‘lov", "toʻlov",
        "to’lov", "yechib", "yechildi", "yechish", "kartadan", "perevod s", "perevod c", "o'tkazma", "otkazma",
        "o‘tkazma", "oʻtkazma", "purchase", "payment", "withdraw", "to'landi", "tolandi", "to‘landi", "toʻlandi",
        "chiqim", "spent", "debited", "sotib", "yechilgan", "naqdlash",
        "покупк", "оплат", "списан", "снят", "перевод с"
    ]

    static let otpPatterns = [
        #"(?:kod|code|код|parol|пароль|otp)\b[^\d\n]{0,25}\d{4,6}(?!\d)"#,
        #"(?<!\d)\d{4,6}[^\d\n]{0,25}\b(?:kod|code|код|otp)\b"#,
        #"hech kimga|никому не|do not share|не сообщайте|не передавайте"#
    ]

    static let declinedReason = "rad etilgan / bajarilmagan operatsiya"
    static let declinedKeys = [
        "rad etildi", "rad etilgan", "muvaffaqiyatsiz", "amalga oshmadi", "amalga oshirilmadi", "yetarli emas",
        "mablag' yetarli", "mablag‘ yetarli", "declined", "insufficient", "failed", "xatolik",
        "rejected", "denied", "unsuccessful", "not enough", "top up and try again", "try again",
        // "Hisobni to'ldirib, qayta urinib ko'ring" — advice that only follows a failed operation.
        "qayta urinib", "qayta urining", "hisobni to'ldirib", "hisobni to‘ldirib", "hisobni toʻldirib",
        "hisobni to’ldirib", "hisobni toldirib",
        "отклон", "отказ", "недостаточно", "ошибка", "не выполнен", "повторите попытку", "попробуйте снова"
    ]

    /// Future or reminder wording — never a completed operation, even with a card number.
    static let reminderKeys = [
        "eslatma", "eslatib", "muddati", "qarzdorlik", "to'lashni unutmang", "to‘lashni unutmang", "yechiladi",
        "напомин", "срок оплаты", "задолжен", "будет списан"
    ]

    /// Advertising — skipped unless the message names a card or a balance.
    static let promoKeys = [
        "aksiya", "chegirma", "yutib", "sovg'a", "sovg‘a", "promo", "taklif",
        "акци", "скидк", "розыгрыш", "предлож"
    ]

    /// Mobile operator's own SMS about the phone account (UZTELECOM: "Hisobingiz to'ldirildi. PME_GSM …").
    static let operatorKeys = ["pme_gsm", "hisobingiz to'ldirildi", "hisobingiz to‘ldirildi", "hisobingiz toʻldirildi",
                               "balans =", "ваш баланс", "счет пополнен"]

    static func hasOperationWord(_ text: String) -> Bool {
        let lower = text.lowercased()
        return incomeKeys.contains(where: { lower.contains($0) }) || expenseKeys.contains(where: { lower.contains($0) })
    }

    static func isFee(_ text: String) -> Bool {
        guard let re = try? NSRegularExpression(pattern: #"(?<![a-zа-я])(fee|komissiya|комиссия|commission)(?![a-zа-я])"#,
                                                options: [.caseInsensitive]) else { return false }
        return re.firstMatch(in: text, range: NSRange(location: 0, length: (text as NSString).length)) != nil
    }

    static let noOperationReason = "operatsiya belgisi yo'q (karta, qoldiq yoki to'lov so'zi)"

    static let balanceKeys = [
        "balans", "balance", "ostatok", "qoldiq", "dostupno", "mavjud", "bal:", "ost:",
        "баланс", "остаток", "доступно", "available", "qolgan"
    ]

    static let noiseWords = [
        "pokupka", "oplata", "popolnenie", "popolnenie scheta", "scheta", "perevod", "karta", "card",
        "uzcard", "humo", "humocard", "balans", "ostatok", "qoldiq", "summa", "xarid", "to'lov", "tolov",
        "debit", "online", "onlayn", "spisanie", "zachislenie", "data", "vaqt", "sana", "uzs", "sum",
        "so'm", "som", "mavjud", "dostupno", "kirim", "chiqim", "otkazma", "o'tkazma", "kartadan",
        "kartaga", "na kartu", "s karty", "c karti", "s karti", "operatsiya", "operaciya", "tranzaksiya",
        "pul", "yechish", "yechildi", "kartangiz", "kartangizga", "kartangizdan", "to'ldirildi", "to‘ldirildi",
        "toʻldirildi", "to’ldirildi", "hisobingiz", "hisobingizga", "muvaffaqiyatli", "qildingiz", "siz", "uchun",
        "списание", "пополнение", "оплата", "покупка",
        "payme", "click", "paynet", "uzum", "uzum bank", "tbc", "tbc uz", "apelsin", "anorbank", "wallet"
    ]

    private static let currencyPattern = #"(UZS|USD|EUR|RUB|SUM|SO['‘ʻ’`]?M|СУМ|СЎМ|\$|€|₽)"#
    private static let numberPattern = #"(\d{1,3}(?:[   .,']\d{3})+(?:[.,]\d{1,2})?|\d+(?:[.,]\d{1,2})?)"#

    struct AmountMatch {
        let value: Double
        let currency: String
        let location: Int
        let range: NSRange
        let negative: Bool
        let positive: Bool
    }

    static func normalizeCurrency(_ raw: String) -> String {
        let u = raw.uppercased()
        if u == "$" || u == "USD" { return "USD" }
        if u == "€" || u == "EUR" { return "EUR" }
        if u == "₽" || u == "RUB" { return "RUB" }
        return "UZS"
    }

    static func parseNumber(_ raw: String) -> Double? {
        var t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        for ch in ["\u{00A0}", "\u{202F}", " ", "'", "+"] {
            t = t.replacingOccurrences(of: ch, with: "")
        }
        t = t.replacingOccurrences(of: "−", with: "-")
        let hasComma = t.contains(",")
        let hasDot = t.contains(".")
        if hasComma && hasDot {
            if let lc = t.lastIndex(of: ","), let ld = t.lastIndex(of: ".") {
                if lc > ld {
                    t = t.replacingOccurrences(of: ".", with: "").replacingOccurrences(of: ",", with: ".")
                } else {
                    t = t.replacingOccurrences(of: ",", with: "")
                }
            }
        } else if hasComma || hasDot {
            let sep: Character = hasComma ? "," : "."
            let parts = t.split(separator: sep, omittingEmptySubsequences: false).map(String.init)
            if parts.count == 2 && parts[1].count <= 2 {
                t = parts.joined(separator: ".")
            } else {
                t = parts.joined()
            }
        }
        guard let v = Double(t), v.isFinite else { return nil }
        return v
    }

    static func amounts(in text: String) -> [AmountMatch] {
        let ns = text as NSString
        var result: [AmountMatch] = []
        let suffix = "([+\\-−]?)\\s?(?<![\\d])" + numberPattern + "\\s?" + currencyPattern
        let prefix = currencyPattern + "\\s?([+\\-−]?)\\s?" + numberPattern + "(?![\\d])"

        if let re = try? NSRegularExpression(pattern: suffix, options: [.caseInsensitive]) {
            for m in re.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
                let sign = ns.substring(with: m.range(at: 1))
                let num = ns.substring(with: m.range(at: 2))
                let cur = ns.substring(with: m.range(at: 3))
                if let v = parseNumber(num) {
                    result.append(AmountMatch(value: v, currency: normalizeCurrency(cur), location: m.range.location,
                                              range: m.range, negative: sign == "-" || sign == "−", positive: sign == "+"))
                }
            }
        }
        if let re = try? NSRegularExpression(pattern: prefix, options: [.caseInsensitive]) {
            for m in re.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
                let overlaps = result.contains { NSIntersectionRange($0.range, m.range).length > 0 }
                if overlaps { continue }
                let cur = ns.substring(with: m.range(at: 1))
                let sign = ns.substring(with: m.range(at: 2))
                let num = ns.substring(with: m.range(at: 3))
                if let v = parseNumber(num) {
                    result.append(AmountMatch(value: v, currency: normalizeCurrency(cur), location: m.range.location,
                                              range: m.range, negative: sign == "-" || sign == "−", positive: sign == "+"))
                }
            }
        }
        if result.isEmpty {
            let fallback = "(?:summa|summasi|amount|сумма)[:\\s]*" + numberPattern
            if let re = try? NSRegularExpression(pattern: fallback, options: [.caseInsensitive]) {
                for m in re.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
                    if let v = parseNumber(ns.substring(with: m.range(at: 1))) {
                        result.append(AmountMatch(value: v, currency: "UZS", location: m.range.location,
                                                  range: m.range, negative: false, positive: false))
                    }
                }
            }
        }
        return result.sorted { $0.location < $1.location }
    }

    /// Uzbek mobile number in compact form, e.g. "+998901234567".
    static func phoneCompact(in text: String) -> String? {
        let pattern = #"(?<!\d)\+?998[\s\-]?\(?(\d{2})\)?[\s\-]?(\d{3})[\s\-]?(\d{2})[\s\-]?(\d{2})(?!\d)"#
        guard let re = try? NSRegularExpression(pattern: pattern),
              let m = re.firstMatch(in: text, range: NSRange(location: 0, length: (text as NSString).length)) else { return nil }
        let ns = text as NSString
        let parts = (1...4).map { ns.substring(with: m.range(at: $0)) }
        return "+998" + parts.joined()
    }

    static func prettyPhone(_ compact: String) -> String {
        let d = Array(compact.filter(\.isNumber))
        guard d.count == 12 else { return compact }
        let s = String(d)
        func sub(_ a: Int, _ b: Int) -> String { String(s[s.index(s.startIndex, offsetBy: a)..<s.index(s.startIndex, offsetBy: b)]) }
        return "+998 \(sub(3, 5)) \(sub(5, 8)) \(sub(8, 10)) \(sub(10, 12))"
    }

    static func last4(in text: String) -> String? {
        let patterns = [
            #"(?:\*+|[xX]{2,}|•+|#)\s?(\d{4})(?!\d)"#,
            #"(?:karta|card|карта|kartasi)[^\d\n]{0,8}(\d{4})(?!\d)"#
        ]
        let ns = text as NSString
        for p in patterns {
            if let re = try? NSRegularExpression(pattern: p, options: [.caseInsensitive]),
               let m = re.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) {
                return ns.substring(with: m.range(at: 1))
            }
        }
        return nil
    }

    private static func firstIndex(of keys: [String], in lower: String) -> Int? {
        var best: Int? = nil
        for k in keys {
            if let r = lower.range(of: k) {
                let idx = lower.distance(from: lower.startIndex, to: r.lowerBound)
                if best == nil || idx < best! { best = idx }
            }
        }
        return best
    }

    /// Name in quotes: Siz "UzMobile" uchun … → UzMobile
    static func quoted(in text: String) -> String? {
        guard let re = try? NSRegularExpression(pattern: #"["“«„]([^"”»“«\n]{2,40})["”»“]"#),
              let m = re.firstMatch(in: text, range: NSRange(location: 0, length: (text as NSString).length)) else { return nil }
        let v = (text as NSString).substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespaces)
        return v.isEmpty ? nil : v
    }

    private static let cardTokens: [(key: String, name: String)] = [
        ("mastercard", "Mastercard"), ("uzcard", "Uzcard"), ("humo", "Humo"), ("visa", "Visa"),
        ("uzum", "Uzum"), ("salom", "Salom"), ("tbc", "TBC")
    ]

    /// Splits a run of card/bank names written together ("VISAUZUM") into words; nil if anything else is in it.
    private static func cardWords(_ s: String) -> [String]? {
        var rest = Substring(s.lowercased())
        var out: [String] = []
        while !rest.isEmpty {
            guard let t = cardTokens.first(where: { rest.hasPrefix($0.key) }) else { return nil }
            out.append(t.name)
            rest = rest.dropFirst(t.key.count)
        }
        return out.isEmpty ? nil : out
    }

    /// Card-to-card transfer codes in bank messages: "UZCARD2VISA SALOM" → "Uzcard → Visa Salom",
    /// "VISAUZUM2HUMO" → "Visa Uzum → Humo".
    static func transferCode(in text: String) -> String? {
        guard let re = try? NSRegularExpression(pattern: #"\b([A-Za-z]+)2([A-Za-z]+)(?=(\s+[A-Za-z]+)?)"#) else { return nil }
        let ns = text as NSString
        for m in re.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            guard let from = cardWords(ns.substring(with: m.range(at: 1))),
                  var to = cardWords(ns.substring(with: m.range(at: 2))) else { continue }
            if m.range(at: 3).location != NSNotFound, m.range(at: 3).length > 0,
               let extra = cardWords(ns.substring(with: m.range(at: 3)).trimmingCharacters(in: .whitespaces)) {
                to += extra
            }
            return "\(from.joined(separator: " ")) → \(to.joined(separator: " "))"
        }
        return nil
    }

    static func merchant(in text: String) -> String {
        if let q = quoted(in: text) { return q }
        if let code = transferCode(in: text) { return code }
        if let re = try? NSRegularExpression(pattern: #"\b(humo|uzcard|visa|mastercard)\s+to\s+(humo|uzcard|visa|mastercard)\b"#,
                                             options: [.caseInsensitive]),
           let m = re.firstMatch(in: text, range: NSRange(location: 0, length: (text as NSString).length)) {
            let ns = text as NSString
            return "\(ns.substring(with: m.range(at: 1)).capitalized) → \(ns.substring(with: m.range(at: 2)).capitalized)"
        }
        var cleaned = text
        let removals = [
            "([+\\-−]?)\\s?" + numberPattern + "\\s?" + currencyPattern,
            currencyPattern + "\\s?" + numberPattern,
            #"(?:\*+|[xX]{2,}|•+|#)\s?\d{4}"#,
            #"\d{1,2}[./-]\d{1,2}[./-]\d{2,4}"#,
            #"\d{1,2}:\d{2}(?::\d{2})?"#,
            #"\b\d{4}\b"#
        ]
        for p in removals {
            if let re = try? NSRegularExpression(pattern: p, options: [.caseInsensitive]) {
                cleaned = re.stringByReplacingMatches(in: cleaned, range: NSRange(location: 0, length: (cleaned as NSString).length), withTemplate: ",")
            }
        }
        let segments = cleaned
            .components(separatedBy: CharacterSet(charactersIn: ",;\n|:."))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "-*()"))) }
            .filter { !$0.isEmpty }

        for seg in segments {
            let lower = seg.lowercased()
            if noiseWords.contains(lower) { continue }
            if balanceKeys.contains(where: { lower.hasPrefix($0) }) { continue }
            let words = seg.split(separator: " ").map(String.init).filter { w in
                let lw = w.lowercased().trimmingCharacters(in: .punctuationCharacters)
                return !noiseWords.contains(lw) && !balanceKeys.contains(lw)
            }
            let candidate = words.joined(separator: " ")
            let letters = candidate.unicodeScalars.filter { CharacterSet.letters.contains($0) }.count
            if letters >= 3 && Double(letters) / Double(max(candidate.count, 1)) > 0.5 {
                return String(candidate.prefix(40))
            }
        }
        return ""
    }

    static func parse(_ text: String) -> ParsedSMS? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let lower = trimmed.lowercased()
        let all = amounts(in: trimmed)
        let balanceIdx = firstIndex(of: balanceKeys, in: lower)

        var txAmount: AmountMatch? = nil
        var balAmount: AmountMatch? = nil
        if let b = balanceIdx {
            txAmount = all.first { $0.location < b }
            balAmount = all.first { $0.location >= b }
        } else {
            txAmount = all.first
        }
        guard txAmount != nil || balAmount != nil else { return nil }

        let incomeIdx = firstIndex(of: incomeKeys, in: lower)
        let expenseIdx = firstIndex(of: expenseKeys, in: lower)
        var isIncome: Bool
        switch (incomeIdx, expenseIdx) {
        case let (i?, e?): isIncome = i < e
        case (_?, nil): isIncome = true
        case (nil, _?): isIncome = false
        default: isIncome = txAmount?.positive ?? false
        }
        if let t = txAmount {
            if t.negative { isIncome = false }
            if t.positive { isIncome = true }
        }

        let card = last4(in: trimmed)
        return ParsedSMS(
            amount: txAmount?.value,
            currency: txAmount?.currency ?? balAmount?.currency ?? "UZS",
            isIncome: isIncome,
            last4: card,
            balance: balAmount.map { $0.negative ? -$0.value : $0.value },
            balanceCurrency: balAmount?.currency,
            merchant: merchant(in: trimmed),
            ignoreReason: ignoreReason(lower: lower, hasOperationWord: incomeIdx != nil || expenseIdx != nil,
                                       hasCard: card != nil, hasBalance: balAmount != nil)
        )
    }

    static func isDeclined(_ text: String) -> Bool {
        let lower = text.lowercased()
        return declinedKeys.contains(where: { lower.contains($0) })
    }

    static func ignoreReason(lower: String, hasOperationWord: Bool, hasCard: Bool, hasBalance: Bool) -> String? {
        let ns = lower as NSString
        for p in otpPatterns {
            if let re = try? NSRegularExpression(pattern: p, options: [.caseInsensitive]),
               re.firstMatch(in: lower, range: NSRange(location: 0, length: ns.length)) != nil {
                return "tasdiqlash kodi (OTP)"
            }
        }
        if isDeclined(lower) { return declinedReason }
        if !hasCard && operatorKeys.contains(where: { lower.contains($0) }) { return "mobil operator xabari (telefon balansi)" }
        if !hasBalance && reminderKeys.contains(where: { lower.contains($0) }) { return "eslatma, operatsiya emas" }
        if !hasBalance && !hasCard && promoKeys.contains(where: { lower.contains($0) }) { return "reklama, operatsiya emas" }
        if !hasOperationWord && !hasCard && !hasBalance { return noOperationReason }
        return nil
    }
}
