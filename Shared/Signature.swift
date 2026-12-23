import CryptoKit
import Foundation
import Security

struct SignatureInfo: Equatable {
    enum Status: Equatable { case valid, expired, unverified, invalid }
    var status: Status = .unverified
    var signer = ""
    var issuer = ""
    var validFrom: Date?
    var validUntil: Date?
    var signedAt: Date?

    static func inspect(_ data: Data) -> SignatureInfo {
        inspect(data, at: Date())
    }

    static func inspect(_ data: Data, at now: Date) -> SignatureInfo {
        guard let envelope = try? P7M.envelope(data) else { return SignatureInfo() }
        return CMSReader(envelope: envelope).inspect(at: now)
    }
}

private struct CMSReader {
    typealias Node = P7M.Node
    let envelope: P7M.Envelope
    private var bytes: [UInt8] { envelope.bytes }
    private func children(_ n: Node) throws -> [Node] { try P7M.children(bytes, n) }
    private func value(_ n: Node) -> [UInt8] { Array(bytes[n.range]) }

    func inspect(at now: Date) -> SignatureInfo {
        var info = SignatureInfo()
        do {
            guard let signerSet = envelope.fields.last else { return info }
            let signers = try children(signerSet)
            guard let first = signers.first, first.tag == 0x30 else { return info }
            let fields = try children(first)
            guard fields.count >= 5, fields[0].tag == 0x02 else { return info }
            let attributes = fields[3].tag == 0xA0 ? fields[3] : nil
            let values = try attributes.map { try signedValues($0) } ?? [:]
            if let time = values[5] { info.signedAt = date(time) }
            guard let certSet = envelope.fields.first(where: { $0.tag == 0xA0 }),
                  let cert = try certificate(in: certSet, id: fields[1], info: &info),
                  let content = envelope.content, signers.count == 1,
                  let key = SecCertificateCopyKey(cert) else { return info }

            info.status = try verify(fields, key: key, content: content, attributes: attributes, values: values)
            guard info.status == .valid else { return info }
            guard let start = info.validFrom, let end = info.validUntil, start <= now,
                  start <= end, values[5] == nil || info.signedAt != nil else {
                info.status = .unverified
                return info
            }
            if let time = info.signedAt, time < start || time > end || time > now {
                info.status = .unverified
            } else if now > end {
                info.status = info.signedAt == nil ? .unverified : .expired
            }
        } catch {
            info.status = .unverified
        }
        return info
    }

    private func signedValues(_ attributes: Node) throws -> [UInt8: Node] {
        let prefix: [UInt8] = [0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 1, 9]
        var result: [UInt8: Node] = [:]
        for attribute in try children(attributes) {
            let pair = try children(attribute)
            guard attribute.tag == 0x30, pair.count == 2, pair[0].tag == 0x06, pair[1].tag == 0x31
            else { throw P7M.Failure.notCMS }
            let oid = value(pair[0])
            guard oid.count == prefix.count + 1, oid.starts(with: prefix),
                  let id = oid.last, (3...5).contains(id) else { continue }
            let set = try children(pair[1])
            guard set.count == 1, result[id] == nil else { throw P7M.Failure.notCMS }
            result[id] = set[0]
        }
        return result
    }

    private func algorithmOID(_ algorithm: Node) throws -> [UInt8] {
        guard algorithm.tag == 0x30, let oid = try children(algorithm).first, oid.tag == 0x06
        else { throw P7M.Failure.notCMS }
        return value(oid)
    }

    private func verify(_ fields: [Node], key: SecKey, content: Node, attributes: Node?,
                        values: [UInt8: Node]) throws -> SignatureInfo.Status {
        let index = attributes == nil ? 3 : 4
        let hashOID = try algorithmOID(fields[2])
        let digestSet = try children(envelope.fields[1])
        guard fields.count >= index + 2, fields[index + 1].tag == 0x04,
              try digestSet.contains(where: { try algorithmOID($0) == hashOID }),
              let hash = CMSHash(oid: hashOID),
              let algorithm = hash.algorithm(oid: try algorithmOID(fields[index])),
              SecKeyIsAlgorithmSupported(key, .verify, algorithm) else { return .unverified }

        let payload = Data(try P7M.octets(bytes, content))
        let message: Data
        if let attributes {
            guard let type = values[3], type.tag == 0x06, value(type) == envelope.contentType,
                  let digest = values[4], digest.tag == 0x04 else { return .unverified }
            guard hash.digest(payload) == value(digest) else { return .invalid }
            guard attributes.encoded.upperBound == attributes.range.upperBound else { return .unverified }
            var signed = Data(bytes[attributes.encoded])
            signed[signed.startIndex] = 0x31
            message = signed
        } else {
            let dataOID: [UInt8] = [0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 1, 7, 1]
            guard envelope.contentType == dataOID else { return .unverified }
            message = payload
        }
        let signature = Data(bytes[fields[index + 1].range])
        return SecKeyVerifySignature(key, algorithm, message as CFData, signature as CFData, nil)
            ? .valid : .invalid
    }

