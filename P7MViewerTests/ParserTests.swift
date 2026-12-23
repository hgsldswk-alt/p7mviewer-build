import XCTest

final class ParserTests: XCTestCase {
    func testFatturaPA() throws {
        let xml = """
        <p:FatturaElettronica xmlns:p="http://ivaservizi.agenziaentrate.gov.it">
        <FatturaElettronicaHeader><CedentePrestatore><DatiAnagrafici><IdFiscaleIVA><IdCodice>01234567890</IdCodice></IdFiscaleIVA>
        <Anagrafica><Denominazione>Rossi Srl</Denominazione></Anagrafica></DatiAnagrafici></CedentePrestatore></FatturaElettronicaHeader>
        <FatturaElettronicaBody><DatiGenerali><DatiGeneraliDocumento><Divisa>EUR</Divisa><Data>2026-11-30</Data><Numero>42/A</Numero>
        <ImportoTotaleDocumento>122.00</ImportoTotaleDocumento></DatiGeneraliDocumento></DatiGenerali>
        <DatiBeniServizi><DettaglioLinee><Descrizione>Consulenza</Descrizione><Quantita>1.00</Quantita><PrezzoTotale>100.00</PrezzoTotale><AliquotaIVA>22.00</AliquotaIVA></DettaglioLinee>
        <DatiRiepilogo><ImponibileImporto>100.00</ImponibileImporto><Imposta>22.00</Imposta></DatiRiepilogo></DatiBeniServizi></FatturaElettronicaBody>
        </p:FatturaElettronica>
        """
        let inv = try XCTUnwrap(InvoiceParser.parse(Data(xml.utf8)))
        XCTAssertEqual(inv.number, "42/A")
        XCTAssertEqual(inv.sellerName, "Rossi Srl")
        XCTAssertEqual(inv.total, Decimal(string: "122.00"))
        XCTAssertEqual(inv.lines.count, 1)
    }

    func testNotCMS() {
        XCTAssertThrowsError(try P7M.extract(Data("hello".utf8)))
    }
}
