import CryptoKit
import XCTest
@testable import PokePadHost

final class CryptoEngineTests: XCTestCase {
    func testX25519PairingAndChaChaPolyRoundTrip() throws {
        let phone = CryptoEngine.generateX25519KeyPair()
        let mac = CryptoEngine.generateX25519KeyPair()
        let salt = Data((0..<16).map { UInt8($0) })
        let pin = "123456"

        let s1 = try CryptoEngine.computeSharedSecret(privateKey: phone, peerPublicKeyData: mac.publicKey.rawRepresentation)
        let s2 = try CryptoEngine.computeSharedSecret(privateKey: mac, peerPublicKeyData: phone.publicKey.rawRepresentation)

        let k1 = CryptoEngine.deriveSessionKey(sharedSecret: s1, salt: salt, pin: pin)
        let k2 = CryptoEngine.deriveSessionKey(sharedSecret: s2, salt: salt, pin: pin)

        let nonce = try CryptoEngine.buildNonce(channel: .input, direction: .phoneToMac, sequence: 1)
        let aad = Data([0x50, 0x4B, 0x01, 0x02])
        let pt = Data("hello-pokepad".utf8)

        let sealed = try CryptoEngine.encrypt(key: k1, nonce: nonce, plaintext: pt, aad: aad)
        let opened = try CryptoEngine.decrypt(key: k2, nonce: nonce, ciphertextWithTag: sealed, aad: aad)
        XCTAssertEqual(opened, pt)
    }
}
