import Foundation

enum P7M {
    enum Failure: Error, Equatable { case notCMS, noContent }

    struct Node {
        let tag: UInt8
        let constructed: Bool
        let header: Int
        let range: Range<Int>
        let end: Int
        var encoded: Range<Int> { (range.lowerBound - header)..<end }
    }

    struct Envelope {
        let bytes: [UInt8]
        let fields: [Node]
        let contentType: [UInt8]
        let content: Node?
    }

    static func extract(_ input: Data) throws -> Data {
        var result = try payload(envelope(input))
        for _ in 0..<5 {
            guard result.first == 0x30, let inner = try? payload(envelope(result)) else { break }
            result = inner
        }
        return result
    }

    private static func payload(_ envelope: Envelope) throws -> Data {
        guard let content = envelope.content else { throw Failure.noContent }
        let out = try octets(envelope.bytes, content)
        guard !out.isEmpty else { throw Failure.noContent }
        return Data(out)
    }

    static func envelope(_ input: Data) throws -> Envelope {
        var bytes = [UInt8](input)
        if let decoded = base64IfNeeded(bytes) { bytes = decoded }
        let root = try node(bytes, 0)
        guard root.tag == 0x30, root.end == bytes.count else { throw Failure.notCMS }
        let kids = try children(bytes, root)
        let signedDataOID: [UInt8] = [0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 1, 7, 2]
        guard kids.count == 2, kids[0].tag == 0x06, bytes[kids[0].range].elementsEqual(signedDataOID),
              kids[1].tag == 0xA0 else { throw Failure.notCMS }
        let wrapped = try children(bytes, kids[1])
        guard wrapped.count == 1, let sd = wrapped.first, sd.tag == 0x30 else { throw Failure.notCMS }
        let sdKids = try children(bytes, sd)
        guard sdKids.count >= 4, sdKids[0].tag == 0x02, sdKids[1].tag == 0x31,
              sdKids[2].tag == 0x30, sdKids.last?.tag == 0x31 else { throw Failure.notCMS }
        let encap = try children(bytes, sdKids[2])
        guard (1...2).contains(encap.count), encap[0].tag == 0x06 else { throw Failure.notCMS }
        var content: Node?
        if encap.count == 2 {
            guard encap[1].tag == 0xA0 else { throw Failure.notCMS }
            let wrappedContent = try children(bytes, encap[1])
            guard wrappedContent.count == 1 else { throw Failure.notCMS }
            content = wrappedContent[0]
        }
        return Envelope(bytes: bytes, fields: sdKids, contentType: Array(bytes[encap[0].range]), content: content)
    }

    static func node(_ b: [UInt8], _ at: Int) throws -> Node {
        try node(b, at, depth: 0)
    }

    private static func node(_ b: [UInt8], _ at: Int, depth: Int) throws -> Node {
        guard depth < 32, at >= 0, at < b.count - 1 else { throw Failure.notCMS }
        let tag = b[at]
        var i = at + 1
        let first = b[i]; i += 1
        if first == 0x80 {
            guard tag & 0x20 != 0 else { throw Failure.notCMS }
            let start = i
            var p = i
            while true {
                guard p + 1 < b.count else { throw Failure.notCMS }
                if b[p] == 0 && b[p + 1] == 0 { break }
                p = try node(b, p, depth: depth + 1).end
            }
            return Node(tag: tag, constructed: tag & 0x20 != 0, header: start - at, range: start..<p, end: p + 2)
        }
        var len = Int(first)
        if first & 0x80 != 0 {
            let n = Int(first & 0x7F)
            guard n <= 4, i + n <= b.count else { throw Failure.notCMS }
            len = 0
            for _ in 0..<n { len = len << 8 | Int(b[i]); i += 1 }
        }
        guard i + len <= b.count else { throw Failure.notCMS }
        return Node(tag: tag, constructed: tag & 0x20 != 0, header: i - at, range: i..<(i + len), end: i + len)
    }

    static func children(_ b: [UInt8], _ n: Node) throws -> [Node] {
        guard n.constructed, n.range.upperBound <= b.count else { throw Failure.notCMS }
        var out: [Node] = []
        var p = n.range.lowerBound
        while p < n.range.upperBound {
            let c = try node(b, p)
            guard c.end <= n.range.upperBound, out.count < 65_536 else { throw Failure.notCMS }
            out.append(c); p = c.end
        }
        return out
    }

    static func octets(_ b: [UInt8], _ n: Node) throws -> [UInt8] {
        var result: [UInt8] = []
        func append(_ part: Node, depth: Int) throws {
            guard depth < 32, part.range.lowerBound >= 0, part.range.upperBound <= b.count else {
                throw Failure.notCMS
            }
            switch part.tag {
            case 0x04: result.append(contentsOf: b[part.range])
            case 0x24:
                for child in try children(b, part) { try append(child, depth: depth + 1) }
            default: throw Failure.notCMS
            }
        }
        try append(n, depth: 0)
        return result
    }

    static func base64IfNeeded(_ b: [UInt8]) -> [UInt8]? {
        guard b.first != 0x30, let s = String(bytes: b, encoding: .ascii) else { return nil }
        let body = s.components(separatedBy: .newlines).filter { !$0.hasPrefix("-----") }.joined()
        return Data(base64Encoded: body, options: .ignoreUnknownCharacters).map { [UInt8]($0) }
    }
}
