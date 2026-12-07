package com.pokepad.remote.crypto

import com.pokepad.remote.protocol.Channel
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import javax.crypto.AEADBadTagException

class CryptoEngineTest {

    @Test
    fun x25519PairingAndSessionKeyDerivation_matchesBothSides() {
        val phone = CryptoEngine.generateX25519KeyPair()
        val mac = CryptoEngine.generateX25519KeyPair()
        val salt = CryptoEngine.randomBytes(16)
        val pin = "482910"

        val phoneSecret = CryptoEngine.computeSharedSecret(phone.privateKey, mac.publicKey)
        val macSecret = CryptoEngine.computeSharedSecret(mac.privateKey, phone.publicKey)
        assertArrayEquals(phoneSecret, macSecret)

        val phoneKey = CryptoEngine.deriveSessionKey(phoneSecret, salt, pin)
        val macKey = CryptoEngine.deriveSessionKey(macSecret, salt, pin)
        assertArrayEquals(phoneKey, macKey)

        val wrongPinKey = CryptoEngine.deriveSessionKey(phoneSecret, salt, "000000")
        assertFalse(phoneKey.contentEquals(wrongPinKey))

        val proof1 = CryptoEngine.computePairingProof(phoneKey, "client", phone.publicKey, mac.publicKey)
        val proof2 = CryptoEngine.computePairingProof(macKey, "client", phone.publicKey, mac.publicKey)
        assertArrayEquals(proof1, proof2)
    }

    @Test
    fun chacha20Poly1305_encryptDecryptAndRejectTamper() {
        val key = CryptoEngine.randomBytes(32)
        val nonce = CryptoEngine.buildNonce(Channel.INPUT.id, CryptoEngine.DIRECTION_PHONE_TO_MAC, 7L)
        val aad = byteArrayOf(0x50, 0x4B, 0x01, 0x02)
        val plaintext = "PokePad-Input-Payload".toByteArray()

        val sealed = CryptoEngine.encrypt(key, nonce, plaintext, aad)
        val opened = CryptoEngine.decrypt(key, nonce, sealed, aad)
        assertArrayEquals(plaintext, opened)

        // Tamper with AAD
        val badAad = aad.copyOf().apply { this[3] = 0x09 }
        var threw = false
        try {
            CryptoEngine.decrypt(key, nonce, sealed, badAad)
        } catch (_: AEADBadTagException) {
            threw = true
        }
        assertTrue(threw)
    }

    @Test
    fun replayGuard_acceptsOutOfOrderWithinWindowAndRejectsDuplicates() {
        val guard = ReplayGuard(64)
        assertTrue(guard.accept(1))
        assertTrue(guard.accept(3))
        assertTrue(guard.accept(2))
        assertFalse(guard.accept(2)) // duplicate
        assertTrue(guard.accept(100))
        assertFalse(guard.accept(1)) // too old
    }
}
