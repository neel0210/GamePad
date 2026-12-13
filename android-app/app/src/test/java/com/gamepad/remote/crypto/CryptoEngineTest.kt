package com.gamepad.remote.crypto

import org.bouncycastle.crypto.generators.Ed25519KeyPairGenerator
import org.bouncycastle.crypto.params.Ed25519KeyGenerationParameters
import org.bouncycastle.crypto.params.Ed25519PrivateKeyParameters
import org.bouncycastle.crypto.params.Ed25519PublicKeyParameters
import org.bouncycastle.crypto.signers.Ed25519Signer
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.security.SecureRandom
import javax.crypto.AEADBadTagException

class CryptoEngineTest {

    @Test
    fun rfc9382AppendixBVector_p256MatchesSpec() {
        val w = CryptoEngine.hexToBytes("2ee57912099d31560b3a44b1184b9b4866e904c49d12ac5042c97dca461b1a5f")
        val x = CryptoEngine.hexToBytes("43dd0fd7215bdcb482879fca3220c6a968e66d70b1356cac18bb26c84a78d729")
        val y = CryptoEngine.hexToBytes("dcb60106f276b02606d8ef0a328c02e4b629f84f89786af5befb0bc75b6e66be")
        val expectedPA = CryptoEngine.hexToBytes(
            "04a56fa807caaa53a4d28dbb9853b9815c61a411118a6fe516a8798434751470f9010153ac33d0d5f2047ffdb1a3e42c9b4e6be662766e1eeb4116988ede5f912c"
        )
        val expectedPB = CryptoEngine.hexToBytes(
            "0406557e482bd03097ad0cbaa5df82115460d951e3451962f1eaf4367a420676d09857ccbc522686c83d1852abfa8ed6e4a1155cf8f1543ceca528afb591a1e0b7"
        )
        val expectedKe = CryptoEngine.hexToBytes("0e0672dc86f8e45565d338b0540abe69")
        val expectedCA = CryptoEngine.hexToBytes("58ad4aa88e0b60d5061eb6b5dd93e80d9c4f00d127c65b3b35b1b5281fee38f0")
        val expectedCB = CryptoEngine.hexToBytes("d3e2e547f1ae04f2dbdbf0fc4b79f8ecff2dff314b5d32fe9fcef2fb26dc459b")

        val start = CryptoEngine.spake2ClientStart(w, xOverride = x)
        assertArrayEquals(expectedPA, start.pA)

        val idA = "server".toByteArray(Charsets.UTF_8)
        val idB = "client".toByteArray(Charsets.UTF_8)
        val hostOut = CryptoEngine.spake2HostRespond(
            wBytes = w,
            pABytes = start.pA,
            yOverride = y,
            identityA = idA,
            identityB = idB,
            aad = ByteArray(0)
        )
        assertArrayEquals(expectedPB, hostOut.pB)
        assertArrayEquals(expectedKe, hostOut.ke)
        assertArrayEquals(expectedCA, hostOut.expectedClientMac)
        assertArrayEquals(expectedCB, hostOut.hostMac)

        val cliOut = CryptoEngine.spake2ClientCompute(
            wBytes = w,
            xBytes = start.x,
            pABytes = start.pA,
            pBBytes = hostOut.pB,
            identityA = idA,
            identityB = idB,
            aad = ByteArray(0)
        )
        assertArrayEquals(expectedKe, cliOut.ke)
        assertArrayEquals(expectedCA, cliOut.clientMac)
        assertArrayEquals(expectedCB, cliOut.expectedHostMac)
    }

    @Test
    fun spake2WrongPinFailsConfirmation() {
        val hostW = CryptoEngine.deriveSpake2W("482913".toByteArray(Charsets.UTF_8), 0x00)
        val badW = CryptoEngine.deriveSpake2W("000000".toByteArray(Charsets.UTF_8), 0x00)
        val start = CryptoEngine.spake2ClientStart(badW)
        val hostOut = CryptoEngine.spake2HostRespond(hostW, start.pA)
        val cliOut = CryptoEngine.spake2ClientCompute(badW, start.x, start.pA, hostOut.pB)
        assertFalse(CryptoEngine.constantTimeEquals(cliOut.clientMac, hostOut.expectedClientMac))
    }

    @Test
    fun directionalKeyNoncePairsNeverRepeatAcrossReconnects() {
        val root = ByteArray(32) { 0x42 }
        val seen = HashSet<String>()
        for (conn in 0..4) {
            val cNonce = ByteArray(16) { conn.toByte() }
            val hNonce = ByteArray(16) { (conn + 10).toByte() }
            val keys = CryptoEngine.deriveDirectionalKeys(root, cNonce, hNonce)
            assertFalse(keys.c2hKey.contentEquals(keys.h2cKey))
            for (seq in 1L..50L) {
                val n1 = CryptoEngine.buildNonce(CryptoEngine.DIRECTION_PHONE_TO_HOST, seq)
                val n2 = CryptoEngine.buildNonce(CryptoEngine.DIRECTION_HOST_TO_PHONE, seq)
                assertTrue(seen.add((keys.c2hKey + n1).joinToString("")))
                assertTrue(seen.add((keys.h2cKey + n2).joinToString("")))
            }
        }
    }

    @Test
    fun chacha20Poly1305_encryptDecryptAndRejectTamper() {
        val key = CryptoEngine.randomBytes(32)
        val nonce = CryptoEngine.buildNonce(CryptoEngine.DIRECTION_PHONE_TO_HOST, 7L)
        val aad = byteArrayOf(0x50, 0x4B, 0x02, 0x02)
        val plaintext = "GamePad-v2-Input-Payload".toByteArray()

        val sealed = CryptoEngine.encrypt(key, nonce, plaintext, aad)
        val opened = CryptoEngine.decrypt(key, nonce, sealed, aad)
        assertArrayEquals(plaintext, opened)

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
    fun replayGuard_128WindowAndStrictPositiveSeq() {
        val guard = ReplayGuard()
        assertFalse(guard.accept(0L))
        assertFalse(guard.accept(-5L))
        assertTrue(guard.accept(1L))
        assertFalse(guard.accept(1L))
        assertTrue(guard.accept(3L))
        assertTrue(guard.accept(2L))
        assertFalse(guard.accept(2L))
        assertTrue(guard.accept(130L))
        assertFalse(guard.accept(2L)) // 130 - 2 = 128 >= window
        assertTrue(guard.accept(3L).not()) // already accepted (offset 127)
        assertTrue(guard.accept(4L)) // unseen within window (offset 126)
    }

    @Test
    fun ed25519VerifyAcceptsValidAndRejectsTampered() {
        val gen = Ed25519KeyPairGenerator()
        gen.init(Ed25519KeyGenerationParameters(SecureRandom()))
        val kp = gen.generateKeyPair()
        val priv = kp.private as Ed25519PrivateKeyParameters
        val pub = kp.public as Ed25519PublicKeyParameters

        val payload = "signed-apk-bytes".toByteArray()
        val signer = Ed25519Signer()
        signer.init(true, priv)
        signer.update(payload, 0, payload.size)
        val sig = signer.generateSignature()

        assertTrue(CryptoEngine.verifyReleaseEd25519(payload, sig, pub.encoded))
        assertFalse(CryptoEngine.verifyReleaseEd25519("tampered".toByteArray(), sig, pub.encoded))
        assertFalse(CryptoEngine.verifyReleaseEd25519(payload, ByteArray(16), pub.encoded))
    }
}
