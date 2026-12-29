package com.gamepad.remote.security

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class LicenseVerifierTest {
    private val testPubKey = LicenseVerifier.hexToBytes(
        "2152f8d19b791d24453242e15f2eab6cb7cffa7b6a5ed30097960e069881db12"
    )
    private val lifetimeKey =
        "GPP1-047H2-8HK8H-APC03-40004-QDRKV-ZR5WS-CFKC2-Y9VGC-83E62-F38EN-N3AS0-MCTR0-HTRA6-GEW0V-KER0A-4BZGM-Y760B-C3JM6-HVTH2-J0RVC-WFETY-N6WJZ-FB3XW-P7YAA-0WWWG"
    private val timedKey =
        "GPP1-047TN-EYCVQ-QFY03-407TE-FTXPK-S13H9-TNY4A-E47HP-G2HMF-8K4JY-0R8QE-24MPB-ES07W-AMN1C-56ZS8-R49BJ-8KXYT-RGJW1-C1WV3-S5S4S-ECTEM-Y87MN-2BT0W-Z4SM4-1NMNA"

    @Test
    fun verifiesValidLifetimeVector() {
        val res = LicenseVerifier.verify(lifetimeKey, nowDay = 200, pubKey = testPubKey)
        assertTrue("Expected valid, got $res", res is LicenseResult.Valid)
        val p = (res as LicenseResult.Valid).payload
        assertEquals("112233445566", p.licenseIdHex)
        assertEquals(0x0F, p.flags)
        assertTrue(p.isLifetime)
        assertTrue(p.hasAndroidFlag)
        assertTrue(p.hasAccentThemesFlag)
    }

    @Test
    fun verifiesCaseInsensitiveAndWhitespaceTolerant() {
        val messy = lifetimeKey.lowercase().replace('-', ' ')
        val res = LicenseVerifier.verify(messy, nowDay = 200, pubKey = testPubKey)
        assertTrue(res is LicenseResult.Valid)
    }

    @Test
    fun rejectsExpiredTimedKey() {
        val ok = LicenseVerifier.verify(timedKey, nowDay = 400, pubKey = testPubKey)
        assertTrue(ok is LicenseResult.Valid)
        val expired = LicenseVerifier.verify(timedKey, nowDay = 501, pubKey = testPubKey)
        assertTrue(expired is LicenseResult.Invalid)
    }

    @Test
    fun rejectsClockRollbackViaHighWaterDay() {
        val res = LicenseVerifier.verify(timedKey, nowDay = 300, highWaterDay = 505, pubKey = testPubKey)
        assertTrue(res is LicenseResult.Invalid)
    }

    @Test
    fun rejectsTamperedKeyAndRevokedId() {
        val tampered = lifetimeKey.dropLast(1) + if (lifetimeKey.last() == 'G') 'H' else 'G'
        assertTrue(LicenseVerifier.verify(tampered, nowDay = 200, pubKey = testPubKey) is LicenseResult.Invalid)
        val revoked = LicenseVerifier.verify(
            lifetimeKey,
            nowDay = 200,
            pubKey = testPubKey,
            revokedIds = setOf("112233445566")
        )
        assertTrue(revoked is LicenseResult.Invalid)
    }

    @Test
    fun shardedPubKeyAndDomainsReconstructBitExact() {
        val pk = LicenseVerifier.reconstructPubKey()
        val digest = java.security.MessageDigest.getInstance("SHA-256").digest(pk)
        val hex = digest.joinToString("") { "%02x".format(it) }
        assertEquals("bab6188b8f082fbfdff28cc14ed53367eb23708887755c20829aacd496d4c889", hex)
        assertEquals(19, LicenseVerifier.reconstructLicDomain().size)
        assertEquals(21, LicenseVerifier.reconstructLeaseDomain().size)
    }

    @Test
    fun verifyLeaseWithFlagsChecksExpiryRevocationAndFlags() {
        val privBytes = ByteArray(32) { 7 }
        val priv = org.bouncycastle.crypto.params.Ed25519PrivateKeyParameters(privBytes, 0)
        val pub = priv.generatePublicKey().encoded
        val now = 1_700_000_000L
        val body = "LEASE1|112233445566|and-dev1|active|${now + 3600}|0f"
        val signer = org.bouncycastle.crypto.signers.Ed25519Signer().apply {
            init(true, priv)
            val dom = LicenseVerifier.reconstructLeaseDomain()
            update(dom, 0, dom.size)
            val bb = body.toByteArray(Charsets.UTF_8)
            update(bb, 0, bb.size)
        }
        val sigHex = signer.generateSignature().joinToString("") { "%02x".format(it) }

        assertEquals(
            0x0F,
            LicenseVerifier.verifyLeaseWithFlags(body, sigHex, "112233445566", "and-dev1", now, pub)
        )
        // Strict expiry boundary: now == leasedUntil is expired
        assertEquals(
            null,
            LicenseVerifier.verifyLeaseWithFlags(body, sigHex, "112233445566", "and-dev1", now + 3600, pub)
        )
        // Revoked ID rejected
        assertEquals(
            null,
            LicenseVerifier.verifyLeaseWithFlags(
                body,
                sigHex,
                "112233445566",
                "and-dev1",
                now,
                pub,
                revokedIds = setOf("112233445566")
            )
        )
    }
}
