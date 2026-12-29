package com.gamepad.remote.security

import org.bouncycastle.crypto.params.Ed25519PublicKeyParameters
import org.bouncycastle.crypto.signers.Ed25519Signer
import java.util.Arrays

/**
 * Pure-Kotlin offline Ed25519 license key verifier (GPP1 format).
 *
 * Byte-for-byte identical across Windows (host-rs), macOS/iOS (ios_app),
 * and Android (android-app). Verifying key and domain tags are reconstructed
 * at runtime from XOR-masked shards and zeroized immediately after use.
 */
data class LicensePayload(
    val version: Int,
    val flags: Int,
    val licenseIdHex: String,
    val issuedDay: Int,
    val expiresDay: Int
) {
    val isLifetime: Boolean get() = expiresDay == 0
    val hasAndroidFlag: Boolean get() = (flags and LicenseVerifier.FLAG_ANDROID) != 0
    val hasAccentThemesFlag: Boolean get() = (flags and LicenseVerifier.FLAG_ACCENT_THEMES) != 0
}

sealed class LicenseResult {
    data class Valid(val payload: LicensePayload, val rawKey: String) : LicenseResult()
    data class Invalid(val reason: String) : LicenseResult()
}

object LicenseVerifier {
    const val LICENSE_VERSION = 0x01
    private const val PAYLOAD_LEN = 12
    private const val SIG_LEN = 64
    private const val BLOB_LEN = 78

    /** 2025-01-01T00:00:00Z in Unix seconds. */
    const val EPOCH_2025_SECS = 1_735_689_600L
    const val SECS_PER_DAY = 86_400L

    const val FLAG_WINDOWS = 0x01
    const val FLAG_MACOS = 0x02
    const val FLAG_ANDROID = 0x04
    const val FLAG_ACCENT_THEMES = 0x08
    const val FLAG_IOS = 0x10

    private val K2_MASK = intArrayOf(0x6d, 0x5a, 0x9e, 0x3b, 0xc1, 0xf4, 0x28, 0x71)

    private val PUB_SHARD = intArrayOf(
        0x38, 0x7e, 0x6f, 0xd9, 0xa3, 0xa4, 0x3e, 0xe5,
        0x41, 0xb2, 0x49, 0xc5, 0xf1, 0x76, 0xdb, 0x6c,
        0x41, 0xfa, 0x44, 0xf8, 0x03, 0x95, 0x11, 0x08,
        0xd4, 0x83, 0xba, 0x2c, 0xc5, 0xc8, 0x9e, 0x0b
    )

    private val LIC_SHARD = intArrayOf(
        0xed, 0xe9, 0x7e, 0x26, 0x82, 0x7b, 0x95, 0xe8,
        0x52, 0x12, 0x04, 0x96, 0x36, 0xcb, 0x4a, 0x80,
        0xac, 0x29, 0xe3
    )

    private val LSE_SHARD = intArrayOf(
        0x41, 0x4b, 0xce, 0xa4, 0x16, 0xf9, 0x65, 0xaa,
        0x8e, 0x70, 0xf4, 0xf4, 0x22, 0x25, 0x38, 0x3c,
        0xf3, 0xf7, 0x85, 0x00, 0x36
    )

    internal fun reconstructPubKey(): ByteArray = ByteArray(32) { i ->
        val m = ((i * 37) xor 0xA5) and 0xFF
        (PUB_SHARD[i] xor m xor K2_MASK[i and 7]).toByte()
    }

    internal fun reconstructLicDomain(): ByteArray = ByteArray(19) { i ->
        val m = ((i * 53) xor 0xC7) and 0xFF
        (LIC_SHARD[i] xor m xor K2_MASK[i and 7]).toByte()
    }

    internal fun reconstructLeaseDomain(): ByteArray = ByteArray(21) { i ->
        val m = ((i * 59) xor 0x6B) and 0xFF
        (LSE_SHARD[i] xor m xor K2_MASK[i and 7]).toByte()
    }

    /** Compiled-in revocation list (12-char lowercase hex license IDs). */
    private val REVOKED_LICENSE_IDS: Set<String> = emptySet()

    fun currentDay(nowEpochSecs: Long = System.currentTimeMillis() / 1000L): Int {
        if (nowEpochSecs <= EPOCH_2025_SECS) return 0
        return ((nowEpochSecs - EPOCH_2025_SECS) / SECS_PER_DAY).coerceAtMost(65535L).toInt()
    }

