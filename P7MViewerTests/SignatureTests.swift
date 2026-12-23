import XCTest

final class SignatureTests: XCTestCase {
    private let ec = """
        MIICeAYJKoZIhvcNAQcCoIICaTCCAmUCAQExDzANBglghkgBZQMEAgEFADAtBgkqhkiG9w0BBwGgIAQePElu
        dm9pY2U+PElEPjQyPC9JRD48L0ludm9pY2U+oIIBJTCCASEwgcigAwIBAgICBAAwCgYIKoZIzj0EAwIwGTEX
        MBUGA1UEAwwOVmlld2VyIEZpeHR1cmUwIBcNMjAwMTAxMDAwMDAwWhgPMjA1NTAxMDEwMDAwMDBaMBkxFzAV
        BgNVBAMMDlZpZXdlciBGaXh0dXJlMFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAEEFUhzxnW2tfMPJpQ+/JS
        Oqj209yGgMdXSIf20f/4E2dc9Xw13Ohm0UaHn4tCLM3q/pjJDDd/bcmmaH1O/y548zAKBggqhkjOPQQDAgNI
        ADBFAiEA+R0KHxOe538qR8rIc9CEPokyDsyepGxb/sAmLZhiNeQCIDOecXcYGsBNTfMH177J0bx9wPci0RV2
        qGAlucL0vKVQMYH2MIHzAgEBMB8wGTEXMBUGA1UEAwwOVmlld2VyIEZpeHR1cmUCAgQAMA0GCWCGSAFlAwQC
        AQUAoGkwGAYJKoZIhvcNAQkDMQsGCSqGSIb3DQEHATAcBgkqhkiG9w0BCQUxDxcNMjYxMjIwMTMxOTU4WjAv
        BgkqhkiG9w0BCQQxIgQgJT/4z5ULp8i9ppR3Y/K3BfN3yBwgqQ5NfmG4JzslEEIwCgYIKoZIzj0EAwIERzBF
        AiEA7ZXHlq3lXs/trlwHZCzokKTrfaxsucYExu7Zb2Do4u4CIDug/l1UNjcJcZHkhv81/XEOPeUqudQ7RyOX
        SwgDKl2P
        """
    private let rsa = """
        MIIEWgYJKoZIhvcNAQcCoIIESzCCBEcCAQExDzANBglghkgBZQMEAgEFADAtBgkqhkiG9w0BBwGgIAQePElu
        dm9pY2U+PElEPjQyPC9JRD48L0ludm9pY2U+oIICsjCCAq4wggGWoAMCAQICAgQAMA0GCSqGSIb3DQEBCwUA
        MBkxFzAVBgNVBAMMDlZpZXdlciBGaXh0dXJlMCAXDTIwMDEwMTAwMDAwMFoYDzIwNTUwMTAxMDAwMDAwWjAZ
        MRcwFQYDVQQDDA5WaWV3ZXIgRml4dHVyZTCCASIwDQYJKoZIhvcNAQEBBQADggEPADCCAQoCggEBANP+M1LC
        hwFZJ7JoBRapmu8+9/6dO5GEXendN+MXDyVZph/sdDzoja5jsA0EiDUVyhrI3XVbF4PuBhH7dW8ZfzYxk2+e
        OtVaY2ibUKHNe9dG+SX1mDzwPn7tcS1EceCAfO2m1RO9/j+mXGkv+VTJOFd63V7fuv8vG70ZLAEhRYVEnPJv
        ck4Wfk6zijO0SIRTaD73DrmaQcZBu6c1vXTztitafu7DFi3VRJWJ9x6gyUcF2IfGQtGsPI4Eig4S+QKOpy1q
        8RsO/PNWxcJKb+EqCO1RQVMRxP+/sPxM9StWZ/kv1BOUQ+PCfQFNMDzvc/cTDckqLyjvxXfWzO0Lu4915ikC
        AwEAATANBgkqhkiG9w0BAQsFAAOCAQEAWLStrhWzhaq7a4IgUx2KHittayDcCV7oRtmgvK2CjNIZG2IoE8XK
        oa2ksFAYz6bQjrW8CUWCL5s/yzfPNmFWxrWtOqFKmV0dlP9rEShgnePP6CjAeAPfN0FBRXlcXcq633BHqJeP
        r7Y+geEu+F9Hm4Y9JX1+//iNm9NhexkhLyG9yzevJkRr0dGT8WvX/NTlFDk9U6+dGi1nfyNbAVgswIZI/yJT
        IHJGj1TmtoMKWYdHkIOhqEA5+n6tJcY2WrSfQR4N3PGtHJ48VaaYGfXDJeFKWBEzS+Nq8WNL+szOl0eWh5Ir
        rL6WSrSUox3PQY+Z/64MBkYyu3tPU5BxVWpmnDGCAUowggFGAgEBMB8wGTEXMBUGA1UEAwwOVmlld2VyIEZp
        eHR1cmUCAgQAMA0GCWCGSAFlAwQCAQUAMA0GCSqGSIb3DQEBAQUABIIBAKpGrzC+8WSpxBQd0olyTmlsLSyF
        DgrLHikMOguj9IDVxVSEv0gXw+0metwQ2DApLeeXao3sisMrwJUXJgROSA3K9G39tm3xSc3hkny39LUD7W/9
        MG8stA56XC/3dsm9yt1WzLe8aiq5cfadmPzAdWNXbOiysq3QqiNqj0YAvE0fdffHchQ+nAyXnfGLk6uBfTWr
        029rNUtxJhdzBHKvuHU1mOA7eXYOdCIzmokG25HFL6Wm/rzy4/3S6e2KCK0XaNOFoEzhMUSjEcRyrAay9ThI
        gz6mbwJJpH2tBQe6NFtzyVtR+/Q8Q07BqDFyEBQj8/uzdT7SjdiwBiv7zBQb3CU=
        """
    private let payload = Data("<Invoice><ID>42</ID></Invoice>".utf8)
    private let inDate = Date(timeIntervalSince1970: 2_000_000_000)
    private let afterExpiry = Date(timeIntervalSince1970: 4_000_000_000)

