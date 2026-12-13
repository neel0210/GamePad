package com.gamepad.remote.crypto

import org.bouncycastle.crypto.digests.SHA256Digest
import org.bouncycastle.crypto.ec.CustomNamedCurves
import org.bouncycastle.crypto.generators.HKDFBytesGenerator
import org.bouncycastle.crypto.macs.HMac
import org.bouncycastle.crypto.modes.ChaCha20Poly1305
import org.bouncycastle.crypto.params.AEADParameters
import org.bouncycastle.crypto.params.Ed25519PublicKeyParameters
import org.bouncycastle.crypto.params.HKDFParameters
import org.bouncycastle.crypto.params.KeyParameter
import org.bouncycastle.crypto.signers.Ed25519Signer
import org.bouncycastle.math.ec.ECPoint
import org.bouncycastle.util.BigIntegers
import java.io.ByteArrayOutputStream
import java.math.BigInteger
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.security.MessageDigest
import java.security.SecureRandom
import javax.crypto.AEADBadTagException

data class DirectionalKeys(
    val c2hKey: ByteArray,
    val h2cKey: ByteArray
)

data class Spake2ClientStart(
    val x: ByteArray,
    val pA: ByteArray
)

data class Spake2ClientResult(
    val ke: ByteArray,
    val clientMac: ByteArray,
    val expectedHostMac: ByteArray
)

data class Spake2HostResult(
    val pB: ByteArray,
    val ke: ByteArray,
    val expectedClientMac: ByteArray,
    val hostMac: ByteArray
)

object CryptoEngine {
    const val DIRECTION_PHONE_TO_HOST: Byte = 0x01
    const val DIRECTION_HOST_TO_PHONE: Byte = 0x02
    private const val TAG_BITS = 128

    val SPAKE2_ID_CLIENT: ByteArray = "gamepad-client-v2".toByteArray(Charsets.UTF_8)
    val SPAKE2_ID_HOST: ByteArray = "gamepad-host-v2".toByteArray(Charsets.UTF_8)
    val SPAKE2_AAD: ByteArray = "gamepad-v2".toByteArray(Charsets.UTF_8)

    // Official GamePad Ed25519 release signing public key (raw 32 bytes).
    val RELEASE_PUBKEY: ByteArray = hexToBytes(
        "c6aa41cc6a773722f9ff19fb5cdd4aa9f1024f27bd8ed888911024656a8e3207"
    )

    private val p256 = CustomNamedCurves.getByName("P-256")
    private val pointM: ECPoint = p256.curve.decodePoint(
        hexToBytes(
            "04886e2f97ace46e55ba9dd7242579f2993b64e16ef3dcab95afd497333d8fa1" +
                "2f5ff355163e43ce224e0b0e65ff02ac8e5c7be09419c785e0ca547d55a12e2d20"
        )
    ).normalize()
    private val pointN: ECPoint = p256.curve.decodePoint(
        hexToBytes(
            "04d8bbd6c639c62937b04d997f38c3770719c629d7014d49a24b4f98baa1292b" +
                "4907d60aa6bfade45008a636337f5168c64d9bd36034808cd564490b1e656edbe7"
        )
    ).normalize()

    private val secureRandom = SecureRandom()

    fun randomBytes(count: Int): ByteArray = ByteArray(count).also { secureRandom.nextBytes(it) }

    fun constantTimeEquals(a: ByteArray, b: ByteArray): Boolean = MessageDigest.isEqual(a, b)

    fun reduce64ModN(wide64: ByteArray): ByteArray {
        require(wide64.size == 64) { "Expected 64-byte input" }
        val r = BigInteger(1, wide64).mod(p256.n)
        return BigIntegers.asUnsignedByteArray(32, r)
    }

    fun randomP256Scalar(): ByteArray {
        while (true) {
            val s = BigInteger(1, reduce64ModN(randomBytes(64)))
            if (s != BigInteger.ZERO && s < p256.n) {
                return BigIntegers.asUnsignedByteArray(32, s)
            }
        }
    }

    fun deriveSpake2W(secret: ByteArray, authMode: Byte): ByteArray {
        val wide = hkdfSha256(
            ikm = secret,
            salt = "gamepad-v2-spake2-w".toByteArray(Charsets.UTF_8),
            info = byteArrayOf(authMode),
            length = 64
        )
        return reduce64ModN(wide)
    }

    fun spake2ClientStart(wBytes: ByteArray, xOverride: ByteArray? = null): Spake2ClientStart {
        require(wBytes.size == 32) { "Invalid w scalar size" }
        val xBytes = xOverride ?: randomP256Scalar()
        require(xBytes.size == 32) { "Invalid x scalar size" }
        val w = BigInteger(1, wBytes)
        val x = BigInteger(1, xBytes)
        val pA = p256.g.multiply(x).add(pointM.multiply(w)).normalize()
        require(!pA.isInfinity && pA.isValid) { "SPAKE2 invalid pA point" }
        return Spake2ClientStart(x = xBytes.copyOf(), pA = pA.getEncoded(false))
    }

