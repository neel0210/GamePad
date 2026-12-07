package com.pokepad.remote.crypto

import org.bouncycastle.crypto.agreement.X25519Agreement
import org.bouncycastle.crypto.digests.SHA256Digest
import org.bouncycastle.crypto.generators.HKDFBytesGenerator
import org.bouncycastle.crypto.macs.HMac
import org.bouncycastle.crypto.modes.ChaCha20Poly1305
import org.bouncycastle.crypto.params.AEADParameters
import org.bouncycastle.crypto.params.HKDFParameters
import org.bouncycastle.crypto.params.KeyParameter
import org.bouncycastle.crypto.params.X25519PrivateKeyParameters
import org.bouncycastle.crypto.params.X25519PublicKeyParameters
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.security.SecureRandom
import javax.crypto.AEADBadTagException

data class X25519KeyPair(
    val privateKey: ByteArray,
    val publicKey: ByteArray
)

object CryptoEngine {
    const val DIRECTION_PHONE_TO_MAC: Byte = 0x01
    const val DIRECTION_MAC_TO_PHONE: Byte = 0x02
    private const val TAG_BITS = 128

    private val secureRandom = SecureRandom()

    fun generateX25519KeyPair(): X25519KeyPair {
        val priv = X25519PrivateKeyParameters(secureRandom)
        val pub = priv.generatePublicKey()
        return X25519KeyPair(priv.encoded, pub.encoded)
    }

    fun computeSharedSecret(privateKeyBytes: ByteArray, peerPublicKeyBytes: ByteArray): ByteArray {
        require(privateKeyBytes.size == 32 && peerPublicKeyBytes.size == 32) {
            "X25519 keys must be 32 bytes"
        }
        val priv = X25519PrivateKeyParameters(privateKeyBytes, 0)
        val pub = X25519PublicKeyParameters(peerPublicKeyBytes, 0)
        val agreement = X25519Agreement()
        agreement.init(priv)
        val secret = ByteArray(agreement.agreementSize)
        agreement.calculateAgreement(pub, secret, 0)
        return secret
    }

    fun deriveSessionKey(sharedSecret: ByteArray, salt: ByteArray, pin: String): ByteArray {
        val info = ("pokepad-v1-session:$pin").toByteArray(Charsets.UTF_8)
        val hkdf = HKDFBytesGenerator(SHA256Digest())
        hkdf.init(HKDFParameters(sharedSecret, salt, info))
        val out = ByteArray(32)
        hkdf.generateBytes(out, 0, out.size)
        return out
    }

    fun computePairingProof(
        sessionKey: ByteArray,
        roleLabel: String,
        clientPub: ByteArray,
        hostPub: ByteArray
    ): ByteArray {
        val hmac = HMac(SHA256Digest())
        hmac.init(KeyParameter(sessionKey))
        val labelBytes = roleLabel.toByteArray(Charsets.UTF_8)
        hmac.update(labelBytes, 0, labelBytes.size)
        hmac.update(clientPub, 0, clientPub.size)
        hmac.update(hostPub, 0, hostPub.size)
        val out = ByteArray(32)
        hmac.doFinal(out, 0)
        return out
    }

    fun buildNonce(channelId: Byte, direction: Byte, sequence: Long): ByteArray {
        val buf = ByteBuffer.allocate(12).order(ByteOrder.BIG_ENDIAN)
        buf.put(channelId)
        buf.put(direction)
        buf.putShort(0)
        buf.putLong(sequence)
        return buf.array()
    }

    fun encrypt(
        key: ByteArray,
        nonce: ByteArray,
        plaintext: ByteArray,
        aad: ByteArray
    ): ByteArray {
        require(key.size == 32 && nonce.size == 12)
        val cipher = ChaCha20Poly1305()
        cipher.init(true, AEADParameters(KeyParameter(key), TAG_BITS, nonce, aad))
        val out = ByteArray(cipher.getOutputSize(plaintext.size))
        val len = cipher.processBytes(plaintext, 0, plaintext.size, out, 0)
        cipher.doFinal(out, len)
        return out
    }

    fun decrypt(
        key: ByteArray,
        nonce: ByteArray,
        ciphertextWithTag: ByteArray,
        aad: ByteArray
    ): ByteArray {
        require(key.size == 32 && nonce.size == 12)
        val cipher = ChaCha20Poly1305()
        cipher.init(false, AEADParameters(KeyParameter(key), TAG_BITS, nonce, aad))
        val out = ByteArray(cipher.getOutputSize(ciphertextWithTag.size))
        val len = cipher.processBytes(ciphertextWithTag, 0, ciphertextWithTag.size, out, 0)
        try {
            val finalLen = cipher.doFinal(out, len)
            return out.copyOf(len + finalLen)
        } catch (e: Exception) {
            throw AEADBadTagException("AEAD verification failed: ${e.message}")
        }
    }

    fun randomBytes(count: Int): ByteArray = ByteArray(count).also { secureRandom.nextBytes(it) }
}

class ReplayGuard(private val windowSize: Long = 64L) {
    private var maxSeq: Long = -1L
    private var bitmap: Long = 0L

    @Synchronized
    fun accept(seq: Long): Boolean {
        if (seq < 0) return false
        if (maxSeq < 0) {
            maxSeq = seq
            bitmap = 1L
            return true
        }
        if (seq > maxSeq) {
            val shift = seq - maxSeq
            bitmap = if (shift >= 64) 1L else ((bitmap shl shift.toInt()) or 1L)
            maxSeq = seq
            return true
        }
        val diff = maxSeq - seq
        if (diff >= windowSize) return false
        val mask = 1L shl diff.toInt()
        if ((bitmap and mask) != 0L) return false
        bitmap = bitmap or mask
        return true
    }
}
