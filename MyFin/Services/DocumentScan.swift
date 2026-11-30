import Foundation

// Reading bank cards and identity documents from camera text.
//
// Cards differ a lot: Visa/Mastercard often have embossed (raised) digits that OCR misreads as letters,
// Humo/Uzcard print flat digits, the number may be on the front or the back, the holder's name may be
// missing, printed small or embossed. So every frame is parsed on its own and the values are voted on
// across frames; a number must also pass the Luhn check (or be seen many times).

enum OCRFix {
    /// Letters that OCR confuses with digits.
    static let toDigit: [Character: Character] = [
        "O": "0", "o": "0", "D": "0", "Q": "0", "U": "0",
        "I": "1", "l": "1", "i": "1", "|": "1", "!": "1", "L": "1",
        "Z": "2", "z": "2", "S": "5", "s": "5", "B": "8", "G": "6", "b": "6", "T": "7", "g": "9", "q": "9",
    ]
    static let toLetter: [Character: Character] = [
        "0": "O", "1": "I", "2": "Z", "5": "S", "8": "B", "6": "G",
    ]

    /// A token that is mostly digits gets its look-alike letters turned into digits.
    static func digitToken(_ t: Substring) -> String? {
        let digits = t.filter(\.isNumber).count
        let alike = t.filter { toDigit[$0] != nil }.count
        guard digits >= 1, digits + alike == t.count, Double(digits) / Double(t.count) >= 0.5 else { return nil }
        return String(t.map { $0.isNumber ? $0 : toDigit[$0]! })
    }
}

struct CardScanResult: Equatable {
    var number: String?
    var expiry: String?
    var holder: String?
    var network: String?
    var bank: String?

    var isEmpty: Bool { number == nil && expiry == nil && holder == nil }
}

enum CardScan {
    static func luhn(_ number: String) -> Bool {
        let d = number.compactMap(\.wholeNumberValue)
        guard d.count >= 12 else { return false }
        var sum = 0
        for (i, v) in d.reversed().enumerated() {
            if i % 2 == 1 { let x = v * 2; sum += x > 9 ? x - 9 : x } else { sum += v }
        }
        return sum % 10 == 0
    }

    static func network(for number: String) -> String? {
        let p2 = Int(number.prefix(2)) ?? 0, p4 = Int(number.prefix(4)) ?? 0
        if number.hasPrefix("9860") { return "Humo" }
        if number.hasPrefix("8600") || number.hasPrefix("5614") { return "Uzcard" }
        if number.hasPrefix("4") { return "Visa" }
        if (51...55).contains(p2) || (2221...2720).contains(p4) { return "Mastercard" }
        if (2200...2204).contains(p4) { return "Mir" }
        if number.hasPrefix("62") { return "UnionPay" }
        if p2 == 34 || p2 == 37 { return "American Express" }
        return nil
    }

    /// Lengths a card number may have for its network.
    private static func lengthOK(_ n: String) -> Bool {
        switch network(for: n) ?? "" {
        case "American Express": return n.count == 15
        case "UnionPay", "Mir": return (16...19).contains(n.count)
        default: return n.count == 16
        }
    }

