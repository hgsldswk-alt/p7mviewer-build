import CoreText
import UIKit

enum ReportPDF {
    static func invoice(_ file: OpenedFile, locale: Locale) -> Data {
        guard let invoice = file.invoice else { return Data() }
        let suffix = file.sample ? " · " + tr("Sample") : ""
        return UIGraphicsPDFRenderer(bounds: Pages.paper).pdfData { context in
            let pages = Pages(context, locale)
            pages.start(tr("Invoice") + suffix)
            pages.row([invoice.formatLabel, file.name], [0.26, 0.74])
            pages.row([tr("Number"), invoice.number, tr("Date"), dateText(invoice.date, locale)], [0.26, 0.31, 0.18, 0.25])
            pages.field(tr("Seller"), invoice.sellerName)
            pages.field(tr("VAT ID"), invoice.sellerVAT)
            pages.field(tr("Buyer"), invoice.buyerName)
            let code = invoice.currency
            pages.total(invoice.taxable, invoice.vat, invoice.total, code)

            if !invoice.lines.isEmpty {
                let widths: [CGFloat] = [0.45, 0.15, 0.13, 0.27]
                pages.table([tr("Lines"), tr("Quantity"), tr("VAT"), tr("Amount")], widths)
                for item in invoice.lines {
                    let quantity = item.quantity.map { pages.number($0) } ?? "—"
                    let rate = item.vatRate.map { pages.number($0) + "%" } ?? "—"
                    pages.row([item.description, quantity, rate, money(item.amount, code, locale)], widths)
                }
            }
            pages.vatTable(InvoiceSummary.make([invoice]), code)
            pages.section(tr("Payment"))
            pages.field(tr("Payment method"), invoice.paymentMethod)
            pages.field(tr("Due date"), dateText(invoice.dueDate, locale))
            pages.field(tr("IBAN"), invoice.iban)

            if let signature = file.signature {
                pages.start(tr("Signature") + suffix)
                pages.field(tr("Invoice"), file.name)
                pages.field(tr("Number"), invoice.number)
                pages.section(signature.statusTitle)
                pages.field(tr("Signer"), signature.signer)
                pages.field(tr("Issuer"), signature.issuer)
                let formatter = DateFormatter()
                formatter.locale = locale
                formatter.dateStyle = .medium
                formatter.timeStyle = .long
                pages.field(tr("Signed on"), signature.signedAt.map { formatter.string(from: $0) } ?? "")
                pages.field(tr("Valid from"), signature.validFrom.map { formatter.string(from: $0) } ?? "")
                pages.field(tr("Valid until"), signature.validUntil.map { formatter.string(from: $0) } ?? "")
                pages.row([tr("Integrity only. Trust and revocation are not checked.")], [1])
                pages.row([tr("Signing time is supplied by the signer.")], [1])
            }
        }
    }

    static func summary(_ invoices: [Invoice], locale: Locale) -> Data {
        let groups = Dictionary(grouping: invoices) { $0.currency.uppercased() }
        return UIGraphicsPDFRenderer(bounds: Pages.paper).pdfData { context in
            let pages = Pages(context, locale)
            if groups.isEmpty {
                pages.start(tr("Summary"))
                pages.field(tr("Invoices"), "0")
            }
            for code in groups.keys.sorted() {
                guard let items = groups[code] else { continue }
                let totals = InvoiceSummary.make(items)
                pages.start(tr("Summary") + (code.count == 3 ? " · " + code : ""))
                pages.field(tr("Invoices"), String(totals.count))
                if !totals.duplicates.isEmpty { pages.row([tr("Duplicates are included in totals.")], [1]) }
                if items.contains(where: { $0.total == nil || $0.taxable == nil || $0.vat == nil }) {
                    pages.row([tr("Some amounts are missing. Totals include only available amounts.")], [1])
                }
                pages.total(items.allSatisfy { $0.taxable == nil } ? nil : totals.taxable,
                            items.allSatisfy { $0.vat == nil } ? nil : totals.vat,
                            items.allSatisfy { $0.total == nil } ? nil : totals.total, code)
                pages.vatTable(totals, code)
                let supplier: [CGFloat] = [0.66, 0.34]
                pages.table([tr("By supplier"), tr("Total")], supplier)
                for name in totals.bySeller.keys.sorted() {
                    pages.row([name, money(totals.bySeller[name], code, locale)], supplier)
                }
                pages.section(tr("Invoices"))
                let details: [CGFloat] = [0.145, 0.14, 0.235, 0.16, 0.145, 0.175]
                pages.table([tr("Date"), tr("Number"), tr("Seller") + " / " + tr("VAT ID"),
                             tr("Taxable"), tr("VAT"), tr("Total")], details)
                for invoice in items {
                    let seller = [invoice.sellerName, invoice.sellerVAT].filter { !$0.isEmpty }.joined(separator: "\n")
                    pages.row([dateText(invoice.date, locale), invoice.number, seller, money(invoice.taxable, code, locale),
                               money(invoice.vat, code, locale), money(invoice.total, code, locale)], details)
                }
            }
        }
    }
}