    fun verify(
        keyStr: String,
        nowDay: Int = currentDay(),
        highWaterDay: Int = 0,
        pubKey: ByteArray? = null,
        revokedIds: Set<String> = REVOKED_LICENSE_IDS,
        requiredFlag: Int = FLAG_ANDROID
    ): LicenseResult {
        val trimmed = keyStr.trim()
        val upper = trimmed.uppercase()
        val body = when {
            upper.startsWith("GPP1-") -> upper.removePrefix("GPP1-")
            upper.startsWith("GPP1") -> upper.removePrefix("GPP1")
            else -> return LicenseResult.Invalid("License key must start with GPP1-")
        }

        val raw = base32Decode(body) ?: return LicenseResult.Invalid("Invalid characters in license key")
        if (raw.size != BLOB_LEN) {
            return LicenseResult.Invalid("Invalid license key length")
        }

        val expectedCrc = ((raw[76].toInt() and 0xFF) shl 8) or (raw[77].toInt() and 0xFF)
        val actualCrc = crc16Ccitt(raw, 0, 76)
        if (expectedCrc != actualCrc) {
            return LicenseResult.Invalid("Typo detected in license key (checksum mismatch)")
        }

        val version = raw[0].toInt() and 0xFF
        if (version != LICENSE_VERSION) {
            return LicenseResult.Invalid("Unsupported license version ($version)")
        }

        val flags = raw[1].toInt() and 0xFF
        if ((flags and requiredFlag) == 0) {
            return LicenseResult.Invalid("License key is not valid for Android")
        }

        val idBytes = raw.copyOfRange(2, 8)
        val licenseIdHex = bytesToHex(idBytes)
        if (licenseIdHex in revokedIds) {
            return LicenseResult.Invalid("This license key has been revoked")
        }

        val issuedDay = ((raw[8].toInt() and 0xFF) shl 8) or (raw[9].toInt() and 0xFF)
        val expiresDay = ((raw[10].toInt() and 0xFF) shl 8) or (raw[11].toInt() and 0xFF)

        val effectiveDay = maxOf(nowDay, highWaterDay)
        if (expiresDay != 0 && effectiveDay > expiresDay) {
            return LicenseResult.Invalid("License key has expired")
        }
        if (nowDay + 2 < issuedDay) {
            return LicenseResult.Invalid("Device clock is behind license issue date")
        }

        val sig = raw.copyOfRange(PAYLOAD_LEN, PAYLOAD_LEN + SIG_LEN)
        val keyBytes = pubKey?.copyOf() ?: reconstructPubKey()
        val domain = reconstructLicDomain()
        val validSig = try {
            runCatching {
                val signer = Ed25519Signer()
                signer.init(false, Ed25519PublicKeyParameters(keyBytes, 0))
                signer.update(domain, 0, domain.size)
                signer.update(raw, 0, PAYLOAD_LEN)
                signer.verifySignature(sig)
            }.getOrDefault(false)
        } finally {
            Arrays.fill(keyBytes, 0.toByte())
            Arrays.fill(domain, 0.toByte())
        }

        if (!validSig) {
            return LicenseResult.Invalid("Invalid license signature")
        }

        val payload = LicensePayload(
            version = version,
            flags = flags,
            licenseIdHex = licenseIdHex,
            issuedDay = issuedDay,
            expiresDay = expiresDay
        )
        return LicenseResult.Valid(payload, upper)
    }