    /// Card numbers in one line: digit groups ("4169 7388 1234 5670", "4169738812345670") with OCR slips fixed.
    static func numbers(in line: String) -> [String] {
        var found: [String] = []
        var run: [String] = []
        func flush() {
            defer { run = [] }
            guard !run.isEmpty else { return }
            // Every way of taking consecutive groups that makes a card number.
            for start in 0..<run.count {
                var s = ""
                for g in run[start...] {
                    s += g
                    if s.count > 19 { break }
                    if s.count >= 15, lengthOK(s), network(for: s) != nil { found.append(s) }
                }
            }
        }
        for token in line.split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "-" }) {
            if let d = OCRFix.digitToken(token), d.count >= 3 || (!run.isEmpty && d.count >= 2) {
                run.append(d)
            } else {
                flush()
            }
        }
        flush()
        // Prefer numbers that pass Luhn; keep the others for voting.
        return found.sorted { luhn($0) && !luhn($1) }
    }

    /// "12/28", "O1/27", "VALID THRU 09/29"; the later one wins when a card prints "from" and "thru".
    static func expiry(in line: String, now: Date = Date()) -> String? {
        // Look-alike letters are fixed inside the two halves of a date token only: "O1/2B" → "01/28".
        let tokens = line.split(whereSeparator: { $0 == " " || $0 == "\t" })
        var best: (y: Int, m: Int)? = nil
        let yearNow = Calendar(identifier: .gregorian).component(.year, from: now) % 100
        for t in tokens {
            let parts = t.split(omittingEmptySubsequences: false, whereSeparator: { "/\\|-.".contains($0) })
            guard parts.count == 2,
                  let mm = OCRFix.digitToken(parts[0].suffix(2)), mm.count == 2,
                  let yyRaw = OCRFix.digitToken(parts[1].prefix(4)), yyRaw.count == 2 || yyRaw.count == 4,
                  let m = Int(mm), (1...12).contains(m), var y = Int(yyRaw) else { continue }
            if y > 2000 { y -= 2000 }
            guard (yearNow - 8)...(yearNow + 12) ~= y else { continue }
            if best == nil || (y, m) > (best!.y, best!.m) { best = (y, m) }
        }
        guard let b = best else { return nil }
        return String(format: "%02d/%02d", b.m, b.y)
    }

    private static let notName: Set<String> = [
        "VISA", "MASTERCARD", "MASTER", "CARD", "HUMO", "UZCARD", "UNIONPAY", "MIR", "DEBIT", "CREDIT", "CLASSIC",
        "GOLD", "PLATINUM", "INFINITE", "SIGNATURE", "BUSINESS", "ELECTRON", "WORLD", "ELITE", "PREMIUM", "VIRTUAL",
        "BANK", "BANKI", "TBC", "UZUM", "KAPITALBANK", "KAPITAL", "HAMKORBANK", "HAMKOR", "IPAK", "YOLI", "ANORBANK",
        "ANOR", "AGROBANK", "XALQ", "NBU", "ASAKA", "ALOQABANK", "ORIENT", "FINANS", "FINANCE", "TURONBANK", "TRUSTBANK",
        "DAVR", "OCTOBANK", "INFINBANK", "ZIRAAT", "TENGE", "HAYOT", "POYTAXT", "UNIVERSAL", "GARANT", "SQB",
        "IPOTEKA", "MILLIY", "VALID", "THRU", "FROM", "MONTH", "YEAR", "GOOD", "EXPIRES", "EXPIRY", "END", "MEMBER",
        "SINCE", "CUSTOMER", "SERVICE", "PAYWAVE", "CONTACTLESS", "SALOM", "PAY", "APPLE", "GOOGLE", "SAMSUNG",
        "INTERNATIONAL", "AUTHORIZED", "NOT", "UNLESS", "SIGNED", "HOTLINE", "WWW", "CALL", "CENTER", "UZB",
        "UZBEKISTAN", "TASHKENT", "TOSHKENT", "CARDHOLDER", "NAME", "STUDENT", "PENSION", "BLACK", "BONUS", "PLUS",
        "CASHBACK", "SMART", "MOBILE", "ONLINE", "KIDS", "JUNIOR", "TRAVEL", "STANDARD", "PLATINIUM", "DIGITAL",
        "ELECTRONIC", "USE", "ONLY", "PREPAID", "CORPORATE", "ISSUED", "BY", "PROPERTY", "OF", "THIS", "IS", "THE",
        "IF", "FOUND", "PLEASE", "RETURN", "ATM", "CASH", "SALARY", "MULTICURRENCY", "CURRENCY", "USD", "UZS", "EUR",
    ]

    /// The holder's name: 2–4 Latin words in capitals, none of them a bank or brand word.
    static func holder(in line: String) -> String? {
        let words = line.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
        guard (2...4).contains(words.count) else { return nil }
        for w in words {
            guard w.count >= 2, w.count <= 15,
                  w.allSatisfy({ ($0.isUppercase && $0.isASCII && $0.isLetter) || $0 == "-" || $0 == "." || $0 == "'" }),
                  !notName.contains(w.trimmingCharacters(in: CharacterSet(charactersIn: ".'-"))) else { return nil }
        }
        let name = words.joined(separator: " ")
        return (5...28).contains(name.count) ? name : nil
    }

    /// Banks by whole words printed on the card ("INFINITE" is a Visa tier, not InfinBank).
    private static let banks: [(words: [String], name: String)] = [
        (["tbc"], "TBC Bank"), (["uzum"], "Uzum Bank"), (["anorbank", "anor"], "Anorbank"),
        (["kapitalbank", "kapital"], "Kapitalbank"), (["hamkorbank", "hamkor"], "Hamkorbank"), (["ipak"], "Ipak Yo'li"),
        (["agrobank"], "Agrobank"), (["xalq"], "Xalq banki"), (["nbu", "milliy"], "Milliy bank"),
        (["asakabank", "asaka"], "Asakabank"), (["ipoteka", "ipotekabank"], "Ipoteka bank"),
        (["trastbank", "trustbank"], "Trastbank"), (["davr", "davrbank"], "Davr bank"), (["infinbank"], "InfinBANK"),
        (["orient"], "Orient Finans"), (["aloqabank", "aloqa"], "Aloqabank"), (["turonbank", "turon"], "Turonbank"),
        (["octobank", "octo"], "Octobank"), (["smartbank"], "Smartbank"), (["ziraat"], "Ziraat Bank"),
        (["tenge", "tengebank"], "Tenge Bank"), (["hayot"], "Hayot bank"), (["poytaxt"], "Poytaxt bank"), (["sqb"], "SQB"),
    ]

    static func bank(in lines: [String]) -> String? {
        let words = Set(lines.joined(separator: " ").lowercased()
            .split(whereSeparator: { !$0.isLetter }).map(String.init))
        return banks.first { b in b.words.contains { words.contains($0) } }?.name
    }

    /// One frame.
    static func parse(_ lines: [String], now: Date = Date()) -> CardScanResult {
        var r = CardScanResult()
        r.number = lines.lazy.flatMap { numbers(in: $0) }.first
        r.expiry = lines.compactMap { expiry(in: $0, now: now) }.max { a, b in
            (a.suffix(2), a.prefix(2)) < (b.suffix(2), b.prefix(2))
        }
        r.holder = lines.lazy.compactMap { holder(in: $0) }.first
        r.network = r.number.flatMap(network(for:))
        r.bank = bank(in: lines)
        return r
    }
}

