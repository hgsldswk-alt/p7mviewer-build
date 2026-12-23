import XCTest

final class InvoiceImportTests: XCTestCase {
    func testMalformedXMLDoesNotReturnPartialInvoice() {
        for xml in ["<Invoice><ID>42</ID>", "<Invoice/>", "<NotAnInvoice><ID>1</ID></NotAnInvoice>"] {
            XCTAssertNil(InvoiceParser.parse(Data(xml.utf8)))
        }
        XCTAssertNil(InvoiceParser.dec("12.50 EUR"))
        XCTAssertNil(InvoiceParser.dec("12,50"))
        XCTAssertEqual(InvoiceParser.dec("-12.50"), Decimal(-125) / 10)
    }

    func testFatturaBatchKeepsHeaderAndSeparatesAttachmentsAndTax() throws {
        let pdf = Data("%PDF-1.7\n".utf8)
        let xml = """
        <FatturaElettronica>
          <FatturaElettronicaHeader><CedentePrestatore><Denominazione>Rossi</Denominazione></CedentePrestatore></FatturaElettronicaHeader>
          <FatturaElettronicaBody>
            <DatiGeneraliDocumento><Numero>A</Numero><Divisa>EUR</Divisa></DatiGeneraliDocumento>
            <DatiBeniServizi>
              <DettaglioLinee><AliquotaIVA>22</AliquotaIVA><PrezzoTotale>100</PrezzoTotale></DettaglioLinee>
              <DatiRiepilogo><AliquotaIVA>22</AliquotaIVA><ImponibileImporto>90</ImponibileImporto><Imposta>19.80</Imposta></DatiRiepilogo>
              <DatiRiepilogo><AliquotaIVA>10</AliquotaIVA><ImponibileImporto>10</ImponibileImporto><Imposta>1</Imposta></DatiRiepilogo>
            </DatiBeniServizi>
            <DettaglioPagamento><ModalitaPagamento>MP05</ModalitaPagamento><DataScadenzaPagamento>2026-12-21</DataScadenzaPagamento><IBAN>IT01</IBAN></DettaglioPagamento>
            <Allegati><NomeAttachment>../paper.pdf</NomeAttachment><Attachment>\(pdf.base64EncodedString())</Attachment></Allegati>
          </FatturaElettronicaBody>
          <FatturaElettronicaBody>
            <DatiGeneraliDocumento><Numero>B</Numero><ImportoTotaleDocumento>3</ImportoTotaleDocumento></DatiGeneraliDocumento>
          </FatturaElettronicaBody>
        </FatturaElettronica>
        """
        let invoices = InvoiceParser.parseAll(Data(xml.utf8))
        XCTAssertEqual(invoices.map(\.number), ["A", "B"])
        XCTAssertEqual(invoices.map(\.sellerName), ["Rossi", "Rossi"])
        let invoice = try XCTUnwrap(invoices.first)
        XCTAssertEqual(invoice.paymentMethod, "MP05")
        XCTAssertEqual(invoice.iban, "IT01")
        XCTAssertEqual(invoice.dueDate, "2026-12-21")
        XCTAssertEqual(invoice.attachments, [InvoiceAttachment(name: "paper.pdf", data: pdf)])
        XCTAssertEqual(invoices.last?.attachments.count, 0)
        let totals = InvoiceSummary.make(invoices)
        XCTAssertEqual(totals.total, Decimal(1238) / 10)
        XCTAssertEqual(totals.byRate.map(\.rate), [10, 22])
        XCTAssertEqual(totals.byRate.last?.vat, Decimal(198) / 10)
        XCTAssertEqual(totals.byRate.last?.taxable, 90)
    }

    func testXRechnungUBLUsesInvoiceCurrency() throws {
        let xml = """
        <Invoice xmlns:c="urn:test">
          <c:CustomizationID>urn:xoev-de:kosit:standard:xrechnung_3.0</c:CustomizationID><c:ID>U</c:ID>
          <c:DocumentCurrencyCode>EUR</c:DocumentCurrencyCode>
          <c:AccountingSupplierParty><c:PartyName><c:Name>S</c:Name></c:PartyName></c:AccountingSupplierParty>
          <c:AccountingCustomerParty><c:PartyLegalEntity><c:RegistrationName>B</c:RegistrationName></c:PartyLegalEntity></c:AccountingCustomerParty>
          <c:PaymentMeans><c:PaymentMeansCode>58</c:PaymentMeansCode><c:PaymentDueDate>2026-12-22</c:PaymentDueDate></c:PaymentMeans>
          <c:TaxTotal><c:TaxAmount currencyID="EUR">19</c:TaxAmount>
            <c:TaxSubtotal><c:TaxableAmount>100</c:TaxableAmount><c:TaxAmount>19</c:TaxAmount><c:TaxCategory><c:Percent>19</c:Percent></c:TaxCategory></c:TaxSubtotal>
          </c:TaxTotal>
          <c:TaxTotal><c:TaxAmount currencyID="USD">21</c:TaxAmount></c:TaxTotal>
          <c:LegalMonetaryTotal><c:PayableAmount>119</c:PayableAmount></c:LegalMonetaryTotal>
        </Invoice>
        """
        let inv = try XCTUnwrap(InvoiceParser.parse(Data(xml.utf8)))
        XCTAssertEqual(inv.formatLabel, "XRechnung")
        XCTAssertEqual(inv.sellerName, "S")
        XCTAssertEqual(inv.buyerName, "B")
        XCTAssertEqual(inv.dueDate, "2026-12-22")
        XCTAssertEqual(inv.paymentMethod, "58")
        XCTAssertEqual(inv.vat, 19)
        XCTAssertEqual(InvoiceSummary.make([inv]).byRate.first?.rate, 19)
    }

