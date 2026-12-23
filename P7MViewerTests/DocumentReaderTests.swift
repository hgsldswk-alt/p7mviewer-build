import XCTest

final class DocumentReaderTests: XCTestCase {
    private func decode(_ name: String, _ data: Data) throws -> OpenedFile {
        let files = DocumentReader.decode(InputFile(name: name, data: data))
        XCTAssertEqual(files.count, 1)
        return try XCTUnwrap(files.first)
    }

    private func envelope(_ payload: Data?) -> Data {
        var bytes = Data([0x30, 0x80, 6, 9, 42, 134, 72, 134, 247, 13, 1, 7, 2,
                          0xa0, 0x80, 0x30, 0x80, 2, 1, 1, 0x31, 0,
                          0x30, 0x80, 6, 9, 42, 134, 72, 134, 247, 13, 1, 7, 1])
        if let payload {
            bytes.append(contentsOf: [0xa0, 0x80, 4, 0x82, UInt8(payload.count >> 8), UInt8(payload.count & 255)])
            bytes.append(payload)
            bytes.append(contentsOf: [0, 0])
        }
        bytes.append(contentsOf: [0, 0, 0x31, 0, 0, 0, 0, 0, 0, 0])
        return bytes
    }

    func testDecodeErrorsRetainSource() throws {
        let cases: [(String, String, OpenedFile.Problem)] = [
            ("invalid.p7m", "broken", .notCMS),
            ("unknown.xml", "<Receipt/>", .unsupported),
            ("other.xml", "<OtherInvoice/>", .unsupported),
            ("truncated.xml", "<Invoice><ID>A</ID>", .malformed),
            ("locked.pdf", "broken", .badPDF),
            ("empty.eml", "Content-Type: text/plain\n\nNo attachment", .emptyMail)
        ]
        for (name, source, problem) in cases {
            let file = try decode(name, Data(source.utf8))
            XCTAssertEqual(file.issue, problem, name)
            XCTAssertEqual(file.rawXML, source)
            XCTAssertNil(file.saved)
            XCTAssertNil(file.invoice)
        }
        let detached = try decode("invoice.P7S", envelope(nil))
        XCTAssertEqual(detached.issue, .detached)
        XCTAssertNotNil(detached.signature)
        XCTAssertNil(detached.invoice)
    }

    func testDecodeMultipleBodiesAndRestoreSelectedRecord() throws {
        let body = ["A", "B"].map { number in
            "<FatturaElettronicaBody><DatiGeneraliDocumento><Numero>\(number)</Numero></DatiGeneraliDocumento></FatturaElettronicaBody>"
        }.joined()
        let xml = "<FatturaElettronica>\(body)</FatturaElettronica>"
        let input = InputFile(name: "batch.xml.P7M", data: envelope(Data(xml.utf8)))
        let files = DocumentReader.decode(input)
        XCTAssertEqual(files.compactMap { $0.invoice?.number }, ["A", "B"])
        XCTAssertEqual(Set(files.map(\.id)).count, 2)
        var record = try XCTUnwrap(files.last?.saved)
        XCTAssertEqual(record.index, 1)
        record.paid = true
        let data = try PropertyListEncoder().encode(record)
        let saved = try PropertyListDecoder().decode(SavedInput.self, from: data)
        let restored = DocumentReader.decode(saved.file, restoring: saved)
        XCTAssertEqual(restored.count, 1)
        let file = try XCTUnwrap(restored.first)
        XCTAssertEqual(file.id, record.id)
        XCTAssertTrue(file.paid)
        XCTAssertEqual(file.invoice?.number, "B")
        XCTAssertEqual(file.rawXML, xml)
        XCTAssertNotNil(file.signature)
        XCTAssertTrue(file.searchable.contains("batch.xml.P7M"))
        record.index = 99
        XCTAssertTrue(DocumentReader.decode(input, restoring: record).isEmpty)
    }