/// Votes over many camera frames (and still photos) so one misread does not win.
struct CardScanVoter {
    private(set) var frames = 0
    private var numbers: [String: Int] = [:]
    private var expiries: [String: Int] = [:]
    private var holders: [String: Int] = [:]
    private var banks: [String: Int] = [:]

    mutating func add(_ lines: [String], weight: Int = 1, now: Date = Date()) {
        frames += 1
        var seen = Set<String>()
        for l in lines {
            for n in CardScan.numbers(in: l) where seen.insert(n).inserted { numbers[n, default: 0] += weight }
        }
        let r = CardScan.parse(lines, now: now)
        if let e = r.expiry { expiries[e, default: 0] += weight }
        if let h = r.holder { holders[h, default: 0] += weight }
        if let b = r.bank { banks[b, default: 0] += weight }
    }

    private func top(_ d: [String: Int]) -> (String, Int)? {
        d.max { $0.value < $1.value || ($0.value == $1.value && $0.key > $1.key) }.map { ($0.key, $0.value) }
    }

    /// A Luhn-valid number seen twice, or any number seen four times (some local cards skip Luhn).
    var number: String? {
        let valid = numbers.filter { CardScan.luhn($0.key) }
        if let t = top(valid), t.1 >= 2 { return t.0 }
        if let t = top(numbers), t.1 >= 4 { return t.0 }
        return nil
    }

