// Adapted from mac-host/Sources/GamePadHost/Crypto/CryptoEngine.swift (same
// repository, MIT). The P-256 primitives come from the vendored CBearSSL C
// sources under Crypto/CBearSSL, exposed through the bridging header instead
// of a SwiftPM module. Keep constants and the SPAKE2 schedule in sync with
// the Mac host and the Android client.
import CryptoKit
import Foundation
import Security

public enum CryptoDirection: UInt8 {
    case phoneToMac = 0x01
    case macToPhone = 0x02
}

public enum CryptoError: Error {
    case invalidKeyLength
    case invalidNonceLength
    case authenticationFailed
    case spake2Failed
}

public struct Spake2HostOutput: Sendable {
    public let pB: Data
    public let ke: Data
    public let expectedClientMac: Data
    public let hostMac: Data
}

public enum CryptoEngine {
    public static let spake2IdClient = Data("gamepad-client-v2".utf8)
    public static let spake2IdHost = Data("gamepad-host-v2".utf8)
    public static let spake2Aad = Data("gamepad-v2".utf8)

    public static let releaseVerifyingKeyBytes: [UInt8] = [
        0xc6, 0xaa, 0x41, 0xcc, 0x6a, 0x77, 0x37, 0x22, 0xf9, 0xff, 0x19, 0xfb, 0x5c, 0xdd, 0x4a, 0xa9,
        0xf1, 0x02, 0x4f, 0x27, 0xbd, 0x8e, 0xd8, 0x88, 0x91, 0x10, 0x24, 0x65, 0x6a, 0x8e, 0x32, 0x07
    ]

    // RFC 9382 Section 4 P-256 constants M, -M, N, -N (65-byte uncompressed SEC1)
    private static let p256M: [UInt8] = [
        0x04, 0x88, 0x6e, 0x2f, 0x97, 0xac, 0xe4, 0x6e, 0x55, 0xba, 0x9d, 0xd7, 0x24, 0x25, 0x79, 0xf2,
        0x99, 0x3b, 0x64, 0xe1, 0x6e, 0xf3, 0xdc, 0xab, 0x95, 0xaf, 0xd4, 0x97, 0x33, 0x3d, 0x8f, 0xa1,
        0x2f, 0x5f, 0xf3, 0x55, 0x16, 0x3e, 0x43, 0xce, 0x22, 0x4e, 0x0b, 0x0e, 0x65, 0xff, 0x02, 0xac,
        0x8e, 0x5c, 0x7b, 0xe0, 0x94, 0x19, 0xc7, 0x85, 0xe0, 0xca, 0x54, 0x7d, 0x55, 0xa1, 0x2e, 0x2d,
        0x20
    ]

    private static let p256NegM: [UInt8] = [
        0x04, 0x88, 0x6e, 0x2f, 0x97, 0xac, 0xe4, 0x6e, 0x55, 0xba, 0x9d, 0xd7, 0x24, 0x25, 0x79, 0xf2,
        0x99, 0x3b, 0x64, 0xe1, 0x6e, 0xf3, 0xdc, 0xab, 0x95, 0xaf, 0xd4, 0x97, 0x33, 0x3d, 0x8f, 0xa1,
        0x2f, 0xa0, 0x0c, 0xaa, 0xe8, 0xc1, 0xbc, 0x31, 0xde, 0xb1, 0xf4, 0xf1, 0x9a, 0x00, 0xfd, 0x53,
        0x71, 0xa3, 0x84, 0x1f, 0x6c, 0xe6, 0x38, 0x7a, 0x1f, 0x35, 0xab, 0x82, 0xaa, 0x5e, 0xd1, 0xd2,
        0xdf
    ]

    private static let p256N: [UInt8] = [
        0x04, 0xd8, 0xbb, 0xd6, 0xc6, 0x39, 0xc6, 0x29, 0x37, 0xb0, 0x4d, 0x99, 0x7f, 0x38, 0xc3, 0x77,
        0x07, 0x19, 0xc6, 0x29, 0xd7, 0x01, 0x4d, 0x49, 0xa2, 0x4b, 0x4f, 0x98, 0xba, 0xa1, 0x29, 0x2b,
        0x49, 0x07, 0xd6, 0x0a, 0xa6, 0xbf, 0xad, 0xe4, 0x50, 0x08, 0xa6, 0x36, 0x33, 0x7f, 0x51, 0x68,
        0xc6, 0x4d, 0x9b, 0xd3, 0x60, 0x34, 0x80, 0x8c, 0xd5, 0x64, 0x49, 0x0b, 0x1e, 0x65, 0x6e, 0xdb,
        0xe7
    ]

