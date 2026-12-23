import Foundation

struct InvoiceLine: Equatable {
    var description: String
    var quantity: Decimal?
    var amount: Decimal?
    var vatRate: Decimal?
}

struct InvoiceAttachment: Equatable {
    var name: String
    var data: Data

    init(name: String, data: Data) {
        let filename = (name.replacingOccurrences(of: "\\", with: "/") as NSString).lastPathComponent
        let safe = filename.components(separatedBy: .controlCharacters).joined()
            .trimmingCharacters(in: .whitespacesAndNewlines)
        self.name = safe.isEmpty || safe == "." || safe == ".." ? "attachment" : safe
        self.data = data
    }
}

struct InvoiceTax: Equatable {
    var rate: Decimal?
    var taxable: Decimal?
    var vat: Decimal?
}

struct Invoice: Equatable {
    enum Format: String { case fatturaPA = "FatturaPA", ubl = "UBL", cii = "CII", unknown = "XML" }
    var format: Format = .unknown
    var number = ""
    var date = ""
    var sellerName = ""
    var sellerVAT = ""
    var buyerName = ""
    var currency = ""
    var taxable: Decimal?
    var vat: Decimal?
    var total: Decimal?
    var iban = ""
    var dueDate = ""
    var lines: [InvoiceLine] = []
    var profile = ""
    var formatLabel: String { profile.isEmpty ? format.rawValue : profile }
    var attachments: [InvoiceAttachment] = []
    var paymentMethod = ""
    var taxes: [InvoiceTax] = []
}

final class InvoiceParser: NSObject, XMLParserDelegate {
    private var path: [String] = []
    private var text = ""
    private var inv = Invoice()
    private var line: InvoiceLine?
    private var tax: InvoiceTax?
    private var amountCurrency: String?
    private var inclusiveTotal: Decimal?
    private var attachmentName = ""
    private var header: Invoice?
    private var results: [Invoice] = []
    private var partyRole = ""   // "seller" / "buyer"

    static func parse(_ data: Data) -> Invoice? {
        parseAll(data).first
    }

    static func parseAll(_ data: Data) -> [Invoice] {
        let p = InvoiceParser()
        let x = XMLParser(data: data)
        x.shouldProcessNamespaces = false
        x.shouldResolveExternalEntities = false
        x.externalEntityResolvingPolicy = .never
        x.delegate = p
        guard x.parse(), x.parserError == nil, p.path.isEmpty, p.inv.format != .unknown else { return [] }
        if p.header == nil { p.finishInvoice() }
        return p.results
    }

    private func finishInvoice() {
        if inv.total == nil { inv.total = inclusiveTotal }
        if inv.taxable == nil, !inv.taxes.isEmpty, inv.taxes.allSatisfy({ $0.taxable != nil }) {
            inv.taxable = inv.taxes.compactMap(\.taxable).reduce(0, +)
        }
        if inv.vat == nil, !inv.taxes.isEmpty, inv.taxes.allSatisfy({ $0.vat != nil }) {
            inv.vat = inv.taxes.compactMap(\.vat).reduce(0, +)
        }
        if inv.total == nil, let base = inv.taxable, let vat = inv.vat { inv.total = base + vat }
        guard !inv.number.isEmpty || inv.total != nil || !inv.lines.isEmpty else { return }
        results.append(inv)
    }

    func parser(_ parser: XMLParser, foundInternalEntityDeclarationWithName name: String, value: String?) {
        parser.abortParsing()
    }