    fun spake2ClientCompute(
        wBytes: ByteArray,
        xBytes: ByteArray,
        pABytes: ByteArray,
        pBBytes: ByteArray,
        identityA: ByteArray = SPAKE2_ID_CLIENT,
        identityB: ByteArray = SPAKE2_ID_HOST,
        aad: ByteArray = SPAKE2_AAD
    ): Spake2ClientResult {
        require(wBytes.size == 32 && xBytes.size == 32) { "Invalid SPAKE2 scalar length" }
        require(pABytes.size == 65 && pABytes[0] == 0x04.toByte()) { "Invalid pA encoding" }
        val pB = decodeValidPoint(pBBytes)
        val w = BigInteger(1, wBytes)
        val x = BigInteger(1, xBytes)
        val t = pB.subtract(pointN.multiply(w)).normalize()
        require(!t.isInfinity && t.isValid) { "SPAKE2 invalid intermediate point" }
        val k = t.multiply(x).normalize()
        require(!k.isInfinity && k.isValid) { "SPAKE2 invalid shared point" }
        val schedule = deriveSpake2Schedule(
            identityA = identityA,
            identityB = identityB,
            pA = pABytes,
            pB = pB.getEncoded(false),
            k = k.getEncoded(false),
            w = wBytes,
            aad = aad
        )
        return Spake2ClientResult(
            ke = schedule.first,
            clientMac = schedule.second,
            expectedHostMac = schedule.third
        )
    }

    fun spake2HostRespond(
        wBytes: ByteArray,
        pABytes: ByteArray,
        yOverride: ByteArray? = null,
        identityA: ByteArray = SPAKE2_ID_CLIENT,
        identityB: ByteArray = SPAKE2_ID_HOST,
        aad: ByteArray = SPAKE2_AAD
    ): Spake2HostResult {
        require(wBytes.size == 32) { "Invalid SPAKE2 w size" }
        val pA = decodeValidPoint(pABytes)
        val yBytes = yOverride ?: randomP256Scalar()
        require(yBytes.size == 32) { "Invalid SPAKE2 y size" }
        val w = BigInteger(1, wBytes)
        val y = BigInteger(1, yBytes)
        val pB = p256.g.multiply(y).add(pointN.multiply(w)).normalize()
        require(!pB.isInfinity && pB.isValid) { "SPAKE2 invalid pB" }
        val t = pA.subtract(pointM.multiply(w)).normalize()
        require(!t.isInfinity && t.isValid) { "SPAKE2 invalid intermediate point" }
        val k = t.multiply(y).normalize()
        require(!k.isInfinity && k.isValid) { "SPAKE2 invalid shared point" }
        val pBEnc = pB.getEncoded(false)
        val schedule = deriveSpake2Schedule(
            identityA = identityA,
            identityB = identityB,
            pA = pA.getEncoded(false),
            pB = pBEnc,
            k = k.getEncoded(false),
            w = wBytes,
            aad = aad
        )
        return Spake2HostResult(
            pB = pBEnc,
            ke = schedule.first,
            expectedClientMac = schedule.second,
            hostMac = schedule.third
        )
    }

    fun deriveRootPsk(
        ke: ByteArray,
        clientNonce: ByteArray,
        hostNonce: ByteArray,
        deviceId: ByteArray
    ): ByteArray {
        require(clientNonce.size == 16 && hostNonce.size == 16 && deviceId.size == 16)
        val info = ByteArray(48)
        System.arraycopy(clientNonce, 0, info, 0, 16)
        System.arraycopy(hostNonce, 0, info, 16, 16)
        System.arraycopy(deviceId, 0, info, 32, 16)
        return hkdfSha256(
            ikm = ke,
            salt = "gamepad-v2-root".toByteArray(Charsets.UTF_8),
            info = info,
            length = 32
        )
    }

    fun deriveDirectionalKeys(
        rootPsk: ByteArray,
        clientNonce: ByteArray,
        hostNonce: ByteArray
    ): DirectionalKeys {
        require(rootPsk.size == 32 && clientNonce.size == 16 && hostNonce.size == 16)
        val salt = ByteArray(32)
        System.arraycopy(clientNonce, 0, salt, 0, 16)
        System.arraycopy(hostNonce, 0, salt, 16, 16)
        val c2h = hkdfSha256(
            ikm = rootPsk,
            salt = salt,
            info = "gamepad-v2-c2h".toByteArray(Charsets.UTF_8),
            length = 32
        )
        val h2c = hkdfSha256(
            ikm = rootPsk,
            salt = salt,
            info = "gamepad-v2-h2c".toByteArray(Charsets.UTF_8),
            length = 32
        )
        return DirectionalKeys(c2hKey = c2h, h2cKey = h2c)
    }

