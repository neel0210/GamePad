import CryptoKit
import Foundation

public enum CryptoDirection: UInt8 {
    case phoneToMac = 0x01
    case macToPhone = 0x02
}

public enum CryptoError: Error {
    case invalidKeyLength
    case invalidNonceLength
    case authenticationFailed
}

public enum CryptoEngine {
    public static func generateX25519KeyPair() -> Curve25519.KeyAgreement.PrivateKey {
        Curve25519.KeyAgreement.PrivateKey()
    }

    public static func computeSharedSecret(
        privateKey: Curve25519.KeyAgreement.PrivateKey,
        peerPublicKeyData: Data
    ) throws -> SharedSecret {
        let peerPub = try Curve25519.KeyAgreement.PublicKey(rawRepresentation: peerPublicKeyData)
        return try privateKey.sharedSecretFromKeyAgreement(with: peerPub)
    }

    public static func deriveSessionKey(
        sharedSecret: SharedSecret,
        salt: Data,
        pin: String
    ) -> SymmetricKey {
        let info = Data("pokepad-v1-session:\(pin)".utf8)
        return sharedSecret.hkdfDerivedSymmetricKey(
            using: SHA256.self,
            salt: salt,
            sharedInfo: info,
            outputByteCount: 32
        )
    }

    public static func computePairingProof(
        sessionKey: SymmetricKey,
        roleLabel: String,
        clientPub: Data,
        hostPub: Data
    ) -> Data {
        var msg = Data(roleLabel.utf8)
        msg.append(clientPub)
        msg.append(hostPub)
        let code = HMAC<SHA256>.authenticationCode(for: msg, using: sessionKey)
        return Data(code)
    }

    public static func buildNonce(channel: Channel, direction: CryptoDirection, sequence: UInt64) throws -> ChaChaPoly.Nonce {
        var bytes = Data(capacity: 12)
        bytes.append(channel.rawValue)
        bytes.append(direction.rawValue)
        bytes.append(contentsOf: [0, 0])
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
}
