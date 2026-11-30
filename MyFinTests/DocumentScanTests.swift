import XCTest
@testable import MyFin

final class DocumentScanTests: XCTestCase {
    private let now: Date = {
        var c = DateComponents()
        c.year = 2026; c.month = 11; c.day = 30
        return Calendar(identifier: .gregorian).date(from: c)!
    }()

    // MARK: Bank cards

    func testLuhnAndNetworks() {
        XCTAssertTrue(CardScan.luhn("4169738812345670"))
        XCTAssertFalse(CardScan.luhn("4169738812345671"))
        XCTAssertEqual(CardScan.network(for: "4169738812345670"), "Visa")
        XCTAssertEqual(CardScan.network(for: "5354123456789016"), "Mastercard")
        XCTAssertEqual(CardScan.network(for: "9860123456789015"), "Humo")
        XCTAssertEqual(CardScan.network(for: "8600498712345670"), "Uzcard")
    }

    /// Embossed Visa digits come back with letters in them and in uneven groups.
    func testEmbossedNumberWithMisreads() {
        XCTAssertEqual(CardScan.numbers(in: "4169 738B 1234 567O").first, "4169738812345670")
        XCTAssertEqual(CardScan.numbers(in: "4169 73881234 5670").first, "4169738812345670")
        XCTAssertEqual(CardScan.numbers(in: "4169738812345670").first, "4169738812345670")
        XCTAssertEqual(CardScan.numbers(in: "S354 1234 S678 9016").first, "5354123456789016")
    }

    /// Humo / Uzcard print flat digits, sometimes with the expiry on the same line.
    func testPrintedLocalCards() {
        let humo = CardScan.parse(["HUMO", "9860 1234 5678 9015", "12/29", "TOSHMATOV ALISHER", "Kapitalbank"], now: now)
        XCTAssertEqual(humo.number, "9860123456789015")
        XCTAssertEqual(humo.network, "Humo")
        XCTAssertEqual(humo.expiry, "12/29")
        XCTAssertEqual(humo.holder, "TOSHMATOV ALISHER")
        XCTAssertEqual(humo.bank, "Kapitalbank")

        let uzcard = CardScan.parse(["UZCARD", "8600 4987 1234 5670 08/27"], now: now)
        XCTAssertEqual(uzcard.number, "8600498712345670")
        XCTAssertEqual(uzcard.expiry, "08/27")
        XCTAssertNil(uzcard.holder)
    }

    func testExpiryFormats() {
        XCTAssertEqual(CardScan.expiry(in: "VALID THRU 12/28", now: now), "12/28")
        XCTAssertEqual(CardScan.expiry(in: "O9/2B", now: now), "09/28")
        XCTAssertEqual(CardScan.expiry(in: "FROM 01/24 THRU 01/30", now: now), "01/30")
        XCTAssertNil(CardScan.expiry(in: "12/11/2026", now: now))
        XCTAssertNil(CardScan.expiry(in: "13/28", now: now))
    }

    func testHolderNameFilters() {
        XCTAssertEqual(CardScan.holder(in: "SAMINOV ALISHER"), "SAMINOV ALISHER")
        XCTAssertEqual(CardScan.holder(in: "O'TKIR KARIMOV"), "O'TKIR KARIMOV")
        XCTAssertNil(CardScan.holder(in: "AUTHORIZED SIGNATURE"))
        XCTAssertNil(CardScan.holder(in: "UZUM BANK"))
        XCTAssertNil(CardScan.holder(in: "VISA PLATINUM"))
        XCTAssertNil(CardScan.holder(in: "ELECTRONIC USE ONLY"))
        XCTAssertNil(CardScan.holder(in: "Alisher Saminov"))
        XCTAssertNil(CardScan.bank(in: ["VISA INFINITE"]))
        XCTAssertEqual(CardScan.bank(in: ["TBC", "VISA"]), "TBC Bank")
    }

    /// A misread frame must not win against two clean ones.
    func testVotingAcrossFrames() {
        var v = CardScanVoter()
        v.add(["4169 7388 1234 5671", "SAMINOV ALISHER"], now: now)
        XCTAssertNil(v.result.number)
        v.add(["4169 7388 1234 5670", "SAMINOV ALISHER", "12/28"], now: now)
        v.add(["4169 7388 1234 5670", "12/28"], now: now)
        let r = v.result
        XCTAssertEqual(r.number, "4169738812345670")
        XCTAssertEqual(r.expiry, "12/28")
        XCTAssertEqual(r.holder, "SAMINOV ALISHER")
        XCTAssertEqual(r.network, "Visa")
    }

