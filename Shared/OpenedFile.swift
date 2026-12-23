import Foundation
import PDFKit

struct OpenedFile: Identifiable {
    enum Problem: Equatable {
        case unreadable, tooLarge, notCMS, detached, malformed, unsupported, emptyMail, badPDF

        var message: String {
            switch self {
            case .unreadable: return tr("Could not read the file. Try importing it again.")
            case .tooLarge: return tr("Limit per file: 25 MB. Limit per batch: 80 MB.")
            case .notCMS: return tr("This is not a readable CMS envelope.")
            case .detached: return tr("This signature has no content. Open the original document.")
            case .malformed: return tr("The invoice is incomplete or damaged.")
            case .unsupported: return tr("Unsupported invoice format. You can still inspect the source.")
            case .emptyMail: return tr("No supported invoice attachments in this email.")
            case .badPDF: return tr("The PDF is locked or damaged.")
            }
        }
    }

    var id: UUID
    let name: String
    var invoice: Invoice?
    var signature: SignatureInfo?
    var rawXML: String?
    var pdf: Data?
    var issue: Problem?
    var paid = false
    var saved: SavedInput?
    var sample = false

    var seller: String {
        guard let value = invoice?.sellerName, !value.isEmpty else { return name }
        return value
    }

    var title: String { invoice?.formatLabel ?? (pdf == nil ? (name as NSString).pathExtension.uppercased() : "PDF") }

    var duplicateKey: String { invoice.map(InvoiceSummary.duplicateKey) ?? "" }
    var searchable: String {
        guard let i = invoice else { return name }
        return [name, i.number, i.date, i.sellerName, i.sellerVAT, i.buyerName, i.iban, i.currency,
                i.total.map { NSDecimalNumber(decimal: $0).stringValue } ?? ""].joined(separator: " ")
    }
}

struct SavedInput: Codable {
    var id = UUID()
    var imported = Date()
    var file: InputFile
    var index = 0
    var paid = false
    var sourceID = UUID()
    var batchID = UUID()

    private struct Entry: Codable {
        let id: UUID
        let imported: Date
        let index: Int
        var paid: Bool
        let sourceID: UUID
        let name: String

        init(_ record: SavedInput) {
            id = record.id
            imported = record.imported
            index = record.index
            paid = record.paid
            sourceID = record.sourceID
            name = record.file.name
        }
    }