    /**
     * Verifies an Ed25519-signed server lease token:
     * `LEASE1|<license_id>|<device_id>|<status>|<leased_until_unix>|<flags_hex>`
     * returning the verified `flags` bitmask when valid and unexpired.
     */
    fun verifyLeaseWithFlags(
        leaseBody: String,
        leaseSigHex: String,
        expectedLicenseId: String,
        expectedDeviceId: String,
        nowEpochSecs: Long = System.currentTimeMillis() / 1000L,
        pubKey: ByteArray? = null,
        revokedIds: Set<String> = REVOKED_LICENSE_IDS
    ): Int? {
        val parts = leaseBody.split('|')
        if (parts.size != 6 || parts[0] != "LEASE1") return null
        val licId = parts[1].lowercase()
        if (licId != expectedLicenseId.lowercase() || licId in revokedIds) return null
        if (parts[2] != expectedDeviceId) return null
        if (parts[3] != "active") return null
        val leasedUntil = parts[4].toLongOrNull() ?: return null
        if (nowEpochSecs >= leasedUntil) return null
        val flagsHex = parts[5].trim().removePrefix("0x").removePrefix("0X")
        if (flagsHex.isEmpty() || flagsHex.length > 8) return null
        val leaseFlags = flagsHex.toIntOrNull(16) ?: return null
        val sigBytes = runCatching { hexToBytes(leaseSigHex) }.getOrNull() ?: return null
        if (sigBytes.size != SIG_LEN) return null

        val keyBytes = pubKey?.copyOf() ?: reconstructPubKey()
        val leaseDomain = reconstructLeaseDomain()
        val ok = try {
            runCatching {
                val signer = Ed25519Signer()
                signer.init(false, Ed25519PublicKeyParameters(keyBytes, 0))
                signer.update(leaseDomain, 0, leaseDomain.size)
                val bodyBytes = leaseBody.toByteArray(Charsets.UTF_8)
                signer.update(bodyBytes, 0, bodyBytes.size)
                signer.verifySignature(sigBytes)
            }.getOrDefault(false)
        } finally {
            Arrays.fill(keyBytes, 0.toByte())
            Arrays.fill(leaseDomain, 0.toByte())
        }
        return if (ok) leaseFlags else null
    }

    fun verifyLease(
        leaseBody: String,
        leaseSigHex: String,
        expectedLicenseId: String,
        expectedDeviceId: String,
        nowEpochSecs: Long = System.currentTimeMillis() / 1000L,
        pubKey: ByteArray? = null
    ): Boolean = verifyLeaseWithFlags(
        leaseBody = leaseBody,
        leaseSigHex = leaseSigHex,
        expectedLicenseId = expectedLicenseId,
        expectedDeviceId = expectedDeviceId,
        nowEpochSecs = nowEpochSecs,
        pubKey = pubKey
    ) != null

    internal fun crc16Ccitt(data: ByteArray, offset: Int, length: Int): Int {
        var crc = 0xFFFF
        for (i in offset until offset + length) {
            crc = crc xor ((data[i].toInt() and 0xFF) shl 8)
            repeat(8) {
                crc = if ((crc and 0x8000) != 0) {
                    ((crc shl 1) xor 0x1021) and 0xFFFF
                } else {
                    (crc shl 1) and 0xFFFF
                }
            }
        }
        return crc
    }

    internal fun base32Decode(input: String): ByteArray? {
        val out = ByteArray((input.length * 5) / 8 + 1)
        var outLen = 0
        var acc = 0
        var bits = 0
        for (ch in input) {
            val c = ch.uppercaseChar()
            if (c == '-' || c.isWhitespace() || c == '=') continue
            val v = when (c) {
                '0', 'O' -> 0
                '1', 'I', 'L' -> 1
                '2' -> 2
                '3' -> 3
                '4' -> 4
                '5' -> 5
                '6' -> 6
                '7' -> 7
                '8' -> 8
                '9' -> 9
                'A' -> 10
                'B' -> 11
                'C' -> 12
                'D' -> 13
                'E' -> 14
                'F' -> 15
                'G' -> 16
                'H' -> 17
                'J' -> 18
                'K' -> 19
                'M' -> 20
                'N' -> 21
                'P' -> 22
                'Q' -> 23
                'R' -> 24
                'S' -> 25
                'T' -> 26
                'V' -> 27
                'W' -> 28
                'X' -> 29
                'Y' -> 30
                'Z' -> 31
                else -> return null
            }
            acc = (acc shl 5) or v
            bits += 5
            while (bits >= 8) {
                bits -= 8
                out[outLen++] = ((acc ushr bits) and 0xFF).toByte()
            }
        }
        if (bits > 0 && (acc and ((1 shl bits) - 1)) != 0) {
            return null
        }
        return out.copyOf(outLen)
    }

    fun hexToBytes(hex: String): ByteArray {
        val clean = hex.trim()
        require(clean.length % 2 == 0) { "Odd hex length" }
        return ByteArray(clean.length / 2) { i ->
            clean.substring(i * 2, i * 2 + 2).toInt(16).toByte()
        }
    }

    private fun bytesToHex(bytes: ByteArray): String {
        val hexChars = "0123456789abcdef"
        val sb = StringBuilder(bytes.size * 2)
        for (b in bytes) {
            val v = b.toInt() and 0xFF
            sb.append(hexChars[v ushr 4])
            sb.append(hexChars[v and 0x0F])
        }
        return sb.toString()
    }
}