    private static func local(_ name: String) -> String { name.split(separator: ":").last.map(String.init) ?? name }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String] = [:]) {
        guard path.count < 100 else { parser.abortParsing(); return }
        let n = Self.local(name)
        let parent = path.last
        path.append(n)
        text = ""
        if path.count == 1 {
            switch n {
            case "FatturaElettronica": inv.format = .fatturaPA
            case "Invoice", "CreditNote": inv.format = .ubl
            case "CrossIndustryInvoice": inv.format = .cii
            default: parser.abortParsing(); return
            }
        }
        switch n {
        case "FatturaElettronicaBody" where inv.format == .fatturaPA && path.count == 2:
            if header == nil { header = inv }
        case "Allegati": attachmentName = ""
        case "DatiRiepilogo" where inv.format == .fatturaPA:
            tax = InvoiceTax()
        case "TaxSubtotal" where inv.format == .ubl && parent == "TaxTotal" && path.count == 3:
            tax = InvoiceTax()
        case "ApplicableTradeTax" where inv.format == .cii && parent == "ApplicableHeaderTradeSettlement":
            tax = InvoiceTax()
        case "CedentePrestatore", "AccountingSupplierParty", "SellerTradeParty": partyRole = "seller"
        case "CessionarioCommittente", "AccountingCustomerParty", "BuyerTradeParty": partyRole = "buyer"
        case "DettaglioLinee", "InvoiceLine", "CreditNoteLine", "IncludedSupplyChainTradeLineItem": line = InvoiceLine(description: "")
        default: break
        }
        amountCurrency = attributes["currencyID"]?.uppercased()
        if ["TaxBasisTotalAmount", "GrandTotalAmount", "PayableAmount"].contains(n), inv.currency.isEmpty {
            inv.currency = amountCurrency ?? ""
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }

    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
        text += String(decoding: CDATABlock, as: UTF8.self)
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        let n = Self.local(name)
        let v = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let parent = path.count >= 2 ? path[path.count - 2] : ""
        switch inv.format {
        case .fatturaPA: fattura(n, parent, v)
        case .ubl: ubl(n, parent, v)
        case .cii: cii(n, parent, v)
        case .unknown: break
        }
        switch n {
        case "FatturaElettronicaBody" where path.count == 2:
            if let header {
                finishInvoice()
                inv = header
            }
        case "DatiRiepilogo", "TaxSubtotal", "ApplicableTradeTax":
            if let row = tax { inv.taxes.append(row) }
            tax = nil
        case "DettaglioLinee", "InvoiceLine", "CreditNoteLine", "IncludedSupplyChainTradeLineItem":
            if let l = line { inv.lines.append(l) }
            line = nil
        case "CedentePrestatore", "AccountingSupplierParty", "SellerTradeParty",
             "CessionarioCommittente", "AccountingCustomerParty", "BuyerTradeParty":
            partyRole = ""
        default: break
        }
        path.removeLast()
        text = ""
    }

    private func setName(_ v: String) {
        if partyRole == "seller", inv.sellerName.isEmpty { inv.sellerName = v }
        if partyRole == "buyer", inv.buyerName.isEmpty { inv.buyerName = v }
    }

    private func setProfile(_ value: String) {
        let id = value.lowercased()
        if id.contains("xrechnung") { inv.profile = "XRechnung" }
        else if id.contains("factur-x") { inv.profile = "Factur-X" }
        else if id.contains("zugferd") { inv.profile = "ZUGFeRD" }
        else if inv.profile.isEmpty && id.contains("peppol") { inv.profile = "Peppol BIS" }
    }

    private var inDocumentCurrency: Bool {
        amountCurrency == nil || inv.currency.isEmpty || amountCurrency == inv.currency
    }

    private func addAttachment(_ encoded: String) {
        guard let data = Data(base64Encoded: encoded, options: .ignoreUnknownCharacters) else { return }
        let ext: String
        if data.starts(with: "%PDF-".utf8) { ext = "pdf" }
        else if data.starts(with: [0x89, 0x50, 0x4e, 0x47, 13, 10, 26, 10]) { ext = "png" }
        else if data.starts(with: [0xff, 0xd8, 0xff]) { ext = "jpg" }
        else if data.starts(with: "GIF8".utf8) { ext = "gif" }
        else if data.starts(with: [0x49, 0x49, 42, 0]) || data.starts(with: [0x4d, 0x4d, 0, 42]) { ext = "tiff" }
        else { return }
        var file = InvoiceAttachment(name: attachmentName, data: data)
        let original = (file.name as NSString).pathExtension.lowercased()
        if original != ext && !(original == "jpeg" && ext == "jpg") { file.name += "." + ext }
        inv.attachments.append(file)
    }

    private func fattura(_ n: String, _ parent: String, _ v: String) {
        switch n {
        case "Numero" where parent == "DatiGeneraliDocumento": inv.number = v
        case "Data" where parent == "DatiGeneraliDocumento": inv.date = v
        case "Divisa": inv.currency = v.uppercased()
        case "ImportoTotaleDocumento": inv.total = Self.dec(v)
        case "Denominazione": setName(v)
        case "Nome", "Cognome":
            if partyRole == "seller" { inv.sellerName = inv.sellerName.isEmpty ? v : inv.sellerName + " " + v }
            if partyRole == "buyer" { inv.buyerName = inv.buyerName.isEmpty ? v : inv.buyerName + " " + v }
        case "IdCodice" where partyRole == "seller" && inv.sellerVAT.isEmpty: inv.sellerVAT = v
        case "ImponibileImporto" where parent == "DatiRiepilogo": tax?.taxable = Self.dec(v)
        case "Imposta" where parent == "DatiRiepilogo": tax?.vat = Self.dec(v)
        case "AliquotaIVA" where parent == "DatiRiepilogo": tax?.rate = Self.dec(v)
        case "NomeAttachment" where parent == "Allegati": attachmentName = v
        case "Attachment" where parent == "Allegati": addAttachment(v)
        case "ModalitaPagamento" where inv.paymentMethod.isEmpty: inv.paymentMethod = v
        case "IBAN": if inv.iban.isEmpty { inv.iban = v }
        case "DataScadenzaPagamento": if inv.dueDate.isEmpty { inv.dueDate = v }
        case "Descrizione" where line != nil: line?.description = v
        case "Quantita" where line != nil: line?.quantity = Self.dec(v)
        case "PrezzoTotale" where line != nil: line?.amount = Self.dec(v)
        case "AliquotaIVA" where line != nil: line?.vatRate = Self.dec(v)
        default: break
        }
    }

    private func ubl(_ n: String, _ parent: String, _ v: String) {
        let top = path.count == 2
        switch n {
        case "ID" where top: inv.number = v
        case "CustomizationID", "ProfileID": if top { setProfile(v) }
        case "IssueDate" where top: inv.date = v
        case "DueDate" where top: inv.dueDate = v
        case "PaymentDueDate" where inv.dueDate.isEmpty: inv.dueDate = v
        case "PaymentMeansCode" where inv.paymentMethod.isEmpty: inv.paymentMethod = v
        case "DocumentCurrencyCode" where top: inv.currency = v.uppercased()
        case "RegistrationName" where parent == "PartyLegalEntity", "Name" where parent == "PartyName": setName(v)
        case "CompanyID" where parent == "PartyTaxScheme" && partyRole == "seller" && inv.sellerVAT.isEmpty: inv.sellerVAT = v
        case "TaxExclusiveAmount" where inDocumentCurrency: inv.taxable = Self.dec(v)
        case "TaxInclusiveAmount" where inDocumentCurrency: inclusiveTotal = Self.dec(v)
        case "TaxAmount" where parent == "TaxTotal" && path.count == 3 && inDocumentCurrency: inv.vat = Self.dec(v)
        case "TaxableAmount" where parent == "TaxSubtotal" && inDocumentCurrency: tax?.taxable = Self.dec(v)
        case "TaxAmount" where parent == "TaxSubtotal" && inDocumentCurrency: tax?.vat = Self.dec(v)
        case "Percent" where parent == "TaxCategory": tax?.rate = Self.dec(v)
        case "PayableAmount": inv.total = Self.dec(v)
        case "ID" where parent == "PayeeFinancialAccount": if inv.iban.isEmpty { inv.iban = v }
        case "Name" where parent == "Item" && line != nil: line?.description = v
        case "Description" where parent == "Item" && line?.description.isEmpty == true: line?.description = v
        case "InvoicedQuantity", "CreditedQuantity": line?.quantity = Self.dec(v)
        case "LineExtensionAmount" where line != nil && parent.hasSuffix("Line"): line?.amount = Self.dec(v)
        case "Percent" where parent == "ClassifiedTaxCategory": line?.vatRate = Self.dec(v)
        default: break
        }
    }

    private func cii(_ n: String, _ parent: String, _ v: String) {
        switch n {
        case "ID" where parent == "ExchangedDocument": inv.number = v
        case "ID" where parent == "GuidelineSpecifiedDocumentContextParameter": setProfile(v)
        case "TypeCode" where parent == "SpecifiedTradeSettlementPaymentMeans" && inv.paymentMethod.isEmpty:
            inv.paymentMethod = v
        case "DateTimeString" where path.contains("IssueDateTime") && path.contains("ExchangedDocument"):
            inv.date = v.count == 8 ? "\(v.prefix(4))-\(v.dropFirst(4).prefix(2))-\(v.suffix(2))" : v
        case "DateTimeString" where path.contains("DueDateDateTime"):
            if inv.dueDate.isEmpty { inv.dueDate = v.count == 8 ? "\(v.prefix(4))-\(v.dropFirst(4).prefix(2))-\(v.suffix(2))" : v }
        case "InvoiceCurrencyCode": inv.currency = v.uppercased()
        case "Name" where parent == "SellerTradeParty" || parent == "BuyerTradeParty": setName(v)
        case "ID" where parent == "SpecifiedTaxRegistration" && partyRole == "seller" && inv.sellerVAT.isEmpty: inv.sellerVAT = v
        case "TaxBasisTotalAmount": inv.taxable = Self.dec(v)
        case "TaxTotalAmount" where inDocumentCurrency: inv.vat = Self.dec(v)
        case "GrandTotalAmount": inv.total = Self.dec(v)
        case "BasisAmount" where parent == "ApplicableTradeTax": tax?.taxable = Self.dec(v)
        case "CalculatedAmount" where parent == "ApplicableTradeTax": tax?.vat = Self.dec(v)
        case "RateApplicablePercent" where parent == "ApplicableTradeTax" && tax != nil: tax?.rate = Self.dec(v)
        case "IBANID": if inv.iban.isEmpty { inv.iban = v }
        case "Name" where parent == "SpecifiedTradeProduct": line?.description = v
        case "BilledQuantity": line?.quantity = Self.dec(v)
        case "LineTotalAmount": line?.amount = Self.dec(v)
        case "RateApplicablePercent" where line != nil: line?.vatRate = Self.dec(v)
        default: break
        }
    }

    static func dec(_ s: String) -> Decimal? {
        let value = s.trimmingCharacters(in: .whitespacesAndNewlines)
        let digits = value.dropFirst(value.first == "-" || value.first == "+" ? 1 : 0)
        var seenPoint = false
        var digitCount = 0
        for byte in digits.utf8 {
            if (48...57).contains(byte) { digitCount += 1 }
            else if byte == 46 && !seenPoint { seenPoint = true }
            else { return nil }
        }
        guard (1...38).contains(digitCount) else { return nil }
        return Decimal(string: value, locale: Locale(identifier: "en_US_POSIX"))
    }
}