    var result: CardScanResult {
        var r = CardScanResult()
        r.number = number
        r.expiry = top(expiries).flatMap { $0.1 >= 2 ? $0.0 : nil }
        r.holder = top(holders).flatMap { $0.1 >= 2 ? $0.0 : nil }
        r.network = r.number.flatMap(CardScan.network(for:))
        r.bank = top(banks)?.0
        return r
    }

    /// One still photo is read carefully: accept what it shows.
    static func single(_ lines: [String], now: Date = Date()) -> CardScanResult {
        var r = CardScan.parse(lines, now: now)
        if let n = r.number, !CardScan.luhn(n), CardScan.network(for: n) == "Visa" || CardScan.network(for: n) == "Mastercard" {
            r.number = nil
            r.network = nil
        }
        return r
    }
}

// MARK: Identity documents

struct DocumentScanResult: Equatable {
    var surname: String?
    var givenNames: String?
    var patronymic: String?
    var documentNumber: String?
    var pinfl: String?
    var birthDate: String?     // dd.MM.yyyy
    var issueDate: String?
    var expiryDate: String?
    var nationality: String?
    var fromMRZ = false

    var fullName: String? {
        let parts = [surname, givenNames, patronymic].compactMap { $0 }.filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }
    var isEmpty: Bool { fullName == nil && documentNumber == nil && pinfl == nil }
}

enum MRZ {
    static func value(_ c: Character) -> Int {
        if let d = c.wholeNumberValue { return d }
        if c == "<" { return 0 }
        if let a = c.asciiValue, (65...90).contains(a) { return Int(a) - 55 }
        return 0
    }

    static func check(_ s: Substring) -> Int {
        let w = [7, 3, 1]
        return s.enumerated().reduce(0) { $0 + value($1.element) * w[$1.offset % 3] } % 10
    }

    static func checkOK(_ field: Substring, _ digit: Character) -> Bool {
        guard let d = digit.wholeNumberValue ?? OCRFix.toDigit[digit].flatMap(\.wholeNumberValue) else {
            return digit == "<" && field.allSatisfy { $0 == "<" }
        }
        return check(field) == d
    }

