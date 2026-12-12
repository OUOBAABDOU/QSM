package com.qsm.qsm

import android.content.Context
import android.util.AtomicFile
import java.io.DataInputStream
import java.io.DataOutputStream
import java.io.File
import java.math.BigInteger
import java.security.KeyPairGenerator
import java.security.SecureRandom
import java.security.Signature
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.TimeZone

internal object MobileStoreIdentity {
    @Synchronized
    fun read(context: Context): Map<String, ByteArray> {
        val file = AtomicFile(File(context.noBackupFilesDir, "qsm-host-identity"))
        if (file.baseFile.exists()) {
            DataInputStream(file.openRead()).use { stream ->
                return mapOf("certificate" to bytes(stream), "key" to bytes(stream))
            }
        }

        val random = SecureRandom()
        val generator = KeyPairGenerator.getInstance("RSA")
        generator.initialize(2048, random)
        val pair = generator.generateKeyPair()
        val algorithm = sequence(
            tlv(0x06, byteArrayOf(42, -122, 72, -122, -9, 13, 1, 1, 11)),
            tlv(0x05, byteArrayOf())
        )
        val name = sequence(tlv(0x31, sequence(
            tlv(0x06, byteArrayOf(85, 4, 3)),
            tlv(0x0c, "QSM Magasin local".toByteArray(Charsets.UTF_8))
        )))
        val serial = BigInteger(128, random).add(BigInteger.ONE).toByteArray()
        val day = 24L * 60 * 60 * 1000
        val now = System.currentTimeMillis()
        val unsigned = sequence(
            tlv(0xa0, tlv(0x02, byteArrayOf(2))),
            tlv(0x02, serial),
            algorithm,
            name,
            sequence(time(now - day), time(now + 3650 * day)),
            name,
            pair.public.encoded
        )
        val signer = Signature.getInstance("SHA256withRSA")
        signer.initSign(pair.private, random)
        signer.update(unsigned)
        val certificate = sequence(unsigned, algorithm, tlv(0x03, byteArrayOf(0) + signer.sign()))
        val key = pair.private.encoded
        val output = file.startWrite()
        try {
            val stream = DataOutputStream(output)
            stream.writeInt(certificate.size)
            stream.write(certificate)
            stream.writeInt(key.size)
            stream.write(key)
            stream.flush()
            file.finishWrite(output)
        } catch (error: Exception) {
            file.failWrite(output)
            throw error
        }
        return mapOf("certificate" to certificate, "key" to key)
    }

    private fun bytes(stream: DataInputStream): ByteArray {
        val size = stream.readInt()
        require(size in 1..16384)
        return ByteArray(size).also { stream.readFully(it) }
    }

    private fun time(millis: Long): ByteArray {
        val zone = TimeZone.getTimeZone("UTC")
        val date = Date(millis)
        val year = SimpleDateFormat("yyyy", Locale.US).apply { timeZone = zone }.format(date).toInt()
        val short = year in 1950..2049
        val utc = SimpleDateFormat(if (short) "yyMMddHHmmss'Z'" else "yyyyMMddHHmmss'Z'", Locale.US)
        utc.timeZone = zone
        return tlv(if (short) 0x17 else 0x18, utc.format(date).toByteArray(Charsets.US_ASCII))
    }

    private fun sequence(vararg values: ByteArray): ByteArray =
        tlv(0x30, values.fold(byteArrayOf()) { result, value -> result + value })

    private fun tlv(tag: Int, value: ByteArray): ByteArray {
        val size = value.size
        val length = when {
            size < 128 -> byteArrayOf(size.toByte())
            size < 256 -> byteArrayOf(0x81.toByte(), size.toByte())
            else -> byteArrayOf(0x82.toByte(), (size shr 8).toByte(), size.toByte())
        }
        return byteArrayOf(tag.toByte()) + length + value
    }
}