    private static let p256NegN: [UInt8] = [
        0x04, 0xd8, 0xbb, 0xd6, 0xc6, 0x39, 0xc6, 0x29, 0x37, 0xb0, 0x4d, 0x99, 0x7f, 0x38, 0xc3, 0x77,
        0x07, 0x19, 0xc6, 0x29, 0xd7, 0x01, 0x4d, 0x49, 0xa2, 0x4b, 0x4f, 0x98, 0xba, 0xa1, 0x29, 0x2b,
        0x49, 0xf8, 0x29, 0xf5, 0x58, 0x40, 0x52, 0x1b, 0xb0, 0xf7, 0x59, 0xc9, 0xcc, 0x80, 0xae, 0x97,
        0x39, 0xb2, 0x64, 0x2c, 0xa0, 0xcb, 0x7f, 0x73, 0x2a, 0x9b, 0xb6, 0xf4, 0xe1, 0x9a, 0x91, 0x24,
        0x18
    ]

    public static func randomBytes(_ count: Int) -> Data {
        var bytes = [UInt8](repeating: 0, count: count)
        let rc = SecRandomCopyBytes(kSecRandomDefault, count, &bytes)
        precondition(rc == errSecSuccess, "SecRandomCopyBytes failed")
        return Data(bytes)
    }

    public static func constantTimeEqual(_ a: Data, _ b: Data) -> Bool {
        guard a.count == b.count, !a.isEmpty else { return false }
        return a.withUnsafeBytes { aPtr in
            b.withUnsafeBytes { bPtr in
                gamepad_ct_eq(
                    aPtr.bindMemory(to: UInt8.self).baseAddress,
                    bPtr.bindMemory(to: UInt8.self).baseAddress,
                    a.count
                ) == 1
            }
        }
    }

    public static func reduce64ModN(_ wide64: Data) -> Data {
        precondition(wide64.count == 64)
        var out = [UInt8](repeating: 0, count: 32)
        wide64.withUnsafeBytes { inPtr in
            gamepad_p256_reduce64(inPtr.bindMemory(to: UInt8.self).baseAddress!, &out)
        }
        return Data(out)
    }

    public static func deriveSpake2W(secret: Data, authMode: UInt8) -> Data {
        let ikm = SymmetricKey(data: secret)
        let wide = HKDF<SHA256>.deriveKey(
            inputKeyMaterial: ikm,
            salt: Data("gamepad-v2-spake2-w".utf8),
            info: Data([authMode]),
            outputByteCount: 64
        )
        let wideData = wide.withUnsafeBytes { Data($0) }
        return reduce64ModN(wideData)
    }

    public static func randomP256Scalar() -> Data {
        // Uniform scalar in [1, n-1] via HKDF/64-byte modular reduction of 64 CSPRNG bytes.
        while true {
            let s = reduce64ModN(randomBytes(64))
            if !s.allSatisfy({ $0 == 0 }) { return s }
        }
    }

    /// Server (Party B) step in RFC 9382 SPAKE2 P-256.
    public static func spake2HostRespond(
        w: Data,
        pA: Data,
        yOverride: Data? = nil,
        identityA: Data = spake2IdClient,
        identityB: Data = spake2IdHost,
        aad: Data = spake2Aad
    ) throws -> Spake2HostOutput {
        guard w.count == 32, pA.count == 65, pA.first == 0x04 else {
            throw CryptoError.spake2Failed
        }
        let y = yOverride ?? randomP256Scalar()
        guard y.count == 32 else { throw CryptoError.spake2Failed }

        // pB = w*N + y*G
        var pb = p256N
        let okPb = w.withUnsafeBytes { wPtr in
            y.withUnsafeBytes { yPtr in
                gamepad_p256_muladd(
                    &pb,
                    nil,
                    wPtr.bindMemory(to: UInt8.self).baseAddress!,
                    yPtr.bindMemory(to: UInt8.self).baseAddress!
                )
            }
        }
        guard okPb == 1 else { throw CryptoError.spake2Failed }

        // T = 1*pA + w*(-M)
        var tPoint = [UInt8](pA)
        var oneScalar = [UInt8](repeating: 0, count: 32)
        oneScalar[31] = 1
        let okSub = w.withUnsafeBytes { wPtr in
            p256NegM.withUnsafeBufferPointer { negMPtr in
                gamepad_p256_muladd(
                    &tPoint,
                    negMPtr.baseAddress!,
                    &oneScalar,
                    wPtr.bindMemory(to: UInt8.self).baseAddress!
                )
            }
        }
        guard okSub == 1 else { throw CryptoError.spake2Failed }

        // K = y * T
        let okK = y.withUnsafeBytes { yPtr in
            gamepad_p256_mul(&tPoint, yPtr.bindMemory(to: UInt8.self).baseAddress!)
        }
        guard okK == 1 else { throw CryptoError.spake2Failed }

        let schedule = deriveSpake2Schedule(
            identityA: identityA,
            identityB: identityB,
            pA: pA,
            pB: Data(pb),
            k: Data(tPoint),
            w: w,
            aad: aad
        )
        return Spake2HostOutput(
            pB: Data(pb),
            ke: schedule.ke,
            expectedClientMac: schedule.cA,
            hostMac: schedule.cB
        )
    }

