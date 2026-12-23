import XCTest

final class SummaryTests: XCTestCase {
    private func inv(_ n: String, _ seller: String, _ vatID: String, _ total: Decimal, lines: [InvoiceLine] = []) -> Invoice {
        var i = Invoice()
        i.number = n; i.date = "2026-12-01"; i.sellerName = seller; i.sellerVAT = vatID
        i.taxable = total / 1.22; i.vat = total - total / 1.22; i.total = total; i.lines = lines
        return i
    }

    func testTotalsRatesAndSellers() {
        let a = inv("1", "Rossi Srl", "IT01", 122, lines: [InvoiceLine(description: "x", quantity: 1, amount: 100, vatRate: 22)])
        let b = inv("2", "Bianchi", "IT02", 110, lines: [InvoiceLine(description: "y", quantity: 1, amount: 100, vatRate: 10)])
        let s = InvoiceSummary.make([a, b])
        XCTAssertEqual(s.count, 2)
        XCTAssertEqual(s.total, 232)
        XCTAssertEqual(s.byRate.map(\.rate), [10, 22])
        XCTAssertEqual(s.byRate.last?.vat, 22)
        XCTAssertEqual(s.bySeller["Rossi Srl"], 122)
        XCTAssertTrue(s.duplicates.isEmpty)
    }

    func testDuplicateDetection() {
        let a = inv("42/A", "Rossi Srl", "it01", 122)
        let b = inv("42/a ", "Rossi S.r.l.", "IT01", 122)
        let c = inv("43", "Rossi Srl", "IT01", 50)
        XCTAssertEqual(InvoiceSummary.make([a, c, b]).duplicates, [[0, 2]])
        var noNumber = a; noNumber.number = ""
        XCTAssertEqual(InvoiceSummary.duplicateKey(noNumber), "")
    }

    func testCSVQuotesCommas() {
        let csv = InvoiceSummary.csv([inv("1", "Rossi, Srl", "IT01", 122)])
        XCTAssertTrue(csv.hasPrefix("number,date,seller"))
        XCTAssertTrue(csv.contains("\"Rossi, Srl\""))
    }
}
