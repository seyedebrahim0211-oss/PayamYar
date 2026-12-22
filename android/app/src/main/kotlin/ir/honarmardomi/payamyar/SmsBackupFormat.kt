package ir.honarmardomi.payamyar

import java.io.ByteArrayOutputStream
import java.io.DataInputStream
import java.io.DataOutputStream
import java.io.EOFException
import java.io.IOException
import java.io.InputStream
import java.io.OutputStream
import java.security.GeneralSecurityException
import java.security.SecureRandom
import java.util.zip.GZIPInputStream
import java.util.zip.GZIPOutputStream
import javax.crypto.Cipher
import javax.crypto.Mac
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec

/**
 * Password-protected SMS backup file.
 *
 * Header: magic(8) | PBKDF2 rounds(4) | salt(16) | nonce prefix(7). Then AES-256-GCM chunks:
 * last flag(1) | length(4) | ciphertext. The nonce is prefix | chunk number | last flag and the
 * header is authenticated, so a changed, reordered or cut file is refused.
 */
internal object SmsBackupFormat {
    class BadBackup(message: String) : IOException(message)
    data class Row(val date: Long, val dateSent: Long, val type: Int, val read: Int, val status: Int,
                   val address: String, val body: String)

    const val ROUNDS = 210_000
    private const val CHUNK = 64 * 1024
    private const val TAG = 16
    private const val MAX_TEXT = 1024 * 1024
    private const val DAMAGED = "فایل پشتیبان آسیب دیده یا کامل نیست."
    private const val WRONG = "رمز اشتباه است یا فایل آسیب دیده است."
    private val MAGIC = "PYSMS001".toByteArray(Charsets.US_ASCII)

    /** PBKDF2-HMAC-SHA256, one 32-byte block; Android 7 has no built-in version. */
    fun deriveKey(password: String, salt: ByteArray, rounds: Int): ByteArray {
        val mac = Mac.getInstance("HmacSHA256")
        mac.init(SecretKeySpec(password.toByteArray(Charsets.UTF_8), "HmacSHA256"))
        mac.update(salt)
        var block = mac.doFinal(byteArrayOf(0, 0, 0, 1))
        val key = block.copyOf()
        for (round in 1 until rounds) {
            block = mac.doFinal(block)
            for (i in key.indices) key[i] = (key[i].toInt() xor block[i].toInt()).toByte()
        }
        return key
    }

    private fun cipher(mode: Int, key: SecretKeySpec, header: ByteArray, number: Int, last: Boolean): Cipher {
        val nonce = header.copyOfRange(header.size - 7, header.size) + byteArrayOf(
            (number ushr 24).toByte(), (number ushr 16).toByte(), (number ushr 8).toByte(), number.toByte(),
            if (last) 1 else 0)
        return Cipher.getInstance("AES/GCM/NoPadding").apply {
            init(mode, key, GCMParameterSpec(TAG * 8, nonce))
            updateAAD(header)
        }
    }

    private class Encrypting(private val out: DataOutputStream, private val key: SecretKeySpec,
                             private val header: ByteArray) : OutputStream() {
        private val buffer = ByteArray(CHUNK)
        private var used = 0
        private var number = 0
        private var closed = false

        private fun flushChunk(last: Boolean) {
            val sealed = cipher(Cipher.ENCRYPT_MODE, key, header, number++, last).doFinal(buffer, 0, used)
            out.writeByte(if (last) 1 else 0)
            out.writeInt(sealed.size)
            out.write(sealed)
            used = 0
        }

        override fun write(value: Int) = write(byteArrayOf(value.toByte()), 0, 1)
        override fun write(source: ByteArray, offset: Int, length: Int) {
            var from = offset
            var left = length
            while (left > 0) {
                if (used == CHUNK) flushChunk(false)
                val n = minOf(left, CHUNK - used)
                System.arraycopy(source, from, buffer, used, n)
                used += n; from += n; left -= n
            }
        }
        override fun close() {
            if (closed) return
            closed = true
            flushChunk(true)
            out.flush()
        }
    }