    public static func spake2ClientCompute(
        w: Data,
        x: Data,
        pA: Data,
        pB: Data,
        identityA: Data = spake2IdClient,
        identityB: Data = spake2IdHost,
        aad: Data = spake2Aad
    ) throws -> (ke: Data, cA: Data, expectedCB: Data) {
        guard w.count == 32, x.count == 32, pA.count == 65, pB.count == 65,
              pA.first == 0x04, pB.first == 0x04 else {
            throw CryptoError.spake2Failed
        }
        // T = 1*pB + w*(-N)
        var tPoint = [UInt8](pB)
        var oneScalar = [UInt8](repeating: 0, count: 32)
        oneScalar[31] = 1
        let okSub = w.withUnsafeBytes { wPtr in
            p256NegN.withUnsafeBufferPointer { negNPtr in
                gamepad_p256_muladd(
                    &tPoint,
                    negNPtr.baseAddress!,
                    &oneScalar,
                    wPtr.bindMemory(to: UInt8.self).baseAddress!
                )
            }
        }
        guard okSub == 1 else { throw CryptoError.spake2Failed }

        // K = x * T
        let okK = x.withUnsafeBytes { xPtr in
            gamepad_p256_mul(&tPoint, xPtr.bindMemory(to: UInt8.self).baseAddress!)
        }
        guard okK == 1 else { throw CryptoError.spake2Failed }

        let s = deriveSpake2Schedule(
            identityA: identityA,
            identityB: identityB,
            pA: pA,
            pB: pB,
            k: Data(tPoint),
            w: w,
            aad: aad
        )
        return (s.ke, s.cA, s.cB)
    }

    public static func spake2ClientStart(w: Data, xOverride: Data? = nil) throws -> (x: Data, pA: Data) {
        let x = xOverride ?? randomP256Scalar()
        guard w.count == 32, x.count == 32 else { throw CryptoError.spake2Failed }
        var pa = p256M
        let ok = w.withUnsafeBytes { wPtr in
            x.withUnsafeBytes { xPtr in
                gamepad_p256_muladd(
                    &pa,
                    nil,
                    wPtr.bindMemory(to: UInt8.self).baseAddress!,
                    xPtr.bindMemory(to: UInt8.self).baseAddress!
                )
            }
        }
        guard ok == 1 else { throw CryptoError.spake2Failed }
        return (x, Data(pa))
    }

    private static func appendLeLv(_ buf: inout Data, _ item: Data) {
        var len = UInt64(item.count).littleEndian
        Swift.withUnsafeBytes(of: &len) { buf.append(contentsOf: $0) }
        buf.append(item)
    }

    private static func deriveSpake2Schedule(
        identityA: Data,
        identityB: Data,
        pA: Data,
        pB: Data,
        k: Data,
        w: Data,
        aad: Data
    ) -> (ke: Data, cA: Data, cB: Data) {
        var tt = Data()
        appendLeLv(&tt, identityA)
        appendLeLv(&tt, identityB)
        appendLeLv(&tt, pA)
        appendLeLv(&tt, pB)
        appendLeLv(&tt, k)
        appendLeLv(&tt, w)

        let hashTT = Data(SHA256.hash(data: tt))
        let ke = Data(hashTT.prefix(16))
        let ka = SymmetricKey(data: Data(hashTT.suffix(16)))

        var info = Data("ConfirmationKeys".utf8)
        info.append(aad)
        let kc = HKDF<SHA256>.deriveKey(
            inputKeyMaterial: ka,
            salt: Data(),
            info: info,
            outputByteCount: 32
        )
        let kcBytes = kc.withUnsafeBytes { Data($0) }
        let kcA = SymmetricKey(data: kcBytes.prefix(16))
        let kcB = SymmetricKey(data: kcBytes.suffix(16))
        let cA = Data(HMAC<SHA256>.authenticationCode(for: tt, using: kcA))
        let cB = Data(HMAC<SHA256>.authenticationCode(for: tt, using: kcB))
        return (ke, cA, cB)
    }