    func testFacturXCII() throws {
        let xml = """
        <CrossIndustryInvoice>
          <GuidelineSpecifiedDocumentContextParameter><ID>urn:factur-x.eu:1p0:basic</ID></GuidelineSpecifiedDocumentContextParameter>
          <ExchangedDocument><ID>C</ID><IssueDateTime><DateTimeString>20261201</DateTimeString></IssueDateTime></ExchangedDocument>
          <ApplicableHeaderTradeSettlement>
            <InvoiceCurrencyCode>EUR</InvoiceCurrencyCode>
            <SpecifiedTradeSettlementPaymentMeans><TypeCode>58</TypeCode><IBANID>FR01</IBANID></SpecifiedTradeSettlementPaymentMeans>
            <DueDateDateTime><DateTimeString>20261231</DateTimeString></DueDateDateTime>
            <ApplicableTradeTax><CalculatedAmount>20</CalculatedAmount><BasisAmount>100</BasisAmount><RateApplicablePercent>20</RateApplicablePercent></ApplicableTradeTax>
            <GrandTotalAmount>120</GrandTotalAmount>
          </ApplicableHeaderTradeSettlement>
        </CrossIndustryInvoice>
        """
        let inv = try XCTUnwrap(InvoiceParser.parse(Data(xml.utf8)))
        XCTAssertEqual(inv.formatLabel, "Factur-X")
        XCTAssertEqual(inv.date, "2026-12-01")
        XCTAssertEqual(inv.dueDate, "2026-12-31")
        XCTAssertEqual(inv.iban, "FR01")
        XCTAssertEqual(InvoiceSummary.make([inv]).byRate.first?.vat, 20)
    }

    func testDuplicateRequiresAmountAndCurrencyAndIgnoresDate() {
        var a = Invoice()
        a.number = "42"; a.sellerName = "Rossi"; a.date = "2026-12-01"; a.currency = "EUR"; a.total = 120
        var b = a; b.date = "2026-12-02"
        var c = a; c.total = 100
        var d = a; d.currency = "USD"
        XCTAssertEqual(InvoiceSummary.make([a, b, c, d]).duplicates, [[0, 1]])
    }

    func testCSVLocaleAndTextEscaping() {
        var inv = Invoice()
        inv.number = "=1+1"
        inv.sellerName = "Rossi; \"Srl\""
        inv.buyerName = "\t@foo"
        inv.total = Decimal(-125) / 10
        for locale in ["de_DE", "it_IT"] {
            let csv = InvoiceSummary.csv([inv], locale: Locale(identifier: locale))
            XCTAssertTrue(csv.hasPrefix("number;date;seller"))
            XCTAssertTrue(csv.contains("\"Rossi; \"\"Srl\"\"\""))
            XCTAssertTrue(csv.contains("'=1+1;"))
            XCTAssertTrue(csv.contains("'\t@foo;"))
            XCTAssertTrue(csv.contains(";-12,5;"))
        }
    }

    func testNestedPECPreservesSignedBytesAndSkipsMailMetadata() {
        let signed = Data([0x30, 0, 0xff, 0x80, 13, 10])
        let inner = """
        Content-Type: multipart/mixed; boundary="inner"

        --inner
        Content-Type: application/octet-stream
        Content-Disposition: attachment;
         filename*=UTF-8''A%201.xml.p7m
        Content-Transfer-Encoding: base64

        \(signed.base64EncodedString())
        --inner
        Content-Type: application/xml; name=second.xml
        Content-Transfer-Encoding: quoted-printable

        =3CInvoice=3E
        --inner--
        """
        let envelope = """
        Content-Type: multipart/signed; boundary=outer

        --outer
        Content-Type: application/xml; name=daticert.xml

        <delivery/>
        --outer
        Content-Type: message/rfc822; name=postacert.eml
        Content-Transfer-Encoding: base64

        \(Data(inner.utf8).base64EncodedString())
        --outer
        Content-Type: application/pkcs7-signature; name=smime.p7s

        ignored
        --outer--
        """.replacingOccurrences(of: "\n", with: "\r\n")
        let files = PEC.attachments(Data(envelope.utf8))
        XCTAssertEqual(files.map(\.name), ["A 1.xml.p7m", "second.xml"])
        XCTAssertEqual(files.map(\.data), [signed, Data("<Invoice>".utf8)])
    }
}