    private class Decrypting(private val source: DataInputStream, private val key: SecretKeySpec,
                             private val header: ByteArray) : InputStream() {
        private var plain = ByteArray(0)
        private var at = 0
        private var number = 0
        private var last = false

        private fun fill(): Boolean {
            while (at == plain.size) {
                if (last) return false
                try {
                    val flag = source.readByte().toInt()
                    val size = source.readInt()
                    if (flag !in 0..1 || size !in TAG..CHUNK + TAG) throw BadBackup(DAMAGED)
                    val sealed = ByteArray(size)
                    source.readFully(sealed)
                    last = flag == 1
                    plain = cipher(Cipher.DECRYPT_MODE, key, header, number, last).doFinal(sealed)
                    at = 0
                    number++
                    if (last && source.read() != -1) throw BadBackup(DAMAGED)
                } catch (_: EOFException) {
                    throw BadBackup(DAMAGED)
                } catch (_: GeneralSecurityException) {
                    throw BadBackup(if (number == 0) WRONG else DAMAGED)
                }
            }
            return true
        }
        override fun read(): Int = if (fill()) plain[at++].toInt() and 0xff else -1
        override fun read(target: ByteArray, offset: Int, length: Int): Int {
            if (length == 0) return 0
            if (!fill()) return -1
            val n = minOf(length, plain.size - at)
            System.arraycopy(plain, at, target, offset, n)
            at += n
            return n
        }
    }

    private fun DataOutputStream.text(value: String) {
        val bytes = value.toByteArray(Charsets.UTF_8)
        writeInt(bytes.size)
        write(bytes)
    }
    private fun DataInputStream.text(): String {
        val size = readInt()
        if (size !in 0..MAX_TEXT) throw BadBackup(DAMAGED)
        return ByteArray(size).also { readFully(it) }.toString(Charsets.UTF_8)
    }

    /** Writes every row given to the callback and returns how many there were. */
    fun write(target: OutputStream, password: String, rounds: Int = ROUNDS, rows: ((Row) -> Unit) -> Unit): Int {
        val random = SecureRandom()
        val salt = ByteArray(16).also { random.nextBytes(it) }
        val head = ByteArrayOutputStream()
        DataOutputStream(head).run {
            write(MAGIC); writeInt(rounds); write(salt)
            write(ByteArray(7).also { random.nextBytes(it) })
        }
        val header = head.toByteArray()
        target.write(header)
        val key = SecretKeySpec(deriveKey(password, salt, rounds), "AES")
        var count = 0
        DataOutputStream(GZIPOutputStream(Encrypting(DataOutputStream(target), key, header))).use { out ->
            rows { row ->
                out.writeByte(1)
                out.writeLong(row.date); out.writeLong(row.dateSent)
                out.writeInt(row.type); out.writeInt(row.read); out.writeInt(row.status)
                out.text(row.address); out.text(row.body)
                count++
            }
            out.writeByte(0)
            out.writeInt(count)
        }
        return count
    }

    /** Calls [row] for each message; throws [BadBackup] unless the whole file is genuine. */
    fun read(source: InputStream, password: String, row: (Row) -> Unit): Int {
        val raw = DataInputStream(source)
        val header = ByteArray(MAGIC.size + 4 + 16 + 7)
        try { raw.readFully(header) } catch (_: EOFException) { throw BadBackup("این فایل، پشتیبان پیامک پیام‌یار نیست.") }
        if (!header.copyOf(MAGIC.size).contentEquals(MAGIC)) throw BadBackup("این فایل، پشتیبان پیامک پیام‌یار نیست.")
        val rounds = DataInputStream(header.inputStream(MAGIC.size, 4)).readInt()
        // A forged header must not freeze the phone.
        if (rounds !in 1..2_000_000) throw BadBackup(DAMAGED)
        val salt = header.copyOfRange(MAGIC.size + 4, MAGIC.size + 20)
        val key = SecretKeySpec(deriveKey(password, salt, rounds), "AES")
        try {
            val input = DataInputStream(GZIPInputStream(Decrypting(raw, key, header)))
            var count = 0
            while (true) {
                when (input.readByte().toInt()) {
                    0 -> {
                        if (input.readInt() != count || input.read() != -1) throw BadBackup(DAMAGED)
                        return count
                    }
                    1 -> {
                        row(Row(input.readLong(), input.readLong(), input.readInt(), input.readInt(), input.readInt(),
                            input.text(), input.text()))
                        count++
                    }
                    else -> throw BadBackup(DAMAGED)
                }
            }
        } catch (_: EOFException) {
            throw BadBackup(DAMAGED)
        }
    }

    /** Provider type for a restored row, or null for a draft. A message that was still waiting
     *  on the old phone is shown as failed; it must never be sent from the new one. */
    fun restoredType(type: Int): Int? = when (type) { 1, 2, 5 -> type; 3 -> null; else -> 5 }
}