    private func pdf(xml: String? = nil) -> Data {
        let af = xml == nil ? "" : "/AF [4 0 R]"
        var objects = [
            "<< /Type /Catalog /Pages 2 0 R \(af) >>",
            "<< /Type /Pages /Count 1 /Kids [3 0 R] >>",
            "<< /Type /Page /Parent 2 0 R /Resources << >> /MediaBox [0 0 200 200] >>"
        ]
        if let xml {
            objects.append("<< /Type /Filespec /F (invoice.xml) /EF << /F 5 0 R >> >>")
            objects.append("<< /Type /EmbeddedFile /Length \(xml.utf8.count) >>\nstream\n\(xml)\nendstream")
        }
        var output = "%PDF-1.7\n"
        var table = "xref\n0 \(objects.count + 1)\n0000000000 65535 f \n"
        for (i, object) in objects.enumerated() {
            table += String(format: "%010d 00000 n \n", Int32(output.utf8.count))
            output += "\(i + 1) 0 obj\n\(object)\nendobj\n"
        }
        let offset = output.utf8.count
        output += table + "trailer\n<< /Size \(objects.count + 1) /Root 1 0 R >>\nstartxref\n\(offset)\n%%EOF\n"
        return Data(output.utf8)
    }

    func testPDFInEnvelopeCanBePreviewedWithoutXML() throws {
        let original = pdf()
        let file = try decode("paper.pdf.p7m", envelope(original))
        XCTAssertNil(file.issue)
        XCTAssertNil(file.invoice)
        XCTAssertEqual(file.pdf, original)
        XCTAssertEqual(file.title, "PDF")
        XCTAssertNotNil(file.saved)
        XCTAssertEqual(file.id, file.saved?.id)
        XCTAssertNotNil(file.signature)
    }

    func testArchiveKeepsOneSourceWithIndependentPaymentStates() throws {
        let body = ["ONE", "TWO"].map {
            "<FatturaElettronicaBody><DatiGeneraliDocumento><Numero>\($0)</Numero></DatiGeneraliDocumento></FatturaElettronicaBody>"
        }.joined()
        let xml = "<FatturaElettronica>\(body)</FatturaElettronica>"
        let input = InputFile(name: "two.xml", data: Data(xml.utf8))
        var records = DocumentReader.decode(input).compactMap(\.saved)
        guard records.count == 2 else { return XCTFail("Expected two bills") }
        XCTAssertEqual(records[0].sourceID, records[1].sourceID)
        let batch = UUID()
        for index in records.indices { records[index].batchID = batch }
        try SavedInput.commit(records)
        defer { for record in records { try? record.remove() } }
        XCTAssertTrue(try SavedInput.committed(batch))
        records[0].paid = true
        try records[0].store()
        let restored = try SavedInput.restore().0.filter { $0.saved?.batchID == batch }
        XCTAssertEqual(restored.count, 2)
        XCTAssertEqual(restored.first { $0.id == records[0].id }?.paid, true)
        XCTAssertEqual(restored.first { $0.id == records[1].id }?.paid, false)
        try records[0].remove()
        let remaining = try SavedInput.restore().0.filter { $0.saved?.batchID == batch }
        XCTAssertEqual(remaining.compactMap { $0.invoice?.number }, ["TWO"])
        try records[1].remove()
        XCTAssertFalse(try SavedInput.committed(batch))
    }

    func testPDFWithAssociatedInvoicePreservesBothSources() throws {
        let xml = "<Invoice><ID>U-24</ID><PayableAmount>15.80</PayableAmount></Invoice>"
        let original = pdf(xml: xml)
        let file = try decode("attached.pdf", original)
        XCTAssertNil(file.issue)
        XCTAssertEqual(file.invoice?.number, "U-24")
        XCTAssertEqual(file.rawXML, xml)
        XCTAssertEqual(file.pdf, original)
    }

    func testCSVKeepsLineBreaksAndProtectsTextOnly() {
        var invoice = Invoice()
        invoice.sellerName = "A\r\nB"
        invoice.number = "-42"
        invoice.total = -42
        let csv = InvoiceSummary.csv([invoice])
        XCTAssertTrue(csv.contains("\"A\r\nB\""))
        XCTAssertTrue(csv.contains("'-42,"))
        XCTAssertTrue(csv.contains(",-42,"))
    }
}
