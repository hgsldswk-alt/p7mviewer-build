import Foundation

enum PEC {
    static func attachments(_ data: Data) -> [InvoiceAttachment] {
        var files: [InvoiceAttachment] = []
        var budget = 512
        func read(_ part: Data, depth: Int) {
            guard depth <= 8, budget > 0 else { return }
            budget -= 1
            guard let (headers, body) = split(part) else { return }
            let type = headers["content-type"] ?? ""
            let mime = type.components(separatedBy: ";")[0].trimmingCharacters(in: .whitespaces).lowercased()
            let disposition = headers["content-disposition"] ?? ""
            if mime.hasPrefix("multipart/") {
                guard let boundary = parameter("boundary", in: type), (1...200).contains(boundary.utf8.count) else { return }
                children(body, boundary: boundary) { child in
                    read(child, depth: depth + 1)
                    return budget > 0
                }
                return
            }
            let filename = parameter("filename", in: disposition) ?? parameter("name", in: type) ?? ""
            let name = decodeName(filename)
            let lower = name.lowercased()
            guard lower != "daticert.xml", lower != "smime.p7s" else { return }
            let nested = mime == "message/rfc822" || lower.hasSuffix(".eml")
            let ext = (lower as NSString).pathExtension
            let inferred: String?
            switch mime {
            case "application/xml", "text/xml": inferred = "xml"
            case "application/pdf": inferred = "pdf"
            case "application/pkcs7-mime", "application/x-pkcs7-mime": inferred = "p7m"
            default: inferred = nil
            }
            let recognized = ["xml", "p7m", "p7s", "pdf"].contains(ext)
            guard nested || recognized || inferred != nil else { return }
            let bytes: Data
            switch headers["content-transfer-encoding"]?.lowercased() ?? "" {
            case "base64": bytes = Data(base64Encoded: body, options: .ignoreUnknownCharacters) ?? body
            case "quoted-printable": bytes = quotedPrintable(body)
            default: bytes = body
            }
            if nested {
                read(bytes, depth: depth + 1)
            } else {
                var attachment = InvoiceAttachment(name: name, data: bytes)
                if !recognized, let inferred { attachment.name += "." + inferred }
                files.append(attachment)
            }
        }
        read(data, depth: 0)
        return files
    }

    private static func split(_ data: Data) -> ([String: String], Data)? {
        let prefix = data.prefix(64 * 1024)
        let crlf = prefix.range(of: Data([13, 10, 13, 10]))
        let lf = prefix.range(of: Data([10, 10]))
        guard let gap = [crlf, lf].compactMap({ $0 }).min(by: { $0.lowerBound < $1.lowerBound }) else { return nil }
        let header = String(decoding: data[..<gap.lowerBound], as: UTF8.self)
            .replacingOccurrences(of: "\r\n", with: "\n")
        var fields: [String: String] = [:]
        var last = ""
        for line in header.split(separator: "\n") {
            if line.first == " " || line.first == "\t" {
                fields[last, default: ""] += " " + line.trimmingCharacters(in: .whitespaces)
            } else if let colon = line.firstIndex(of: ":") {
                last = line[..<colon].lowercased()
                fields[last] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            }
        }
        return (fields, data[gap.upperBound...])
    }

    private static func children(_ body: Data, boundary: String, receive: (Data) -> Bool) {
        let marker = Data(("--" + boundary).utf8)
        var start: Int?
        var cursor = body.startIndex
        while cursor < body.endIndex, let range = body.range(of: marker, in: cursor..<body.endIndex) {
            cursor = range.upperBound
            guard range.lowerBound == body.startIndex || body[range.lowerBound - 1] == 10 else { continue }
            let closing = body[cursor...].starts(with: [45, 45])
            if !closing, cursor < body.endIndex, ![9, 10, 13, 32].contains(body[cursor]) { continue }
            if let start, start < range.lowerBound {
                var end = range.lowerBound - 1
                if end > start && body[end - 1] == 13 { end -= 1 }
                if !receive(body[start..<end]) { return }
            }
            guard !closing, let lf = body[cursor...].firstIndex(of: 10) else { return }
            start = lf + 1
            cursor = lf + 1
        }
        if let start, start < body.endIndex { _ = receive(body[start...]) }
    }

    private static func parameter(_ name: String, in header: String) -> String? {
        var fallback: String?
        for item in header.split(separator: ";").dropFirst() {
            guard let equal = item.firstIndex(of: "=") else { continue }
            let key = item[..<equal].trimmingCharacters(in: .whitespaces).lowercased()
            var value = item[item.index(after: equal)...].trimmingCharacters(in: .whitespaces)
            if value.count >= 2 && value.first == "\"" && value.last == "\"" {
                value = String(value.dropFirst().dropLast())
            }
            if key == name + "*" {
                let pieces = value.components(separatedBy: "'")
                let encoded = pieces.count >= 3 ? pieces.dropFirst(2).joined(separator: "'") : value
                return encoded.removingPercentEncoding ?? encoded
            }
            if key == name { fallback = value }
        }
        return fallback
    }

    private static func decodeName(_ name: String) -> String {
        guard name.hasPrefix("=?"), name.hasSuffix("?=") else { return name }
        let fields = name.dropFirst(2).dropLast(2).split(separator: "?", maxSplits: 2)
        guard fields.count == 3 else { return name }
        let bytes: Data?
        switch fields[1].uppercased() {
        case "B": bytes = Data(base64Encoded: String(fields[2]))
        case "Q": bytes = quotedPrintable(Data(fields[2].replacingOccurrences(of: "_", with: " ").utf8))
        default: return name
        }
        guard let bytes else { return name }
        let encoding: String.Encoding = fields[0].lowercased() == "iso-8859-1" ? .isoLatin1 : .utf8
        return String(data: bytes, encoding: encoding) ?? name
    }

    private static func quotedPrintable(_ data: Data) -> Data {
        func nibble(_ c: UInt8) -> UInt8? {
            switch c {
            case 48...57: return c - 48
            case 65...70: return c - 55
            case 97...102: return c - 87
            default: return nil
            }
        }
        var output = Data()
        var i = data.startIndex
        while i < data.endIndex {
            if data[i] == 61, i + 1 < data.endIndex {
                if data[i + 1] == 10 { i += 2; continue }
                if i + 2 < data.endIndex {
                    let a = data[i + 1], b = data[i + 2]
                    if a == 13 && b == 10 { i += 3; continue }
                    if let hi = nibble(a), let lo = nibble(b) {
                        output.append((hi << 4) | lo)
                        i += 3
                        continue
                    }
                }
            }
            output.append(data[i])
            i += 1
        }
        return output
    }
}