    fun hmacSha256(key: ByteArray, vararg parts: ByteArray): ByteArray {
        val hmac = HMac(SHA256Digest())
        hmac.init(KeyParameter(key))
        parts.forEach { part -> hmac.update(part, 0, part.size) }
        val out = ByteArray(32)
        hmac.doFinal(out, 0)
        return out
    }

    fun buildNonce(direction: Byte, sequence: Long): ByteArray {
        val buf = ByteBuffer.allocate(12).order(ByteOrder.BIG_ENDIAN)
        buf.put(direction)
        buf.put(0)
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

    fun verifyReleaseEd25519(
        payload: ByteArray,
        signature: ByteArray,
        publicKey: ByteArray = RELEASE_PUBKEY
    ): Boolean {
        if (signature.size != 64 || publicKey.size != 32) return false
        return runCatching {
            val verifier = Ed25519Signer()
            verifier.init(false, Ed25519PublicKeyParameters(publicKey, 0))
            verifier.update(payload, 0, payload.size)
            verifier.verifySignature(signature)
        }.getOrDefault(false)
    }

    fun hexToBytes(hex: String): ByteArray {
        require(hex.length % 2 == 0) { "Odd hex length" }
        return ByteArray(hex.length / 2) { i ->
            hex.substring(i * 2, i * 2 + 2).toInt(16).toByte()
        }
    }

    private fun decodeValidPoint(bytes: ByteArray): ECPoint {
        require(bytes.size == 65 && bytes[0] == 0x04.toByte()) { "Expected 65-byte uncompressed P-256 point" }
        val pt = p256.curve.decodePoint(bytes).normalize()
        require(!pt.isInfinity && pt.isValid) { "Point is not valid on P-256" }
        return pt
    }

    private fun deriveSpake2Schedule(
        identityA: ByteArray,
        identityB: ByteArray,
        pA: ByteArray,
        pB: ByteArray,
        k: ByteArray,
        w: ByteArray,
        aad: ByteArray
    ): Triple<ByteArray, ByteArray, ByteArray> {
        val ttStream = ByteArrayOutputStream()
        appendLeLv(ttStream, identityA)
        appendLeLv(ttStream, identityB)
        appendLeLv(ttStream, pA)
        appendLeLv(ttStream, pB)
        appendLeLv(ttStream, k)
        appendLeLv(ttStream, w)
        val tt = ttStream.toByteArray()

        val hashTT = MessageDigest.getInstance("SHA-256").digest(tt)
        val ke = hashTT.copyOfRange(0, 16)
        val ka = hashTT.copyOfRange(16, 32)

        val confirmInfo = "ConfirmationKeys".toByteArray(Charsets.UTF_8) + aad
        val kc = hkdfSha256(ikm = ka, salt = ByteArray(0), info = confirmInfo, length = 32)
        val kcA = kc.copyOfRange(0, 16)
        val kcB = kc.copyOfRange(16, 32)
        val cA = hmacSha256(kcA, tt)
        val cB = hmacSha256(kcB, tt)
        return Triple(ke, cA, cB)
    }

    private fun appendLeLv(out: ByteArrayOutputStream, data: ByteArray) {
        val lenBuf = ByteBuffer.allocate(8).order(ByteOrder.LITTLE_ENDIAN).putLong(data.size.toLong()).array()
        out.write(lenBuf)
        out.write(data)
    }

    private fun hkdfSha256(ikm: ByteArray, salt: ByteArray, info: ByteArray, length: Int): ByteArray {
        val hkdf = HKDFBytesGenerator(SHA256Digest())
        hkdf.init(HKDFParameters(ikm, salt, info))
        val out = ByteArray(length)
        hkdf.generateBytes(out, 0, length)
        return out
    }
}

class ReplayGuard {
    private var maxSeq: Long = 0L
    private var low: Long = 0L
    private var high: Long = 0L

    @Synchronized
    fun reset() {
        maxSeq = 0L
        low = 0L
        high = 0L
    }

    @Synchronized
    fun accept(seq: Long): Boolean {
        if (seq <= 0L) return false
        if (maxSeq == 0L) {
            maxSeq = seq
            low = 1L
            high = 0L
            return true
        }
        if (seq > maxSeq) {
            val shift = seq - maxSeq
            when {
                shift >= 128L -> {
                    low = 1L
                    high = 0L
                }
                shift >= 64L -> {
                    val s = (shift - 64L).toInt()
                    high = low shl s
                    low = 1L
                }
                else -> {
                    val s = shift.toInt()
                    high = (high shl s) or (low ushr (64 - s))
                    low = (low shl s) or 1L
                }
            }
            maxSeq = seq
            return true
        }
        val diff = maxSeq - seq
        if (diff >= 128L) return false
        return if (diff < 64L) {
            val mask = 1L shl diff.toInt()
            if ((low and mask) != 0L) false else {
                low = low or mask
                true
            }
        } else {
            val mask = 1L shl (diff - 64L).toInt()
            if ((high and mask) != 0L) false else {
                high = high or mask
                true
            }
        }
    }
}