    /// Cleans a line the camera read: capitals, no spaces, look-alikes of "<" fixed.
    static func normalize(_ line: String) -> String {
        line.uppercased()
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "«", with: "<")
            .replacingOccurrences(of: "‹", with: "<")
            .replacingOccurrences(of: "≪", with: "<")
    }

    /// A passport's second line can be full ("FA12345673UZB9001011M3001019…") with no "<" at all, so a line
    /// that is mostly digits counts too.
    static func isMRZLine(_ s: String) -> Bool {
        guard (28...46).contains(s.count),
              s.allSatisfy({ ($0.isASCII && ($0.isUppercase || $0.isNumber)) || $0 == "<" }) else { return false }
        return s.filter { $0 == "<" }.count >= 2 || s.filter(\.isNumber).count * 2 >= s.count
    }

    private static func digits(_ s: Substring) -> String {
        String(s.map { $0.isNumber ? $0 : (OCRFix.toDigit[$0] ?? $0) })
    }

    private static func date(_ yymmdd: String, future: Bool, now: Date) -> String? {
        guard yymmdd.count == 6, let yy = Int(yymmdd.prefix(2)), let mm = Int(yymmdd.dropFirst(2).prefix(2)),
              let dd = Int(yymmdd.suffix(2)), (1...12).contains(mm), (1...31).contains(dd) else { return nil }
        let thisYY = Calendar(identifier: .gregorian).component(.year, from: now) % 100
        let year = future ? 2000 + yy : (yy > thisYY ? 1900 + yy : 2000 + yy)
        return String(format: "%02d.%02d.%04d", dd, mm, year)
    }

    private static func names(_ s: Substring) -> (String, String) {
        let parts = s.components(separatedBy: "<<").filter { !$0.isEmpty }
        func clean(_ x: String) -> String {
            String(x.map { $0.isNumber ? (OCRFix.toLetter[$0] ?? $0) : $0 })
                .replacingOccurrences(of: "<", with: " ").trimmingCharacters(in: .whitespaces)
        }
        return (clean(parts.first ?? ""), clean(parts.dropFirst().joined(separator: " ")))
    }

    /// The document number with its check digit; tries the usual OCR swaps until the check passes.
    private static func docNumber(_ field: Substring, _ digit: Character) -> String? {
        // Uzbek passports and ID cards: two letters and seven digits ("AD1234567"). A letter misread in the
        // digit part can still pass the check ("G" counts as 16 ≡ 6), so the expected shape is tried first.
        if field.count == 9 {
            let canon = String(field.prefix(2).map { $0.isNumber ? (OCRFix.toLetter[$0] ?? $0) : $0 })
                + String(field.dropFirst(2).map { $0.isNumber ? $0 : (OCRFix.toDigit[$0] ?? $0) })
            if canon.range(of: #"^[A-Z]{2}\d{7}$"#, options: .regularExpression) != nil, checkOK(Substring(canon), digit) {
                return canon
            }
        }
        if checkOK(field, digit) { return field.replacingOccurrences(of: "<", with: "") }
        var chars = Array(field)
        let swaps: [Character: Character] = ["O": "0", "0": "O", "I": "1", "1": "I", "S": "5", "5": "S",
                                             "B": "8", "8": "B", "Z": "2", "2": "Z", "D": "0", "Q": "0", "G": "6", "6": "G"]
        for i in chars.indices {
            guard let alt = swaps[chars[i]] else { continue }
            let keep = chars[i]
            chars[i] = alt
            if checkOK(Substring(String(chars)), digit) { return String(chars).replacingOccurrences(of: "<", with: "") }
            chars[i] = keep
        }
        return nil
    }

    private static func pinfl(in s: Substring) -> String? {
        let d = digits(s)
        guard let r = d.range(of: #"\d{14}"#, options: .regularExpression) else { return nil }
        return String(d[r])
    }

    /// Parses TD1 (ID card: 3 × 30) or TD3 (passport: 2 × 44). Dates and the number count only when their
    /// check digits pass.
    static func parse(_ rawLines: [String], now: Date = Date()) -> DocumentScanResult? {
        let lines = rawLines.map(normalize).filter(isMRZLine)
        // TD3
        if let i = lines.firstIndex(where: { $0.count >= 43 && $0.hasPrefix("P") }), i + 1 < lines.count {
            let l1 = Substring(lines[i].padding(toLength: 44, withPad: "<", startingAt: 0))
            let l2 = Substring(lines[i + 1].padding(toLength: 44, withPad: "<", startingAt: 0))
            var r = DocumentScanResult(fromMRZ: true)
            let (sur, given) = names(l1.dropFirst(5))
            r.surname = sur.isEmpty ? nil : sur
            r.givenNames = given.isEmpty ? nil : given
            r.documentNumber = docNumber(l2.prefix(9), l2[l2.index(l2.startIndex, offsetBy: 9)])
            r.nationality = String(l2.dropFirst(10).prefix(3)).replacingOccurrences(of: "<", with: "")
            let dob = digits(l2.dropFirst(13).prefix(6)), exp = digits(l2.dropFirst(21).prefix(6))
            if checkOK(Substring(dob), l2[l2.index(l2.startIndex, offsetBy: 19)]) { r.birthDate = date(dob, future: false, now: now) }
            if checkOK(Substring(exp), l2[l2.index(l2.startIndex, offsetBy: 27)]) { r.expiryDate = date(exp, future: true, now: now) }
            let personal = l2.dropFirst(28).prefix(14)
            if checkOK(Substring(digits(personal)), l2[l2.index(l2.startIndex, offsetBy: 42)]) { r.pinfl = pinfl(in: personal) }
            return r.documentNumber == nil && r.birthDate == nil ? nil : r
        }
        // TD1
        if let i = lines.firstIndex(where: { (28...32).contains($0.count) && ($0.first.map { "IAC".contains($0) } ?? false) }),
           i + 2 < lines.count {
            let pad = { (s: String) in Substring(s.padding(toLength: 30, withPad: "<", startingAt: 0)) }
            let l1 = pad(lines[i]), l2 = pad(lines[i + 1]), l3 = pad(lines[i + 2])
            var r = DocumentScanResult(fromMRZ: true)
            r.documentNumber = docNumber(l1.dropFirst(5).prefix(9), l1[l1.index(l1.startIndex, offsetBy: 14)])
            r.pinfl = pinfl(in: l1.dropFirst(15)) ?? pinfl(in: l2.dropFirst(18).prefix(11))
            let dob = digits(l2.prefix(6)), exp = digits(l2.dropFirst(8).prefix(6))
            if checkOK(Substring(dob), l2[l2.index(l2.startIndex, offsetBy: 6)]) { r.birthDate = date(dob, future: false, now: now) }
            if checkOK(Substring(exp), l2[l2.index(l2.startIndex, offsetBy: 14)]) { r.expiryDate = date(exp, future: true, now: now) }
            r.nationality = String(l2.dropFirst(15).prefix(3)).replacingOccurrences(of: "<", with: "")
            let (sur, given) = names(l3)
            r.surname = sur.isEmpty ? nil : sur
            r.givenNames = given.isEmpty ? nil : given
            return r.documentNumber == nil && r.birthDate == nil ? nil : r
        }
        return nil
    }
}