    /// A still photo is trusted on one read, but a Visa number that fails Luhn is dropped.
    func testSinglePhoto() {
        XCTAssertEqual(CardScanVoter.single(["4169 7388 1234 5670", "12/28"], now: now).number, "4169738812345670")
        XCTAssertNil(CardScanVoter.single(["4169 7388 1234 5671"], now: now).number)
    }

    // MARK: Identity documents

    let idCard = [
        "I<UZBAD1234567712345678901234<",
        "9001011M3001019UZB<<<<<<<<<<<7",
        "TOSHMATOV<<ALISHER<<<<<<<<<<<<",
    ]

    func testIDCardMRZ() throws {
        let r = try XCTUnwrap(MRZ.parse(idCard, now: now))
        XCTAssertEqual(r.documentNumber, "AD1234567")
        XCTAssertEqual(r.pinfl, "12345678901234")
        XCTAssertEqual(r.birthDate, "01.01.1990")
        XCTAssertEqual(r.expiryDate, "01.01.2030")
        XCTAssertEqual(r.surname, "TOSHMATOV")
        XCTAssertEqual(r.givenNames, "ALISHER")
        XCTAssertEqual(r.fullName, "TOSHMATOV ALISHER")
    }

    /// Camera slips: spaces, "«" for "<", O for 0 in dates, G for 6 in the number.
    func testIDCardMRZWithOCRSlips() throws {
        let lines = [
            "I<UZB AD12345G7 7 12345678901234«",
            "9OO1O11M3OO1O19UZB<<<<<<<<<<<7",
            "TOSHMATOV<<ALISHER<<<<<<<<<<<<",
        ]
        let r = try XCTUnwrap(MRZ.parse(lines, now: now))
        XCTAssertEqual(r.documentNumber, "AD1234567")
        XCTAssertEqual(r.birthDate, "01.01.1990")
        XCTAssertEqual(r.expiryDate, "01.01.2030")
    }

    func testPassportMRZ() throws {
        let lines = [
            "P<UZBTOSHMATOV<<ALISHER<<<<<<<<<<<<<<<<<<<<<",
            "FA12345673UZB9001011M30010191234567890123450",
        ]
        let r = try XCTUnwrap(MRZ.parse(lines, now: now))
        XCTAssertEqual(r.documentNumber, "FA1234567")
        XCTAssertEqual(r.pinfl, "12345678901234")
        XCTAssertEqual(r.birthDate, "01.01.1990")
        XCTAssertEqual(r.expiryDate, "01.01.2030")
        XCTAssertEqual(r.fullName, "TOSHMATOV ALISHER")
    }

    func testBadCheckDigitRejected() {
        let lines = ["I<UZBAD1234567012345678901234<", "9001015M3001013UZB<<<<<<<<<<<7", "TOSHMATOV<<ALISHER<<<<<<<<<<<<"]
        let r = MRZ.parse(lines, now: now)
        XCTAssertNil(r?.documentNumber)
        XCTAssertNil(r?.birthDate)
    }

    /// The printed front of an ID card, read by its labels.
    func testIDCardFront() {
        let lines = [
            "O'ZBEKISTON RESPUBLIKASI",
            "FAMILIYASI / SURNAME",
            "TOSHMATOV",
            "ISMI / GIVEN NAME(S)",
            "ALISHER",
            "OTASINING ISMI / PATRONYMIC",
            "BAXTIYOROVICH",
            "TUG'ILGAN SANASI / DATE OF BIRTH",
            "01.01.1990",
            "AMAL QILISH MUDDATI / DATE OF EXPIRY",
            "01.01.2030",
            "KARTA RAQAMI / CARD NUMBER",
            "AD1234567",
        ]
        let r = DocumentFront.parse(lines, now: now)
        XCTAssertEqual(r.surname, "TOSHMATOV")
        XCTAssertEqual(r.givenNames, "ALISHER")
        XCTAssertEqual(r.patronymic, "BAXTIYOROVICH")
        XCTAssertEqual(r.fullName, "TOSHMATOV ALISHER BAXTIYOROVICH")
        XCTAssertEqual(r.documentNumber, "AD1234567")
        XCTAssertEqual(r.birthDate, "01.01.1990")
        XCTAssertEqual(r.expiryDate, "01.01.2030")
    }

    func testDocumentVoterTrustsMRZAndAddsPatronymic() {
        var v = DocumentScanVoter()
        v.add(idCard, now: now)
        var r = v.result()
        XCTAssertEqual(r.documentNumber, "AD1234567")
        XCTAssertNil(r.patronymic)
        let front = ["OTASINING ISMI / PATRONYMIC", "BAXTIYOROVICH"]
        v.add(front, now: now)
        v.add(front, now: now)
        r = v.result()
        XCTAssertEqual(r.fullName, "TOSHMATOV ALISHER BAXTIYOROVICH")
    }
}