    private static func directory() throws -> URL {
        let fm = FileManager.default
        var dir = try fm.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("Invoices", isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try dir.setResourceValues(values)
        return dir
    }

    private static func write(_ entries: [Entry], to directory: URL) throws {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        try encoder.encode(entries).write(to: directory.appendingPathComponent("index.plist"),
                                          options: [.atomic, .completeFileProtection])
    }

    private static func entries(_ directory: URL) throws -> [Entry] {
        let data = try Data(contentsOf: directory.appendingPathComponent("index.plist"))
        return try PropertyListDecoder().decode([Entry].self, from: data)
    }

    static func committed(_ batch: UUID) throws -> Bool {
        let path = try directory().appendingPathComponent(batch.uuidString)
        return FileManager.default.fileExists(atPath: path.path)
    }

    static func commit(_ records: [SavedInput]) throws {
        guard let batch = records.first?.batchID else { return }
        let root = try directory()
        let fm = FileManager.default
        let stage = root.appendingPathComponent(UUID().uuidString + ".partial")
        try fm.createDirectory(at: stage, withIntermediateDirectories: false)
        do {
            var written = Set<UUID>()
            for record in records where written.insert(record.sourceID).inserted {
                try record.file.data.write(to: stage.appendingPathComponent(record.sourceID.uuidString),
                                           options: .completeFileProtection)
            }
            try write(records.map(Entry.init), to: stage)
            try fm.moveItem(at: stage, to: root.appendingPathComponent(batch.uuidString))
        } catch {
            try? fm.removeItem(at: stage)
            throw error
        }
    }

    func store() throws {
        let path = try Self.directory().appendingPathComponent(batchID.uuidString)
        var items = try Self.entries(path)
        guard let i = items.firstIndex(where: { $0.id == id }) else { throw CocoaError(.fileNoSuchFile) }
        items[i].paid = paid
        try Self.write(items, to: path)
    }

    func remove() throws {
        let path = try Self.directory().appendingPathComponent(batchID.uuidString)
        let fm = FileManager.default
        guard fm.fileExists(atPath: path.path) else { return }
        let remaining = try Self.entries(path).filter { $0.id != id }
        if remaining.isEmpty {
            try fm.removeItem(at: path)
        } else {
            try Self.write(remaining, to: path)
            if !remaining.contains(where: { $0.sourceID == sourceID }) {
                try fm.removeItem(at: path.appendingPathComponent(sourceID.uuidString))
            }
        }
    }

    static func restore() throws -> ([OpenedFile], Bool) {
        let paths = try FileManager.default.contentsOfDirectory(at: directory(), includingPropertiesForKeys: nil)
        var files: [OpenedFile] = []
        var failed = false
        for path in paths {
            guard let batch = UUID(uuidString: path.lastPathComponent) else { continue }
            guard let items = try? entries(path) else { failed = true; continue }
            for (source, rows) in Dictionary(grouping: items, by: \.sourceID) {
                let url = path.appendingPathComponent(source.uuidString)
                guard let bytes = try? Data(contentsOf: url, options: .mappedIfSafe), let name = rows.first?.name else {
                    failed = true
                    continue
                }
                let input = InputFile(name: name, data: bytes)
                let decoded = DocumentReader.decode(input)
                for row in rows {
                    guard decoded.indices.contains(row.index), decoded[row.index].issue == nil else { failed = true; continue }
                    var result = decoded[row.index]
                    result.id = row.id
                    result.paid = row.paid
                    result.saved = SavedInput(id: row.id, imported: row.imported, file: input, index: row.index,
                                              paid: row.paid, sourceID: source, batchID: batch)
                    files.append(result)
                }
            }
        }
        files.sort { ($0.saved?.imported ?? .distantPast) > ($1.saved?.imported ?? .distantPast) }
        return (files, failed)
    }
}

enum DocumentReader {
    static func read(_ urls: [URL]) -> [OpenedFile] {
        var used = 0
        return urls.flatMap { url -> [OpenedFile] in
            do {
                let input = try InputFile.read(url)
                used += input.data.count
                guard used <= InputFile.batchLimit else {
                    return [OpenedFile(id: UUID(), name: input.name, issue: .tooLarge)]
                }
                return decode(input)
            } catch {
                let large = (error as? CocoaError)?.code == .fileReadTooLarge
                return [OpenedFile(id: UUID(), name: url.lastPathComponent, issue: large ? .tooLarge : .unreadable)]
            }
        }
    }

    static func decode(_ input: InputFile, restoring: SavedInput? = nil) -> [OpenedFile] {
        let name = input.name
        let ext = (name as NSString).pathExtension.lowercased()
        var base = OpenedFile(id: restoring?.id ?? UUID(), name: name, paid: restoring?.paid ?? false)
        var data = input.data
        if ext == "eml" {
            let items = PEC.attachments(data)
            guard !items.isEmpty else {
                base.issue = .emptyMail
                base.rawXML = original(data)
                return [base]
            }
            return items.flatMap { decode(InputFile(name: $0.name, data: $0.data)) }
        }
        if ext == "p7m" || ext == "p7s" {
            do {
                data = try P7M.extract(input.data)
                base.signature = SignatureInfo.inspect(input.data)
            } catch {
                let detached = (error as? P7M.Failure) == .noContent
                base.issue = detached ? .detached : .notCMS
                if detached { base.signature = SignatureInfo.inspect(input.data) }
                base.rawXML = original(input.data)
                return [base]
            }
        }
        if data.starts(with: "%PDF-".utf8) || ext == "pdf" {
            guard let pdf = PDFDocument(data: data), !pdf.isLocked, pdf.pageCount > 0 else {
                base.issue = .badPDF
                base.rawXML = original(data)
                return [base]
            }
            base.pdf = data
            base.saved = restoring ?? SavedInput(id: base.id, file: input)
            if let xml = embeddedInvoice(pdf) {
                data = xml
            } else { return [base] }
        }
        base.rawXML = original(data)
        let parsed = InvoiceParser.parseAll(data)
        guard !parsed.isEmpty else {
            base.saved = nil
            let parser = XMLParser(data: data)
            parser.shouldResolveExternalEntities = false
            parser.externalEntityResolvingPolicy = .never
            let xml = base.rawXML ?? ""
            let root = XMLRoot()
            parser.delegate = root
            base.issue = !xml.contains("<!DOCTYPE") && parser.parse() && parser.parserError == nil && !root.recognized
                ? .unsupported : .malformed
            return [base]
        }
        let sourceID = UUID()
        let indices = restoring.map { [$0.index] } ?? Array(parsed.indices)
        return indices.compactMap { index in
            guard parsed.indices.contains(index) else { return nil }
            let record = restoring ?? SavedInput(file: input, index: index, sourceID: sourceID)
            return OpenedFile(id: record.id, name: name, invoice: parsed[index], signature: base.signature,
                              rawXML: base.rawXML, pdf: base.pdf, paid: record.paid, saved: record)
        }
    }