/// The printed side of an ID card or passport page, read by its labels (Uzbek / English / Russian).
enum DocumentFront {
    private static func matches(_ line: String, _ keys: [String]) -> Bool {
        let l = line.lowercased()
        return keys.contains { l.contains($0) }
    }

    private static let surnameKeys = ["familiya", "surname", "фамилия"]
    private static let givenKeys = ["ismi", "given name", "имя"]
    private static let patronymicKeys = ["otasining", "patronymic", "отчество"]
    private static let labelWords = surnameKeys + givenKeys + patronymicKeys + ["sana", "date", "дата", "raqam", "number",
                                    "номер", "muddat", "expiry", "jinsi", "sex", "fuqaro", "national", "berilgan",
                                    "authority", "issue", "tug'ilgan", "tug‘ilgan", "birth", "place", "joyi"]

    /// The value printed under a label (or after it on the same line).
    private static func value(after keys: [String], in lines: [String]) -> String? {
        for (i, l) in lines.enumerated() where matches(l, keys) {
            if let sep = l.lastIndex(where: { $0 == ":" || $0 == "/" }) {
                let tail = l[l.index(after: sep)...].trimmingCharacters(in: .whitespaces)
                if tail.count >= 2, tail == tail.uppercased(), !matches(tail, labelWords), tail.rangeOfCharacter(from: .decimalDigits) == nil {
                    return tail
                }
            }
            for next in lines.dropFirst(i + 1).prefix(2) {
                let t = next.trimmingCharacters(in: .whitespaces)
                if t.count >= 2, t == t.uppercased(), !matches(t, labelWords),
                   t.rangeOfCharacter(from: .decimalDigits) == nil, t.rangeOfCharacter(from: .letters) != nil {
                    return t
                }
            }
        }
        return nil
    }