    public static func deriveRootPsk(
        ke: Data,
        clientNonce: Data,
        hostNonce: Data,
        deviceId: Data
    ) -> SymmetricKey {
        var info = Data()
        info.append(clientNonce)
        info.append(hostNonce)
        info.append(deviceId)
        return HKDF<SHA256>.deriveKey(
            inputKeyMaterial: SymmetricKey(data: ke),
            salt: Data("gamepad-v2-root".utf8),
            info: info,
            outputByteCount: 32
        )
    }

    public static func deriveDirectionalKeys(
        rootPsk: SymmetricKey,
        clientNonce: Data,
        hostNonce: Data
    ) -> (kC2H: SymmetricKey, kH2C: SymmetricKey) {
        var salt = Data()
        salt.append(clientNonce)
        salt.append(hostNonce)
        let kC2H = HKDF<SHA256>.deriveKey(
            inputKeyMaterial: rootPsk,
            salt: salt,
            info: Data("gamepad-v2-c2h".utf8),
            outputByteCount: 32
        )
        let kH2C = HKDF<SHA256>.deriveKey(
            inputKeyMaterial: rootPsk,
            salt: salt,
            info: Data("gamepad-v2-h2c".utf8),
            outputByteCount: 32
        )
        return (kC2H, kH2C)
    }

    public static func hmacSha256(key: SymmetricKey, label: String, parts: [Data]) -> Data {
        var msg = Data(label.utf8)
        for p in parts {
            msg.append(p)
        }
        return Data(HMAC<SHA256>.authenticationCode(for: msg, using: key))
    }

    public static func buildNonce(direction: CryptoDirection, sequence: UInt64) throws -> ChaChaPoly.Nonce {
        var bytes = Data(capacity: 12)
        bytes.append(direction.rawValue)
        bytes.append(contentsOf: [0, 0, 0])
        bytes.appendBigEndian(sequence)
        return try ChaChaPoly.Nonce(data: bytes)
    }

    public static func encrypt(
        key: SymmetricKey,
        nonce: ChaChaPoly.Nonce,
        plaintext: Data,
        aad: Data
    ) throws -> Data {
        let sealed = try ChaChaPoly.seal(plaintext, using: key, nonce: nonce, authenticating: aad)
        return sealed.ciphertext + sealed.tag
    }

    public static func decrypt(
        key: SymmetricKey,
        nonce: ChaChaPoly.Nonce,
        ciphertextWithTag: Data,
        aad: Data
    ) throws -> Data {
        guard ciphertextWithTag.count >= 16 else {
            throw CryptoError.authenticationFailed
        }
        let ct = ciphertextWithTag.prefix(ciphertextWithTag.count - 16)
        let tag = ciphertextWithTag.suffix(16)
        let box = try ChaChaPoly.SealedBox(nonce: nonce, ciphertext: ct, tag: tag)
        return try ChaChaPoly.open(box, using: key, authenticating: aad)
    }


    public static func hmacSha256(key: Data, parts: [Data]) -> Data {
        var msg = Data()
        for part in parts { msg.append(part) }
        return Data(HMAC<SHA256>.authenticationCode(for: msg, using: SymmetricKey(data: key)))
    }

    public static func deriveRootPskData(
        ke: Data,
        clientNonce: Data,
        hostNonce: Data,
        deviceId: Data
    ) -> Data {
        deriveRootPsk(ke: ke, clientNonce: clientNonce, hostNonce: hostNonce, deviceId: deviceId)
            .withUnsafeBytes { Data($0) }
    }

    public static func directionalKeyData(
        rootPsk: Data,
        clientNonce: Data,
        hostNonce: Data
    ) -> (c2h: Data, h2c: Data) {
        let keys = deriveDirectionalKeys(
            rootPsk: SymmetricKey(data: rootPsk),
            clientNonce: clientNonce,
            hostNonce: hostNonce
        )
        return (
            keys.kC2H.withUnsafeBytes { Data($0) },
            keys.kH2C.withUnsafeBytes { Data($0) }
        )
    }

    public static func verifyReleaseEd25519(payload: Data, signature: Data) -> Bool {
        guard signature.count == 64,
              let key = try? Curve25519.Signing.PublicKey(rawRepresentation: releaseVerifyingKeyBytes) else {
            return false
        }
        return key.isValidSignature(signature, for: payload)
    }
}
