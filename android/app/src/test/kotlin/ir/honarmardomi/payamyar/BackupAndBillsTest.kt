package ir.honarmardomi.payamyar

import org.junit.Assert.*
import org.junit.Test
import java.io.ByteArrayOutputStream

class BackupAndBillsTest {
    private val rounds = 50
    // Varied text, so the compressed data still spans several 64 KB chunks.
    private val random = java.util.Random(7)
    private val rows = (1..5000).map {
        val noise = ByteArray(60).also { b -> random.nextBytes(b) }.joinToString("") { b -> "%02x".format(b) }
        SmsBackupFormat.Row(1_700_000_000_000L + it, 5L, 1 + it % 2, it % 2, -1, "+98912$it", "سلام 😀\n$noise")
    }
    private fun file(password: String = "رمز-آزمایشی-1"): ByteArray = ByteArrayOutputStream().also { out ->
        assertEquals(rows.size, SmsBackupFormat.write(out, password, rounds) { emit -> rows.forEach(emit) })
    }.toByteArray()
    private fun refused(bytes: ByteArray, password: String = "رمز-آزمایشی-1") {
        try { SmsBackupFormat.read(bytes.inputStream(), password) { } } catch (_: SmsBackupFormat.BadBackup) { return }
        fail("a bad backup was accepted")
    }

    @Test fun keyDerivationMatchesThePublishedVector() {
        assertEquals("ae4d0c95af6b46d32d0adff928f06dd02a303f8ef3c251dfd6e2d85a95474c43",
            SmsBackupFormat.deriveKey("password", "salt".toByteArray(), 2).joinToString("") { "%02x".format(it) })
    }

    @Test fun everyMessageComesBackUnchanged() {
        val bytes = file()
        assertTrue(bytes.size > 3 * 64 * 1024)
        val found = ArrayList<SmsBackupFormat.Row>()
        assertEquals(rows.size, SmsBackupFormat.read(bytes.inputStream(), "رمز-آزمایشی-1") { found.add(it) })
        assertEquals(rows, found)
    }

    @Test fun anEmptyInboxIsAValidBackup() {
        val out = ByteArrayOutputStream()
        assertEquals(0, SmsBackupFormat.write(out, "12345678", rounds) { })
        assertEquals(0, SmsBackupFormat.read(out.toByteArray().inputStream(), "12345678") { })
    }

    @Test fun wrongPasswordChangedCutOrForeignFilesAreRefused() {
        val bytes = file()
        refused(bytes, "رمز-آزمایشی-2")
        for (at in listOf(9, 14, 30, 36, 45, bytes.size / 2, bytes.size - 1))
            refused(bytes.copyOf().also { it[at] = (it[at].toInt() xor 1).toByte() })
        for (size in listOf(0, 20, 40, bytes.size / 2, bytes.size - 1)) refused(bytes.copyOf(size))
        refused(bytes + byteArrayOf(0))
        refused("یک فایل دیگر که پشتیبان پیام‌یار نیست".toByteArray())
    }

    @Test fun theSameInboxNeverGivesTheSameFile() {
        assertFalse(file().contentEquals(file()))
    }

    @Test fun waitingMessagesAreNeverRestoredAsSendable() {
        assertEquals(listOf(1, 2, null, 5, 5, 5), (1..6).map { SmsBackupFormat.restoredType(it) })
    }

    @Test fun billRemindersComeTheDayBeforeAndOnTheDueDay() {
        assertEquals(0L, BillPolicy.epochDay(1970, 1, 1))
        assertEquals(java.time.LocalDate.of(2028, 2, 29).toEpochDay(), BillPolicy.parseDay("2028-02-29"))
        assertEquals(java.time.LocalDate.of(2026, 12, 31).toEpochDay(), BillPolicy.epochDay(2026, 12, 31))
        assertNull(BillPolicy.parseDay("1405/09/28"))
        assertNull(BillPolicy.stage(102, 100, 12))
        assertEquals(1, BillPolicy.stage(101, 100, 9))
        assertNull(BillPolicy.stage(101, 100, 8))
        assertEquals(0, BillPolicy.stage(100, 100, 23))
        assertNull(BillPolicy.stage(99, 100, 12))
    }
}