    private func certificate(in set: Node, id: Node, info: inout SignatureInfo) throws -> SecCertificate? {
        let identity = id.tag == 0x30 ? try children(id) : []
        for entry in try children(set).prefix(128) where entry.tag == 0x30 {
            guard let tbs = try children(entry).first, tbs.tag == 0x30 else { continue }
            let fields = try children(tbs)
            let base = fields.first?.tag == 0xA0 ? 1 : 0
            guard fields.count >= base + 6, fields[base].tag == 0x02 else { continue }
            let issuer = fields[base + 2]
            if id.tag == 0x80 {
                guard try matchesKeyID(id, fields: fields) else { continue }
            } else {
                guard identity.count == 2, identity[0].tag == 0x30, identity[1].tag == 0x02,
                      value(identity[1]) == value(fields[base]), value(identity[0]) == value(issuer)
                else { continue }
            }
            let encoded = Data(bytes[entry.encoded])
            guard let cert = SecCertificateCreateWithData(nil, encoded as CFData) else { continue }
            info.signer = (SecCertificateCopySubjectSummary(cert) as String?) ?? ""
            info.issuer = try displayName(issuer)
            let validity = try children(fields[base + 3])
            if validity.count == 2 {
                info.validFrom = date(validity[0])
                info.validUntil = date(validity[1])
            }
            return cert
        }
        return nil
    }

    private func matchesKeyID(_ id: Node, fields: [Node]) throws -> Bool {
        guard let extensions = fields.first(where: { $0.tag == 0xA3 }),
              let sequence = try children(extensions).first else { return false }
        for item in try children(sequence) {
            let pair = try children(item)
            guard let oid = pair.first, oid.tag == 0x06, value(oid) == [0x55, 0x1D, 0x0E],
                  let outer = pair.last, outer.tag == 0x04 else { continue }
            let inner = try P7M.node(bytes, outer.range.lowerBound)
            return inner.tag == 0x04 && inner.end == outer.range.upperBound && value(inner) == value(id)
        }
        return false
    }

    private func displayName(_ name: Node) throws -> String {
        var organization = ""
        for rdn in try children(name) {
            for attribute in try children(rdn) {
                let pair = try children(attribute)
                guard pair.count == 2, pair[0].tag == 0x06 else { continue }
                let encoding: String.Encoding = pair[1].tag == 0x1E ? .utf16BigEndian : .utf8
                guard let text = String(bytes: bytes[pair[1].range], encoding: encoding) else { continue }
                if value(pair[0]) == [0x55, 4, 3] { return text }
                if value(pair[0]) == [0x55, 4, 10] { organization = text }
            }
        }
        return organization
    }

    private func date(_ node: Node) -> Date? {
        let raw = bytes[node.range]
        guard (node.tag == 0x17 && raw.count == 13) || (node.tag == 0x18 && raw.count == 15),
              raw.last == 0x5A, raw.dropLast().allSatisfy({ (48...57).contains($0) })
        else { return nil }
        var text = String(decoding: raw, as: UTF8.self)
        if node.tag == 0x17 { text = (raw.first! < 53 ? "20" : "19") + text } // UTCTime: 1950–2049
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyyMMddHHmmss'Z'"
        formatter.isLenient = false
        return formatter.date(from: text)
    }
}

private enum CMSHash: UInt8 {
    case sha256 = 1, sha384 = 2, sha512 = 3

    init?(oid: [UInt8]) {
        let prefix: [UInt8] = [0x60, 0x86, 0x48, 1, 0x65, 3, 4, 2]
        guard oid.count == 9, oid.starts(with: prefix) else { return nil }
        self.init(rawValue: oid[8])
    }

    func digest(_ data: Data) -> [UInt8] {
        switch self {
        case .sha256: return Array(SHA256.hash(data: data))
        case .sha384: return Array(SHA384.hash(data: data))
        case .sha512: return Array(SHA512.hash(data: data))
        }
    }

    func algorithm(oid: [UInt8]) -> SecKeyAlgorithm? {
        let rsa: [UInt8] = [0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 1, 1]
        let ec: [UInt8] = [0x2A, 0x86, 0x48, 0xCE, 0x3D, 4, 3]
        if oid == rsa + [1] || oid == rsa + [rawValue + 10] {
            switch self {
            case .sha256: return .rsaSignatureMessagePKCS1v15SHA256
            case .sha384: return .rsaSignatureMessagePKCS1v15SHA384
            case .sha512: return .rsaSignatureMessagePKCS1v15SHA512
            }
        }
        if oid == ec + [rawValue + 1] {
            switch self {
            case .sha256: return .ecdsaSignatureMessageX962SHA256
            case .sha384: return .ecdsaSignatureMessageX962SHA384
            case .sha512: return .ecdsaSignatureMessageX962SHA512
            }
        }
        return nil
    }
}