    private func fixture(_ text: String) throws -> Data {
        try XCTUnwrap(Data(base64Encoded: text, options: .ignoreUnknownCharacters))
    }

    func testSignedAttributesAndCertificateLifetime() throws {
        let data = try fixture(ec)
        XCTAssertEqual(try P7M.extract(data), payload)
        let info = SignatureInfo.inspect(data, at: inDate)
        XCTAssertEqual(info.signer, "Viewer Fixture")
        XCTAssertEqual(info.issuer, "Viewer Fixture")
        XCTAssertEqual(info.validFrom, Date(timeIntervalSince1970: 1_577_836_800))
        XCTAssertEqual(info.validUntil, Date(timeIntervalSince1970: 2_682_374_400))
        XCTAssertNotNil(info.signedAt)
        XCTAssertEqual(info.status, .valid)
        XCTAssertEqual(SignatureInfo.inspect(data, at: afterExpiry).status, .expired)
    }

    func testDirectSignatureAndPEM() throws {
        let data = Data("-----BEGIN PKCS7-----\n\(rsa)\n-----END PKCS7-----".utf8)
        XCTAssertEqual(try P7M.extract(data), payload)
        XCTAssertEqual(SignatureInfo.inspect(data, at: inDate).status, .valid)
        XCTAssertNil(SignatureInfo.inspect(data).signedAt)
        XCTAssertEqual(SignatureInfo.inspect(data, at: afterExpiry).status, .unverified)
    }

    func testChangedContentAndChangedSignatureRemainReadable() throws {
        for text in [ec, rsa] {
            var data = try fixture(text)
            let hit = try XCTUnwrap(data.range(of: Data("42</ID>".utf8)))
            data[hit.lowerBound] = 0x35
            XCTAssertEqual(SignatureInfo.inspect(data, at: inDate).status, .invalid)
            XCTAssertEqual(try P7M.extract(data), Data("<Invoice><ID>52</ID></Invoice>".utf8))
            data = try fixture(text)
            data[data.count - 1] ^= 1
            XCTAssertEqual(SignatureInfo.inspect(data, at: inDate).status, .invalid)
            XCTAssertEqual(try P7M.extract(data), payload)
        }
    }

    private func rewrap(_ data: Data, content: [UInt8]) throws -> Data {
        let envelope = try P7M.envelope(data)
        let bytes = envelope.bytes
        let fields = envelope.fields
        func indefinite(_ tag: UInt8, _ value: [UInt8]) -> [UInt8] {
            [tag, 0x80] + value + [0, 0]
        }
        let signedOID: [UInt8] = [6, 9, 42, 134, 72, 134, 247, 13, 1, 7, 2]
        let payloadOID = [6, UInt8(envelope.contentType.count)] + envelope.contentType
        let encap = indefinite(0x30, payloadOID + content)
        var encoded = Array(bytes[fields[0].encoded]) + Array(bytes[fields[1].encoded])
        encoded += encap
        for field in fields.dropFirst(3) { encoded += bytes[field.encoded] }
        return Data(indefinite(0x30, signedOID + indefinite(0xA0, indefinite(0x30, encoded))))
    }

    func testChunkedOctetsAndDetachedSignature() throws {
        let data = try fixture(ec)
        var content: [UInt8] = [0xA0, 0x80, 0x24, 0x80, 4, 4]
        content += payload.prefix(4)
        content += [4, UInt8(payload.count - 4)]
        content += payload.dropFirst(4)
        content += [0, 0, 0, 0]
        let chunked = try rewrap(data, content: content)
        XCTAssertEqual(try P7M.extract(chunked), payload)
        XCTAssertEqual(SignatureInfo.inspect(chunked, at: inDate).status, .valid)

        let detached = try rewrap(data, content: [])
        XCTAssertThrowsError(try P7M.extract(detached)) { error in
            XCTAssertEqual(error as? P7M.Failure, .noContent)
        }
        let info = SignatureInfo.inspect(detached, at: inDate)
        XCTAssertEqual(info.status, .unverified)
        XCTAssertEqual(info.signer, "Viewer Fixture")
        XCTAssertNotNil(info.signedAt)
    }

    func testRejectsWrongOIDBoundariesAndExcessiveNesting() throws {
        var data = try fixture(ec)
        let oid = try XCTUnwrap(data.range(of: Data([6, 9, 42, 134, 72, 134, 247, 13, 1, 7, 2])))
        data[oid.upperBound - 1] = 1
        XCTAssertThrowsError(try P7M.extract(data))
        XCTAssertEqual(SignatureInfo.inspect(data).status, .unverified)
        let bad: [UInt8] = [0x30, 2, 4, 1, 0]
        let parent = try P7M.node(bad, 0)
        XCTAssertThrowsError(try P7M.children(bad, parent))
        let deep: [UInt8] = Array(repeating: [UInt8(0x30), UInt8(0x80)], count: 40).flatMap { $0 }
        let padded: [UInt8] = deep + [UInt8](repeating: 0, count: 80)
        XCTAssertThrowsError(try P7M.node(padded, 0))
    }
}