    static func parse(_ lines: [String], now: Date = Date()) -> DocumentScanResult {
        var r = DocumentScanResult()
        r.surname = value(after: surnameKeys, in: lines)
        // "Otasining ismi" also contains "ismi": drop the patronymic labels before looking for the given name.
        r.givenNames = value(after: givenKeys, in: lines.filter { !matches($0, patronymicKeys) && !matches($0, surnameKeys) })
        r.patronymic = value(after: patronymicKeys, in: lines)
        let text = lines.joined(separator: "\n")
        if let m = text.range(of: #"(?<![A-Z0-9])[A-Z]{2}\s?\d{7}(?!\d)"#, options: .regularExpression) {
            r.documentNumber = text[m].replacingOccurrences(of: " ", with: "")
        }
        if let m = text.range(of: #"(?<!\d)\d{14}(?!\d)"#, options: .regularExpression) { r.pinfl = String(text[m]) }

        // Dates: the earliest is the birth date, the latest in the future the expiry, one in between the issue.
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "dd.MM.yyyy"
        var dates: [Date] = []
        if let re = try? NSRegularExpression(pattern: #"(?<!\d)(\d{2})[./ ](\d{2})[./ ](\d{4})(?!\d)"#) {
            let ns = text as NSString
            for m in re.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
                let s = "\(ns.substring(with: m.range(at: 1))).\(ns.substring(with: m.range(at: 2))).\(ns.substring(with: m.range(at: 3)))"
                if let d = f.date(from: s), !dates.contains(d) { dates.append(d) }
            }
        }
        dates.sort()
        if let first = dates.first, first < Calendar.current.date(byAdding: .year, value: -10, to: now)! {
            r.birthDate = f.string(from: first)
        }
        if let last = dates.last, last > now { r.expiryDate = f.string(from: last) }
        if let issue = dates.last(where: { d in d <= now && f.string(from: d) != r.birthDate }) {
            r.issueDate = f.string(from: issue)
        }
        return r
    }
}

/// Votes across frames: an MRZ whose check digits pass is trusted at once; printed fields need two reads.
struct DocumentScanVoter {
    private(set) var mrz: DocumentScanResult?
    private var fields: [String: [String: Int]] = [:]

    mutating func add(_ lines: [String], now: Date = Date()) {
        if let m = MRZ.parse(lines, now: now), m.documentNumber != nil, m.birthDate != nil {
            mrz = merge(mrz, m)
        }
        let f = DocumentFront.parse(lines, now: now)
        func vote(_ k: String, _ v: String?) { if let v { fields[k, default: [:]][v, default: 0] += 1 } }
        vote("surname", f.surname); vote("given", f.givenNames); vote("patronymic", f.patronymic)
        vote("number", f.documentNumber); vote("pinfl", f.pinfl); vote("birth", f.birthDate)
        vote("issue", f.issueDate); vote("expiry", f.expiryDate)
    }

    private func merge(_ a: DocumentScanResult?, _ b: DocumentScanResult) -> DocumentScanResult {
        guard var a else { return b }
        a.surname = a.surname ?? b.surname
        a.givenNames = a.givenNames ?? b.givenNames
        a.documentNumber = a.documentNumber ?? b.documentNumber
        a.pinfl = a.pinfl ?? b.pinfl
        a.birthDate = a.birthDate ?? b.birthDate
        a.expiryDate = a.expiryDate ?? b.expiryDate
        a.nationality = a.nationality ?? b.nationality
        return a
    }

    private func top(_ k: String, min: Int) -> String? {
        guard let d = fields[k], let best = d.max(by: { $0.value < $1.value }), best.value >= min else { return nil }
        return best.key
    }

    func result(minVotes: Int = 2) -> DocumentScanResult {
        var r = mrz ?? DocumentScanResult()
        r.surname = r.surname ?? top("surname", min: minVotes)
        r.givenNames = r.givenNames ?? top("given", min: minVotes)
        r.patronymic = top("patronymic", min: minVotes)
        r.documentNumber = r.documentNumber ?? top("number", min: minVotes)
        r.pinfl = r.pinfl ?? top("pinfl", min: minVotes)
        r.birthDate = r.birthDate ?? top("birth", min: minVotes)
        r.issueDate = top("issue", min: minVotes)
        r.expiryDate = r.expiryDate ?? top("expiry", min: minVotes)
        return r
    }
}