private final class Pages {
    static let paper = CGRect(x: 0, y: 0, width: 595.28, height: 841.89)
    private let wine = UIColor(red: 68/255, green: 8/255, blue: 0, alpha: 1)
    private let steel = UIColor(red: 104/255, green: 133/255, blue: 181/255, alpha: 1)
    private let teal = UIColor(red: 42/255, green: 140/255, blue: 130/255, alpha: 1)
    private let ink = UIColor(white: 0.13, alpha: 1)
    private let margin: CGFloat = 34
    private let lineHeight: CGFloat = 17
    private var width: CGFloat { Self.paper.width - 2 * margin }
    private var remaining: CGFloat { Self.paper.height - margin - y }
    private var y: CGFloat = 0
    private var page = 0
    private var title = ""
    private var header: ([String], [CGFloat])?
    private let context: UIGraphicsPDFRendererContext
    private let locale: Locale

    init(_ context: UIGraphicsPDFRendererContext, _ locale: Locale) {
        self.context = context
        self.locale = locale
    }

    func start(_ text: String) {
        title = text
        header = nil
        nextPage()
    }

    private func nextPage() {
        page += 1
        context.beginPage()
        (title as NSString).draw(at: CGPoint(x: margin, y: margin),
                                 withAttributes: [.font: UIFont.boldSystemFont(ofSize: 22), .foregroundColor: wine])
        (String(page) as NSString).draw(at: CGPoint(x: Self.paper.width - margin - 22, y: margin + 7),
                                       withAttributes: [.font: UIFont.boldSystemFont(ofSize: 11), .foregroundColor: steel])
        y = margin + 35
        bar(teal, 2)
        y += 10
        if let (labels, widths) = header { row(labels, widths, heading: true) }
    }

    private func bar(_ color: UIColor, _ height: CGFloat) {
        context.cgContext.setFillColor(color.cgColor)
        context.cgContext.fill(CGRect(x: margin, y: y, width: width, height: height))
    }

    func number(_ value: Decimal) -> String {
        NSDecimalNumber(decimal: value).stringValue.replacingOccurrences(of: ".", with: locale.decimalSeparator ?? ".")
    }

    func total(_ base: Decimal?, _ tax: Decimal?, _ amount: Decimal?, _ code: String) {
        let widths: [CGFloat] = [0.33, 0.33, 0.34]
        table([tr("Taxable"), tr("VAT"), tr("Total")], widths)
        row([base, tax, amount].map { money($0, code, locale) }, widths)
    }

    func vatTable(_ totals: InvoiceSummary, _ code: String) {
        guard !totals.byRate.isEmpty else { return }
        let widths: [CGFloat] = [0.33, 0.33, 0.34]
        table([tr("By VAT rate"), tr("Taxable"), tr("VAT")], widths)
        for item in totals.byRate {
            row([number(item.rate) + "%", money(item.taxable, code, locale), money(item.vat, code, locale)], widths)
        }
    }

    func field(_ name: String, _ value: String) {
        header = nil
        row([name, value], [0.26, 0.74])
    }

    func section(_ text: String) {
        header = nil
        if remaining < 115 { nextPage() }
        y += 12
        row([text], [1], heading: true)
    }

    func table(_ labels: [String], _ widths: [CGFloat]) {
        header = nil
        if remaining < 85 { nextPage() }
        y += 10
        row(labels, widths, heading: true)
        header = (labels, widths)
    }

    func row(_ values: [String], _ widths: [CGFloat], heading: Bool = false) {
        if !heading && remaining < 45 { nextPage() }
        let font = UIFont.systemFont(ofSize: 10.5, weight: heading ? .bold : .regular)
        let cells = values.map { Cell($0.isEmpty ? "—" : $0, font, heading ? wine : ink) }
        let cg = context.cgContext
        var first = true
        while cells.contains(where: { !$0.finished }) {
            if remaining < lineHeight + 9 {
                nextPage()
                first = true
            }
            if first {
                if heading { bar(steel.withAlphaComponent(0.16), 4) }
                y += 4
                first = false
            }
            if heading { bar(steel.withAlphaComponent(0.16), lineHeight) }
            var x = margin
            for (cell, fraction) in zip(cells, widths) {
                let column = fraction * width
                if let line = cell.takeLine(column - 12) {
                    cg.saveGState()
                    cg.textMatrix = .identity
                    cg.translateBy(x: x + 6, y: y + 12)
                    cg.scaleBy(x: 1, y: -1)
                    cg.textPosition = .zero
                    CTLineDraw(line, cg)
                    cg.restoreGState()
                }
                x += column
            }
            y += lineHeight
        }
        if heading { bar(steel.withAlphaComponent(0.16), 4) }
        y += 4
        bar(heading ? teal : steel.withAlphaComponent(0.35), heading ? 1 : 0.5)
        y += 1
    }

    private final class Cell {
        private let source: NSString
        private let typesetter: CTTypesetter
        private var offset = 0
        var finished: Bool { offset >= source.length }

        init(_ text: String, _ font: UIFont, _ color: UIColor) {
            source = text as NSString
            let content = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color])
            typesetter = CTTypesetterCreateWithAttributedString(content as CFAttributedString)
        }

        func takeLine(_ width: CGFloat) -> CTLine? {
            guard !finished else { return nil }
            let count = CTTypesetterSuggestLineBreak(typesetter, offset, Double(width))
            let length = count > 0 ? count : source.rangeOfComposedCharacterSequence(at: offset).length
            let line = CTTypesetterCreateLine(typesetter, CFRange(location: offset, length: length))
            offset += length
            return line
        }
    }
}
