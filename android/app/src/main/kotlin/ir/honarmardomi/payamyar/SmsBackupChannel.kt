package ir.honarmardomi.payamyar

import android.app.Activity
import android.content.ContentValues
import android.content.Intent
import android.net.Uri
import android.provider.DocumentsContract
import android.provider.Telephony
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.BufferedInputStream
import java.io.BufferedOutputStream

/** Creates and restores the encrypted SMS backup in a file the user picks. */
class SmsBackupChannel(private val activity: Activity, messenger: BinaryMessenger) {
    companion object {
        const val REQ_CREATE = 2140
        const val REQ_OPEN = 2141
        private const val BATCH = 100
        private const val CANNOT_OPEN = "فایل باز نشد."
    }

    private val channel = MethodChannel(messenger, "ir.honarmardomi.payamyar/sms_backup")
    private var pending: MethodChannel.Result? = null
    private var password = ""

    init {
        channel.setMethodCallHandler { call, result ->
            val create = call.method == "create"
            val secret = call.argument<String>("password").orEmpty()
            when {
                !create && call.method != "restore" -> result.notImplemented()
                pending != null -> result.error("BUSY", "یک پشتیبان‌گیری یا بازیابی در حال انجام است.", null)
                !SmsCore.isDefault(activity) -> result.error("ROLE", "پیام‌یار باید پیام‌رسان پیش‌فرض باشد.", null)
                secret.length < 8 -> result.error("PASSWORD", "رمز باید دست‌کم ۸ نویسه باشد.", null)
                else -> {
                    pending = result
                    password = secret
                    val intent = Intent(if (create) Intent.ACTION_CREATE_DOCUMENT else Intent.ACTION_OPEN_DOCUMENT)
                        .addCategory(Intent.CATEGORY_OPENABLE).setType(if (create) "application/octet-stream" else "*/*")
                    if (create) intent.putExtra(Intent.EXTRA_TITLE, call.argument<String>("name") ?: "PayamYar-SMS.pysms")
                    try { activity.startActivityForResult(intent, if (create) REQ_CREATE else REQ_OPEN) }
                    catch (_: RuntimeException) { finish { it.error("FILES", "انتخاب فایل در این گوشی در دسترس نیست.", null) } }
                }
            }
        }
    }

    private fun finish(answer: (MethodChannel.Result) -> Unit) {
        val result = pending ?: return
        pending = null
        password = ""
        answer(result)
    }

    fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        if (requestCode != REQ_CREATE && requestCode != REQ_OPEN) return false
        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null) {
            finish { it.success(null) }
            return true
        }
        val secret = password
        Thread {
            try {
                val done = if (requestCode == REQ_CREATE) create(uri, secret) else restore(uri, secret)
                activity.runOnUiThread { finish { it.success(done) } }
            } catch (e: Exception) {
                if (requestCode == REQ_CREATE) runCatching {
                    DocumentsContract.deleteDocument(activity.contentResolver, uri) // never leave half a backup
                }
                val message = if (e is SmsBackupFormat.BadBackup || e is IllegalStateException) e.message else null
                activity.runOnUiThread { finish {
                    it.error("BACKUP", message ?: "کار کامل نشد؛ فضای گوشی و فایل را بررسی کنید.", null) } }
            }
        }.start()
        return true
    }

    private fun report(count: Int) {
        if (count % 200 == 0) activity.runOnUiThread { runCatching { channel.invokeMethod("progress", count) } }
    }

    private fun open(uri: Uri) =
        BufferedInputStream(checkNotNull(activity.contentResolver.openInputStream(uri)) { CANNOT_OPEN })

    private fun create(uri: Uri, secret: String): Map<String, Int> {
        SmsCore.drainIncoming(activity)
        val count = BufferedOutputStream(checkNotNull(activity.contentResolver.openOutputStream(uri)) { CANNOT_OPEN }).use { out ->
            SmsBackupFormat.write(out, secret) { emit ->
                var n = 0
                checkNotNull(activity.contentResolver.query(Telephony.Sms.CONTENT_URI,
                    arrayOf("date", "date_sent", "type", "read", "status", "address", "body"),
                    null, null, "date ASC")) { "خواندن پیامک‌ها ممکن نشد." }.use { cur ->
                    while (cur.moveToNext()) {
                        val address = cur.getString(5) ?: continue
                        emit(SmsBackupFormat.Row(cur.getLong(0), cur.getLong(1), cur.getInt(2), cur.getInt(3),
                            cur.getInt(4), address, cur.getString(6).orEmpty()))
                        report(++n)
                    }
                }
            }
        }
        // Read the file back: a backup that cannot be opened is worse than none.
        val stored = open(uri).use { SmsBackupFormat.read(it, secret) { } }
        check(stored == count) { "فایل ذخیره‌شده کامل نیست؛ دوباره تلاش کنید." }
        return mapOf("count" to count)
    }

    private fun identity(date: Long, type: Int, address: String, body: String) = "$date|${type == 1}|$address|$body".let {
        // 128 bits keep a large inbox small in memory without realistic collisions.
        java.util.UUID.nameUUIDFromBytes(it.toByteArray())
    }

    private fun restore(uri: Uri, secret: String): Map<String, Int> {
        // The whole file is checked before the first message is written.
        val count = open(uri).use { SmsBackupFormat.read(it, secret) { } }
        val resolver = activity.contentResolver
        val known = HashSet<java.util.UUID>()
        checkNotNull(resolver.query(Telephony.Sms.CONTENT_URI, arrayOf("date", "type", "address", "body"),
            null, null, null)) { "خواندن پیامک‌ها ممکن نشد." }.use { cur ->
            while (cur.moveToNext()) known.add(identity(cur.getLong(0), cur.getInt(1),
                cur.getString(2).orEmpty(), cur.getString(3).orEmpty()))
        }
        val threads = HashMap<String, Long?>()
        val batch = ArrayList<ContentValues>(BATCH)
        var added = 0
        var tried = 0
        var seen = 0
        fun flush() {
            if (batch.isEmpty()) return
            check(SmsCore.isDefault(activity)) { "پیام‌یار دیگر پیام‌رسان پیش‌فرض نیست؛ بازیابی متوقف شد." }
            tried += batch.size
            added += resolver.bulkInsert(Telephony.Sms.CONTENT_URI, batch.toTypedArray())
            batch.clear()
        }
        open(uri).use { source ->
            SmsBackupFormat.read(source, secret) { row ->
                report(++seen)
                val type = SmsBackupFormat.restoredType(row.type)
                if (type != null && known.add(identity(row.date, type, row.address, row.body))) {
                    val thread = threads.getOrPut(row.address) {
                        runCatching { Telephony.Threads.getOrCreateThreadId(activity, row.address) }.getOrNull()
                    }
                    batch.add(ContentValues().apply {
                        put("address", row.address); put("body", row.body)
                        put("date", row.date); put("date_sent", row.dateSent)
                        put("type", type); put("read", row.read); put("seen", 1)
                        put("status", if (type == 5) 64 else row.status)
                        if (thread != null) put("thread_id", thread)
                    })
                    if (batch.size == BATCH) flush()
                }
            }
        }
        flush()
        runCatching { InboxWidget.refresh(activity) }
        return mapOf("count" to count, "added" to added, "failed" to tried - added)
    }
}