    private final class XMLRoot: NSObject, XMLParserDelegate {
        private var name: String?
        var recognized: Bool {
            ["FatturaElettronica", "CrossIndustryInvoice", "Invoice", "CreditNote"].contains(name ?? "")
        }
        func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                    qualifiedName: String?, attributes: [String: String] = [:]) {
            if name == nil { name = elementName.split(separator: ":").last.map(String.init) }
        }
    }

    private static func original(_ data: Data) -> String {
        if data.starts(with: [0xff, 0xfe]) || data.starts(with: [0xfe, 0xff]) {
            return String(data: data, encoding: .utf16) ?? data.base64EncodedString()
        }
        if let text = String(data: data, encoding: .utf8), !text.contains("\0") { return text }
        if !data.contains(0), let text = String(data: data, encoding: .isoLatin1) { return text }
        return data.base64EncodedString(options: .lineLength76Characters)
    }

    private static func embeddedInvoice(_ pdf: PDFDocument) -> Data? {
        guard let ref = pdf.documentRef, let root = ref.catalog else { return nil }
        func dictionary(_ parent: CGPDFDictionaryRef, _ key: String) -> CGPDFDictionaryRef? {
            var result: CGPDFDictionaryRef?
            return CGPDFDictionaryGetDictionary(parent, key, &result) ? result : nil
        }
        func array(_ parent: CGPDFDictionaryRef, _ key: String) -> CGPDFArrayRef? {
            var result: CGPDFArrayRef?
            return CGPDFDictionaryGetArray(parent, key, &result) ? result : nil
        }
        func scan(_ entries: CGPDFArrayRef, pairs: Bool) -> Data? {
            for index in stride(from: pairs ? 1 : 0, to: min(CGPDFArrayGetCount(entries), 128), by: pairs ? 2 : 1) {
                var spec: CGPDFDictionaryRef?
                guard CGPDFArrayGetDictionary(entries, index, &spec), let spec,
                      let embedded = dictionary(spec, "EF") else { continue }
                var stream: CGPDFStreamRef?
                var format = CGPDFDataFormat.raw
                guard CGPDFDictionaryGetStream(embedded, "F", &stream) || CGPDFDictionaryGetStream(embedded, "UF", &stream),
                      let stream, let bytes = CGPDFStreamCopyData(stream, &format), format == .raw else { continue }
                let data = bytes as Data
                if data.count <= InputFile.fileLimit, InvoiceParser.parse(data) != nil { return data }
            }
            return nil
        }
        if let af = array(root, "AF"), let data = scan(af, pairs: false) { return data }
        if let names = dictionary(root, "Names"), let embedded = dictionary(names, "EmbeddedFiles"),
           let files = array(embedded, "Names") { return scan(files, pairs: true) }
        return nil
    }
}
