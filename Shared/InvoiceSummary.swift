import Foundation

struct InvoiceSummary: Equatable {
    struct RateRow: Equatable { var rate: Decimal; var taxable: Decimal; var vat: Decimal }
    var count = 0
    var taxable: Decimal = 0
    var vat: Decimal = 0
    var total: Decimal = 0
    var byRate: [RateRow] = []
    var bySeller: [String: Decimal] = [:]
    var duplicates: [[Int]] = []

    static func make(_ invoices: [Invoice]) -> InvoiceSummary {
        var s = InvoiceSummary()
        var rates: [Decimal: RateRow] = [:]
        var seen: [String: [Int]] = [:]
        for (i, inv) in invoices.enumerated() {
            s.count += 1
            s.taxable += inv.taxable ?? 0
            s.vat += inv.vat ?? 0
            s.total += inv.total ?? 0
            let seller = inv.sellerName.isEmpty ? "—" : inv.sellerName
            s.bySeller[seller, default: 0] += inv.total ?? 0
            for row in rateRows(inv) {
                var current = rates[row.rate] ?? RateRow(rate: row.rate, taxable: 0, vat: 0)
                current.taxable += row.taxable
                current.vat += row.vat
                rates[row.rate] = current
            }
            let key = duplicateKey(inv)
            if !key.isEmpty { seen[key, default: []].append(i) }
        }
        s.byRate = rates.values.sorted { $0.rate < $1.rate }
        s.duplicates = seen.values.filter { $0.count > 1 }.sorted { $0[0] < $1[0] }
        return s
    }

    private static func rateRows(_ inv: Invoice) -> [RateRow] {
        let reported = inv.taxes.compactMap { row -> RateRow? in
            guard let rate = row.rate, let base = row.taxable, let vat = row.vat else { return nil }
            return RateRow(rate: rate, taxable: base, vat: vat)
        }
        if !reported.isEmpty { return reported }
        var byRate: [Decimal: Decimal] = [:]
        for line in inv.lines {
            guard let rate = line.vatRate, let amount = line.amount else { continue }
            byRate[rate, default: 0] += amount
        }
        return byRate.map { rate, base in
            var exact = base * rate / 100
            var rounded = Decimal.zero
            NSDecimalRound(&rounded, &exact, 2, .plain)
            return RateRow(rate: rate, taxable: base, vat: rounded)
        }
    }

    static func duplicateKey(_ inv: Invoice) -> String {
        func normalize(_ s: String) -> String { s.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() }
        let number = normalize(inv.number)
        let vat = normalize(inv.sellerVAT)
        let who = vat.isEmpty ? normalize(inv.sellerName) : vat
        guard !number.isEmpty, !who.isEmpty, let amount = inv.total else { return "" }
        return [who, number, normalize(inv.currency), NSDecimalNumber(decimal: amount).stringValue]
            .map { "\($0.utf8.count):\($0)" }.joined()
    }

    static func csv(_ invoices: [Invoice]) -> String {
        csv(invoices, locale: Locale(identifier: "en_US_POSIX"))
    }

    static func csv(_ invoices: [Invoice], locale: Locale) -> String {
        let decimal = locale.decimalSeparator == "," ? "," : "."
        let language = locale.language.languageCode?.identifier
        let separator = decimal == "," || language == "de" || language == "it" ? ";" : ","
        let ignored = CharacterSet.whitespacesAndNewlines.union(.controlCharacters)
        func field(_ value: String) -> String {
            var text = value
            if let first = value.trimmingCharacters(in: ignored).first, "=+-@＝＋－＠".contains(first) {
                text = "'" + value
            }
            if text.contains(separator) || text.contains("\"") || text.rangeOfCharacter(from: .newlines) != nil {
                return "\"" + text.replacingOccurrences(of: "\"", with: "\"\"") + "\""
            }
            return text
        }
        func amount(_ value: Decimal?) -> String {
            guard let value else { return "" }
            return NSDecimalNumber(decimal: value).stringValue.replacingOccurrences(of: ".", with: decimal)
        }
        let headers = ["number", "date", "seller", "seller_vat", "buyer", "currency", "taxable", "vat", "total", "due_date", "iban"]
        var out = headers.joined(separator: separator) + "\n"
        for i in invoices {
            var fields = [i.number, i.date, i.sellerName, i.sellerVAT, i.buyerName, i.currency].map(field)
            fields += [amount(i.taxable), amount(i.vat), amount(i.total), field(i.dueDate), field(i.iban)]
            out += fields.joined(separator: separator) + "\n"
        }
        return out
    }
}
