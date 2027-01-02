package ir.honarmardomi.payamyar

import android.Manifest
import android.app.*
import android.content.*
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.provider.Telephony
import android.telephony.SmsManager
import android.telephony.SubscriptionManager
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import org.json.JSONObject
import java.util.UUID

object SmsCore {
    private fun prefs(c: Context) = c.getSharedPreferences("sms_engine_v1", Context.MODE_PRIVATE)
    fun isDefault(c: Context) = Telephony.Sms.getDefaultSmsPackage(c) == c.packageName
    private fun requireDefault(c: Context) {
        check(isDefault(c)) { "برای دسترسی به پیامک، پیام‌یار را پیامک‌رسان پیش‌فرض انتخاب کنید." }
    }
    fun status(c: Context, id: String): String = prefs(c).getString("status:$id", "unknown") ?: "unknown"
    private val COLUMNS = arrayOf("_id", "address", "body", "date", "type", "read", "status", "sub_id")
    private const val ORDER = "date DESC, _id DESC"

    /** Reads up to [limit] rows from the cursor as compact columns (typed arrays cross to Dart far faster than maps). */
    private fun simSlots(c: Context): Map<Int, Int> = try {
        c.getSystemService(SubscriptionManager::class.java).activeSubscriptionInfoList.orEmpty()
            .filter { it.simSlotIndex >= 0 }.associate { it.subscriptionId to it.simSlotIndex + 1 }
    } catch (_: SecurityException) { emptyMap() }

    private fun chunk(cur: android.database.Cursor, limit: Int, slots: Map<Int, Int> = emptyMap()): Map<String, Any> {
        val sim = IntArray(limit)
        val ids = LongArray(limit); val dates = LongArray(limit)
        val types = IntArray(limit); val reads = IntArray(limit); val status = IntArray(limit)
        val senders = ArrayList<String?>(limit); val bodies = ArrayList<String?>(limit)
        var n = 0
        while (n < limit && cur.moveToNext()) {
            ids[n] = cur.getLong(0); senders.add(cur.getString(1)); bodies.add(cur.getString(2))
            dates[n] = cur.getLong(3); types[n] = cur.getInt(4); reads[n] = cur.getInt(5); status[n] = cur.getInt(6)
            sim[n] = if (cur.isNull(7)) 0 else slots[cur.getInt(7)] ?: 0
            n++
        }
        return mapOf("n" to n, "ids" to ids.copyOf(n), "dates" to dates.copyOf(n), "types" to types.copyOf(n),
            "slots" to sim.copyOf(n), "reads" to reads.copyOf(n), "status" to status.copyOf(n), "senders" to senders, "bodies" to bodies)
    }

    /** Newest [limit] messages; used for quick refreshes after a change. */
    fun read(c: Context, limit: Int): Map<String, Any> {
        requireDefault(c)
        drainIncoming(c)
        c.contentResolver.query(Telephony.Sms.CONTENT_URI, COLUMNS, null, null, ORDER)?.use { cur ->
            return chunk(cur, limit.coerceIn(1, 5000), simSlots(c))
        }
        return chunk(android.database.MatrixCursor(COLUMNS), 1)
    }

    /** Whole inbox in ONE query: a small first page for instant display, then large pages. Returns the total. */
    fun stream(c: Context, emit: (Map<String, Any>) -> Unit): Int {
        requireDefault(c)
        drainIncoming(c)
        var total = 0
        c.contentResolver.query(Telephony.Sms.CONTENT_URI, COLUMNS, null, null, ORDER)?.use { cur ->
            val slots = simSlots(c)
            var size = 48
            while (true) {
                requireDefault(c)
                val page = chunk(cur, size, slots)
                val n = page["n"] as Int
                if (n > 0) { total += n; emit(page) }
                if (n < size) break
                size = 512
            }
        }
        return total
    }

    /** Marks every unread incoming message from this sender as read (notification "خوانده شد" action). */
    fun markAddressRead(c: Context, address: String, through: Long = Long.MAX_VALUE): Int {
        if (!isDefault(c)) return 0
        return c.contentResolver.update(Telephony.Sms.Inbox.CONTENT_URI,
            ContentValues().apply { put("read", 1); put("seen", 1) }, "address = ? AND read = 0 AND date <= ?", arrayOf(address, through.toString()))
    }
    fun subscriptions(c: Context): List<Map<String, Any>> {
        val result = mutableListOf<Map<String, Any>>()
        if (ContextCompat.checkSelfPermission(c, Manifest.permission.READ_PHONE_STATE) == PackageManager.PERMISSION_GRANTED) {
            c.getSystemService(SubscriptionManager::class.java).activeSubscriptionInfoList?.forEach {
                result.add(mapOf("id" to it.subscriptionId, "slot" to (it.simSlotIndex+1), "label" to "سیم ${it.simSlotIndex + 1} • ${it.displayName}"))
            }
        }
        return result
    }
    /** Never route an SMS through Android's implicit default/ask-every-time subscription.
     * A physical SIM must be selected and validated before the message enters the queue.
     */
    fun resolveSubscription(c: Context, requested: Int): Int {
        val service = c.getSystemService(SubscriptionManager::class.java)
        val active = if (ContextCompat.checkSelfPermission(c, Manifest.permission.READ_PHONE_STATE) ==
            PackageManager.PERMISSION_GRANTED) {
            try { service.activeSubscriptionInfoList?.map { it.subscriptionId }.orEmpty() }
            catch (_: SecurityException) { emptyList() }
        } else emptyList()
        check(active.isNotEmpty()) { "سیم‌کارت فعال شناسایی نشد. دسترسی تلفن را بررسی کنید." }
        // A missing selection must not silently block all SMS on dual-SIM phones.
        // Prefer the physical SIM in slot 1, rather than Android's implicit
        // default (which may open an "ask every time" chooser in the background).
        // Preserve an explicit user selection; never silently switch a stale
        // explicitly requested subscription to another SIM.
        val remembered = try {
            c.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
                .getLong("flutter.selected_send_sim", -1L).toInt()
        } catch (_: ClassCastException) { -1 }
        val slotOne = try {
            service.activeSubscriptionInfoList?.firstOrNull { it.simSlotIndex == 0 }?.subscriptionId
        } catch (_: SecurityException) { null }
        val selected = when {
            requested >= 0 -> requested
            // Android renumbers subscriptions when a SIM is replaced. A stale remembered
            // default must not block every notification reply and birthday SMS forever.
            remembered >= 0 && active.contains(remembered) -> remembered
            else -> slotOne ?: active.first()
        }
        check(active.contains(selected)) { "سیم‌کارت انتخابی دیگر فعال نیست؛ دوباره انتخاب کنید." }
        return selected
    }

    private val numberNoise = Regex("[\\s\\u00A0\\u200B-\\u200F\\u202A-\\u202E\\u2060-\\u2069\\uFEFF()-]")
    private val validNumber = Regex("^\\+?[0-9]{3,15}$")
    private fun cleanNumber(address: String): String? =
        address.map { it.digitToIntOrNull()?.digitToChar() ?: it }.joinToString("")
            .replace(numberNoise, "").takeIf { validNumber.matches(it) }

    private fun groupDues(p: SharedPreferences): List<Long> =
        p.all.entries.filter { it.key.startsWith("group:") && it.value is Long }.map { it.value as Long }

    /** Waiting recipients of the current run; a broadcast scheduled for later is not part of it. */
    private fun runDues(p: SharedPreferences, now: Long = System.currentTimeMillis()): List<Long> =
        groupDues(p).filter { BulkQueuePolicy.belongsToRun(it, now) }

    /** End of tonight's no-sending window, or 0 when sending is allowed now. */
    private fun quietEnd(c: Context, now: Long): Long {
        val s = c.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
        if (!s.getBoolean("flutter.sendQuiet", false)) return 0L
        val clock = java.util.Calendar.getInstance().apply { timeInMillis = now }
        return BulkQueuePolicy.quietEnd(now,
            clock.get(java.util.Calendar.HOUR_OF_DAY) * 60 + clock.get(java.util.Calendar.MINUTE),
            SentSound.intPref(c, "sendQuietStart", 22 * 60), SentSound.intPref(c, "sendQuietEnd", 8 * 60))
    }

    /** A new run starts its own counters; results of an earlier run are not mixed in. */
    private fun beginRunIfIdle(p: SharedPreferences) {
        val all = p.all
        if (all["bulk.active"] != null || runDues(p).isNotEmpty()) return
        resetRun(p)
    }

    private fun resetRun(p: SharedPreferences) {
        val all = p.all
        val edit = p.edit().putInt("bulk.issuesTotal", 0).putInt("bulk.accepted", 0)
            .putInt("bulk.unconfirmed", 0).putInt("bulk.issueStreak", 0)
            .remove("bulk.lastOutcome").remove("bulk.reason").remove("bulk.userPaused")
            .remove("bulk.holdUntil").remove("bulk.runOver")
            // An error pause of the previous run must not delay this one; the pace still holds.
            .putLong("bulk.nextAt", minOf(p.getLong("bulk.nextAt", 0L), p.getLong("bulk.lastAttemptAt", 0L) +
                p.getInt("bulk.parts", 1) * BulkQueuePolicy.PART_INTERVAL_MS))
        all.keys.filter { it.startsWith("uc:") }.forEach { edit.remove(it) }
        check(edit.commit())
    }

    /**
     * Stores a whole broadcast in ONE disk write. Queueing recipients one at a time rewrote
     * the queue file and rescanned every record for each number. Returns one id per address,
     * or an empty string for an invalid number.
     */
    fun queueBatch(c: Context, addresses: List<String>, body: String, sim: Int,
                   delayMs: Long, groupTime: Long?): List<String> {
        requireDefault(c)
        require(addresses.size in 1..500) { "تعداد گیرندگان باید بین ۱ تا ۵۰۰ باشد." }
        require(delayMs in 0L..(30L * 24 * 60 * 60 * 1000)) { "زمان ارسال باید حداکثر ۳۰ روز آینده باشد." }
        require(body.isNotBlank() && body.length <= 2000) { "متن باید بین ۱ تا ۲۰۰۰ نویسه باشد." }
        check(ContextCompat.checkSelfPermission(c, Manifest.permission.SEND_SMS) == PackageManager.PERMISSION_GRANTED) { "مجوز ارسال پیامک لازم است." }
        val subscriptionId = resolveSubscription(c, sim)
        val due = System.currentTimeMillis() + delayMs
        // Encrypt before taking the lock, so receiving and reading SMS never waits for it.
        val rows = addresses.map { address ->
            val to = cleanNumber(address) ?: return@map null
            val item = JSONObject().put("to", to).put("body", body).put("sim", subscriptionId)
                .put("due", due).put("scheduled", delayMs > 60_000L)
            if (groupTime != null) item.put("groupTime", groupTime)
            UUID.randomUUID().toString() to SecureVault.encryptQueue(item.toString())
        }
        synchronized(this) {
            val p = prefs(c)
            beginRunIfIdle(p)
            val edit = p.edit()
            val now = System.currentTimeMillis()
            rows.filterNotNull().forEachIndexed { index, (id, data) ->
                // Millisecond offsets keep the order the user chose.
                edit.putString("queue:$id", data).putString("status:$id", "queued")
                    .putLong("t:$id", now).putLong("group:$id", due + index)
            }
            check(edit.commit()) { "ذخیره صف ارسال ممکن نشد." }
            // The items are durable now; an alarm problem must not report them as unsent.
            groupDues(p).minOrNull()?.let { first -> runCatching { scheduleGroup(c.applicationContext, first) } }
            syncService(c.applicationContext)
        }
        return rows.map { it?.first ?: "" }
    }

    @Synchronized fun queue(c: Context, address: String, body: String, sim: Int, delayMs: Long = 5000, group: Boolean = false, groupTime: Long? = null, scheduled:Boolean=false): String {
        requireDefault(c)
        require(delayMs in 0L..(30L * 24 * 60 * 60 * 1000)) { "زمان ارسال باید حداکثر ۳۰ روز آینده باشد." }
        val to = cleanNumber(address)
        require(to != null) { "شماره گیرنده معتبر نیست." }
        require(body.isNotBlank() && body.length <= 2000) { "متن باید بین ۱ تا ۲۰۰۰ نویسه باشد." }
        check(ContextCompat.checkSelfPermission(c, Manifest.permission.SEND_SMS) == PackageManager.PERMISSION_GRANTED) { "مجوز ارسال پیامک لازم است." }
        val subscriptionId = resolveSubscription(c, sim)
        val id = UUID.randomUUID().toString()
        val item = JSONObject().put("to", to).put("body", body).put("sim", subscriptionId)
            .put("due", System.currentTimeMillis() + delayMs).put("scheduled", scheduled || delayMs > 10000)
        if (groupTime != null) item.put("groupTime", groupTime)
        val grouped = group
        if (grouped) beginRunIfIdle(prefs(c))
        val due = item.getLong("due")
        // "t:$id" lets prune() drop the oldest finished sends first.
        val edit = prefs(c).edit().putString("queue:$id", SecureVault.encryptQueue(item.toString()))
            .putString("status:$id", "queued").putLong("t:$id", System.currentTimeMillis())
        if (grouped) edit.putLong("group:$id", due)
        check(edit.commit())
        try {
            if (grouped) {
                // The group shares ONE PendingIntent. After process death groupDue is forgotten,
                // so arming with only this item's due could postpone an earlier stored item.
                // A new recipient should not rescan hundreds of encrypted queue
                // records: use the already armed wake, only scan after process loss.
                val earliest = if (groupDue != Long.MAX_VALUE &&
                    groupTimer?.isDone == false) groupDue else
                    groupDues(prefs(c)).minOrNull() ?: due
                scheduleGroup(c.applicationContext, minOf(due, earliest))
                syncService(c.applicationContext)
            } else {
                arm(c, id, due)
                // Without the exact-alarm permission (off by default on Android 14+) the alarm
                // may fire minutes late, so a short undo window also gets an in-process timer.
                // dispatch() is idempotent: whichever wakes first sends, the other does nothing.
                if (delayMs <= SHORT_DELAY_MS) startShortTimer(c.applicationContext, id, delayMs)
            }
        } catch (e: RuntimeException) {
            prefs(c).edit().remove("queue:$id").remove("group:$id").remove("status:$id").remove("t:$id").commit()
            throw e
        }
        return id
    }
    private const val SHORT_DELAY_MS = 10_000L
    private var wakeLock: android.os.PowerManager.WakeLock? = null

    /** Keeps the CPU on for one short queue step; always released by its own timeout. */
    private fun holdAwake(c: Context, millis: Long) {
        runCatching {
            val lock = wakeLock ?: c.applicationContext.getSystemService(android.os.PowerManager::class.java)
                .newWakeLock(android.os.PowerManager.PARTIAL_WAKE_LOCK, "payamyar:sms-queue")
                .also { it.setReferenceCounted(false); wakeLock = it }
            lock.acquire(millis)
        }
    }

    private fun startShortTimer(c: Context, id: String, delayMs: Long) {
        holdAwake(c, delayMs + 5_000L)
        groupWorker.schedule(Runnable { runCatching { dispatch(c, id) } },
            if (delayMs == 0L) 0L else delayMs + 30L, java.util.concurrent.TimeUnit.MILLISECONDS)
    }

    private const val GROUP_WAKE = "group-wake"
    private val groupWorker = java.util.concurrent.Executors.newSingleThreadScheduledExecutor()
    private var groupTimer: java.util.concurrent.ScheduledFuture<*>? = null
    private var groupDue = Long.MAX_VALUE
    // Android's SENT callback confirms radio acceptance, not delivery.
    private const val BULK_GAP_MS = BulkQueuePolicy.GAP_MS
    private const val BULK_ACK_TIMEOUT_MS = BulkQueuePolicy.ACK_TIMEOUT_MS
    /** Longest pause between two recipients during which the phone is kept awake. */
    private const val BULK_NEAR_MS = 130_000L

    /** Migration of the previous stop-on-one-error policy. Only untouched
     * recipients resume; already attempted IDs are no longer in the queue. */
    private fun migrateLegacyPause(c: Context) {
        val p = prefs(c)
        if (!p.getBoolean("bulk.paused", false)) return
        val now = System.currentTimeMillis()
        check(p.edit().putBoolean("bulk.paused", false).remove("bulk.reason")
            .putLong("bulk.nextAt", now + BulkQueuePolicy.PREFLIGHT_RECHECK_MS).commit())
        val earliest = p.all.entries.filter { it.key.startsWith("group:") && it.value is Long }
            .map { it.value as Long }.minOrNull()
        if (earliest != null) scheduleGroup(c.applicationContext,
            maxOf(earliest, now + BulkQueuePolicy.PREFLIGHT_RECHECK_MS))
    }

    @Synchronized fun bulkState(c: Context): Map<String, Any> {
        migrateLegacyPause(c)
        val p = prefs(c)
        val now = System.currentTimeMillis()
        val (current, later) = groupDues(p).partition { BulkQueuePolicy.belongsToRun(it, now) }
        return mapOf(
            "paused" to (p.getBoolean("bulk.userPaused", false) && current.isNotEmpty()),
            "etaMs" to BulkQueuePolicy.estimateMs(current.size, p.getInt("bulk.parts", 1)),
            "quietUntil" to (if (current.isEmpty()) 0L
                else p.getLong("bulk.holdUntil", 0L).takeIf { it > now } ?: 0L),
            "scheduled" to later.size,
            "scheduledAt" to (later.minOrNull() ?: 0L),
            "reason" to (p.getString("bulk.reason", "") ?: ""),
            "queued" to current.size,
            "accepted" to p.getInt("bulk.accepted", 0),
            "unconfirmed" to p.getInt("bulk.unconfirmed", 0),
            "recipientSuffix" to (p.getString("bulk.recipientSuffix", "") ?: ""),
            "waiting" to (p.getString("bulk.active", "") ?: "").isNotEmpty(),
            "nextAt" to p.getLong("bulk.nextAt", 0L),
            "lastOutcome" to (p.getString("bulk.lastOutcome", "") ?: ""),
            "issues" to p.getInt("bulk.issuesTotal", 0)
        )
    }

    /** User can accelerate untouched queue items but cannot clear an in-flight
     * gate; repeated taps must not create duplicate sends. */
    @Synchronized fun resumeBulk(c: Context): Boolean {
        requireDefault(c)
        check(ContextCompat.checkSelfPermission(c, Manifest.permission.SEND_SMS) ==
            PackageManager.PERMISSION_GRANTED) { "مجوز ارسال پیامک لازم است." }
        val p = prefs(c)
        val now = System.currentTimeMillis()
        // Tapping "continue" at night is an explicit choice: it lifts the quiet hours until morning.
        check(p.edit().remove("bulk.userPaused").remove("bulk.reason").remove("bulk.holdUntil")
            .putLong("bulk.quietSkip", quietEnd(c, now))
            // ... and a planned broadcast that was paused for days is still wanted.
            .putLong("bulk.lateOkAt", now).commit())
        val earliest = groupDues(p).minOrNull()
        if (earliest == null) { syncService(c.applicationContext); return false }
        if (p.getString("bulk.active", null) == null) {
            // Skip a long error pause, but never go faster than the per-part pace.
            val pace = minOf(p.getLong("bulk.lastAttemptAt", 0L), now) +
                p.getInt("bulk.parts", 1) * BulkQueuePolicy.PART_INTERVAL_MS
            val nextAt = maxOf(now, pace)
            check(p.edit().putInt("bulk.issueStreak", 0).putLong("bulk.nextAt", nextAt).commit())
            scheduleGroup(c.applicationContext, maxOf(earliest, nextAt))
        }
        syncService(c.applicationContext)
        return true
    }

    /** Stops before the next recipient. A message already handed to the radio is not recalled. */
    @Synchronized fun pauseBulk(c: Context): Boolean {
        val p = prefs(c)
        if (runDues(p).isEmpty()) return false
        check(p.edit().putBoolean("bulk.userPaused", true).commit())
        syncService(c.applicationContext)
        return true
    }

    /** Drops recipients that were never attempted: only [ids], or without them the whole current
     * run, or with [scheduled] every broadcast planned for later. Returns the cancelled ids. */
    @Synchronized fun cancelBulk(c: Context, ids: Collection<String>? = null, scheduled: Boolean = false): List<String> {
        val p = prefs(c)
        val all = p.all
        val now = System.currentTimeMillis()
        val current = runDues(p, now).size
        fun wanted(id: String) = if (ids != null) id in ids
            else BulkQueuePolicy.belongsToRun(all["group:$id"] as? Long ?: 0L, now) != scheduled
        val waiting = all.keys.filter { it.startsWith("group:") }.map { it.removePrefix("group:") }
            .filter { wanted(it) && all["status:$it"] == "queued" && all["bulk.active"] != it }
        if (waiting.isEmpty()) return emptyList()
        val edit = p.edit()
        waiting.forEach { edit.remove("queue:$it").remove("group:$it").putString("status:$it", "cancelled") }
        check(edit.commit()) { "لغو صف ذخیره نشد." }
        if (current > 0 && runDues(p, now).isEmpty())
            p.edit().remove("bulk.userPaused").remove("bulk.reason").remove("bulk.holdUntil").commit()
        syncService(c.applicationContext)
        return waiting
    }

    /** Tells the foreground service what to show, and starts or stops it when needed. */
    private fun syncService(c: Context) {
        runCatching {
            val p = prefs(c)
            val now = System.currentTimeMillis()
            val dues = runDues(p, now)
            val active = p.getString("bulk.active", null) != null
            // Nothing to keep alive during the quiet hours: the alarm of their end wakes the queue.
            val held = p.getLong("bulk.holdUntil", 0L) > now + BULK_NEAR_MS
            BulkSendService.sync(c, BulkSendService.Progress(
                run = active || (dues.isNotEmpty() && !held && !p.getBoolean("bulk.userPaused", false)),
                left = dues.size + (if (active) 1 else 0),
                accepted = p.getInt("bulk.accepted", 0),
                issues = p.getInt("bulk.issuesTotal", 0),
                reason = p.getString("bulk.reason", "").orEmpty()))
        }
    }

    /** Advance to the next DIFFERENT recipient after a settled radio outcome.
     * No failed or ambiguous message is ever automatically sent a second time. */
    private fun bulkReceipt(c: Context, id: String, state: String) {
        val p = prefs(c)
        if (p.getString("bulk.active", null) != id) return
        if (!BulkQueuePolicy.isSettled(state)) return
        val accepted = BulkQueuePolicy.isAccepted(state)
        val streak = if (accepted) 0 else p.getInt("bulk.issueStreak", 0) + 1
        val now = System.currentTimeMillis()
        val parts = p.getInt("parts:$id", 1)
        val attemptedAt = p.getLong("bulk.activeAt", now)
        val nextAt = BulkQueuePolicy.nextAttemptAt(state, streak, attemptedAt, now, parts)
        val edit = p.edit().remove("bulk.active").remove("bulk.activeAt")
            .remove("bulk.reason").putLong("bulk.nextAt", nextAt)
            .putInt("bulk.issueStreak", streak).putString("bulk.lastOutcome", state)
            .putInt("bulk.parts", parts).putLong("bulk.lastAttemptAt", attemptedAt)
        if (accepted) edit.putInt("bulk.accepted", p.getInt("bulk.accepted", 0) + 1)
        if (state == "send_unconfirmed") edit.putBoolean("uc:$id", true)
            .putInt("bulk.unconfirmed", p.getInt("bulk.unconfirmed", 0) + 1)
        edit.remove("bulk.recipientSuffix")
        if (!accepted) edit.putInt("bulk.issuesTotal", p.getInt("bulk.issuesTotal", 0) + 1)
        val next = groupDues(p).minOrNull()
        val over = next == null || !BulkQueuePolicy.belongsToRun(next, now)
        if (over) edit.putBoolean("bulk.runOver", true)
        check(edit.commit())
        if (next != null) scheduleGroup(c.applicationContext, maxOf(next, nextAt))
        syncService(c.applicationContext)
        if (over) {
            val ok = p.getInt("bulk.accepted", 0)
            val issues = p.getInt("bulk.issuesTotal", 0)
            // One summary instead of a sound or an alert for every recipient.
            if (ok + issues > 1) notify(c, 6, "ارسال گروهی تمام شد",
                "$ok پیام را شبکه پذیرفت" + (if (issues > 0) " و $issues پیام ناموفق یا بدون پاسخ ماند." else "."))
            else if (state.startsWith("send_failed")) notify(c, id.hashCode(), "ارسال پیامک ناموفق بود",
                state.substringAfter(':', "سیم‌کارت و وضعیت پیام را بررسی کنید."))
        }
    }

    /** A radio answer that arrives after the gate moved on corrects the run's counters. */
    private fun settleLate(p: SharedPreferences, id: String, state: String) {
        if (!p.getBoolean("uc:$id", false) || state == "send_unconfirmed") return
        val edit = p.edit().remove("uc:$id")
            .putInt("bulk.unconfirmed", (p.getInt("bulk.unconfirmed", 0) - 1).coerceAtLeast(0))
        if (BulkQueuePolicy.isAccepted(state)) edit
            .putInt("bulk.accepted", p.getInt("bulk.accepted", 0) + 1)
            .putInt("bulk.issuesTotal", (p.getInt("bulk.issuesTotal", 0) - 1).coerceAtLeast(0))
        edit.apply()
    }

    // One durable alarm backs the whole group. An in-process timer avoids waiting
    // for an inexact alarm while the application is running.
    private fun scheduleGroup(c: Context, due: Long) {
        if (groupDue <= due && groupTimer?.isDone == false) return
        arm(c, GROUP_WAKE, due)
        groupTimer?.cancel(false)
        // Only between paced recipients, never while waiting for a missing SIM/permission.
        val wait = due - System.currentTimeMillis()
        if (wait <= BULK_NEAR_MS && prefs(c).getString("bulk.reason", null).isNullOrEmpty())
            holdAwake(c, wait.coerceAtLeast(0L) + 5_000L)
        groupDue = due
        groupTimer = groupWorker.schedule({ runCatching { drainGroup(c) } },
            (due - System.currentTimeMillis()).coerceAtLeast(0), java.util.concurrent.TimeUnit.MILLISECONDS)
    }

    @Synchronized fun drainGroup(c: Context) {
        groupTimer?.cancel(false)
        groupTimer = null
        groupDue = Long.MAX_VALUE
        migrateLegacyPause(c)
        val p = prefs(c)
        val now = System.currentTimeMillis()
        val active = p.getString("bulk.active", null)
        if (active != null) {
            val started = p.getLong("bulk.activeAt", now)
            val activeParts = p.getInt("parts:$active", 1)
            if (BulkQueuePolicy.gateExpired(started, now, activeParts)) {
                val old = status(c, active)
                if (BulkQueuePolicy.releaseWithoutOutcome(old)) {
                    // Crashed before dispatch removed the queued item, or it was cancelled
                    // in that state: no radio attempt exists, so just open the gate.
                    check(p.edit().remove("bulk.active").remove("bulk.activeAt")
                        .putLong("bulk.nextAt", now + BULK_GAP_MS).commit())
                    val earliest = p.all.entries.filter {
                        it.key.startsWith("group:") && it.value is Long
                    }.map { it.value as Long }.minOrNull()
                    if (earliest != null) scheduleGroup(c, maxOf(earliest, now + BULK_GAP_MS))
                    syncService(c)
                } else {
                    val outcome = BulkQueuePolicy.afterTimeout(old)
                    if (outcome != old) check(p.edit().putString("status:$active", outcome).commit())
                    if (outcome == "send_unconfirmed" && isDefault(c)) {
                        p.getString("row:$active", null)?.let { row ->
                            runCatching {
                                c.contentResolver.update(Uri.parse(row),
                                    ContentValues().apply { put("status", Telephony.TextBasedSmsColumns.STATUS_NONE) },
                                    null, null)
                            }
                        }
                    }
                    // A missing acknowledgement is NOT proof of failure; do
                    // not retry this attempted message or call it delivered.
                    bulkReceipt(c, active, outcome)
                }
            } else {
                scheduleGroup(c, started + BulkQueuePolicy.ackTimeoutMs(activeParts))
            }
            return
        }

        // resumeBulk() arms the queue again.
        if (p.getBoolean("bulk.userPaused", false)) { syncService(c); return }
        val rows = p.all.entries.filter { it.key.startsWith("group:") && it.value is Long }
            .sortedBy { it.value as Long }
        val first = rows.firstOrNull()
        if (first == null) { syncService(c); return }
        val due = maxOf(first.value as Long,
            BulkQueuePolicy.saneNextAt(p.getLong("bulk.nextAt", 0L), now))
        if (due > now) { scheduleGroup(c, due); return }
        val id = first.key.removePrefix("group:")
        val raw = p.getString("queue:$id", null)
        if (raw == null) {
            // A stale queue index must not stall the next recipient.
            check(p.edit().remove("group:$id")
                .putString("status:$id", "queue_unreadable").commit())
            val after = rows.drop(1).firstOrNull()?.value as? Long
            if (after != null) scheduleGroup(c, maxOf(after, now + BULK_GAP_MS))
            return
        }
        // The first recipient of a scheduled broadcast opens a new run with its own counters.
        if (p.getBoolean("bulk.runOver", false)) resetRun(p)
        val quiet = quietEnd(c, now)
        if (quiet > now && p.getLong("bulk.quietSkip", 0L) != quiet) {
            check(p.edit().putLong("bulk.holdUntil", quiet).remove("bulk.reason").commit())
            scheduleGroup(c, quiet)
            syncService(c)
            return
        }
        val stored = runCatching { JSONObject(SecureVault.decryptQueue(raw)) }.getOrNull()
        if (stored != null && now - p.getLong("bulk.lateOkAt", 0L) > BulkQueuePolicy.SCHEDULE_LATE_LIMIT_MS &&
            BulkQueuePolicy.scheduleExpired(
                stored.optBoolean("scheduled"), stored.optLong("due"), now)) {
            expireScheduled(c, rows.map { it.key.removePrefix("group:") }, now)
            return
        }
        val accessProblem = when {
            !isDefault(c) -> "پیام‌یار باید پیامک‌رسان پیش‌فرض باشد."
            ContextCompat.checkSelfPermission(c, Manifest.permission.SEND_SMS) !=
                PackageManager.PERMISSION_GRANTED -> "مجوز ارسال پیامک غیرفعال شده است."
            android.provider.Settings.Global.getInt(c.contentResolver,
                android.provider.Settings.Global.AIRPLANE_MODE_ON, 0) == 1 -> "گوشی در حالت پرواز است."
            else -> {
                val savedSim = runCatching { stored?.getInt("sim") }.getOrNull()
                // Let dispatch explicitly mark an unreadable encrypted payload.
                if (savedSim == null) null else {
                    val failure = runCatching { resolveSubscription(c, savedSim) }.exceptionOrNull()
                    if (failure == null) null
                    else failure.message ?: "سیم‌کارت انتخاب‌شده در دسترس نیست."
                }
            }
        }
        if (accessProblem != null) {
            // Do not consume hundreds of messages while the phone is offline
            // from the default-SMS role or has lost its selected SIM/permission.
            // Recheck periodically, without attempting a single SMS.
            val recheck = now + BulkQueuePolicy.PREFLIGHT_RECHECK_MS
            check(p.edit().putString("bulk.reason", accessProblem)
                .putLong("bulk.nextAt", recheck).commit())
            scheduleGroup(c.applicationContext, recheck)
            syncService(c.applicationContext)
            return
        }
        // Commit the in-flight gate before calling Android's SMS API. An app
        // crash cannot cause this same message to be sent automatically twice.
        check(p.edit().putString("bulk.active", id).putLong("bulk.activeAt", now)
            .putBoolean("bulkid:$id", true).remove("bulk.reason").remove("bulk.holdUntil").commit())
        scheduleGroup(c, now + BULK_ACK_TIMEOUT_MS)
        dispatch(c, id)
        val state = status(c, id)
        // Dispatch can fail locally before any modem callbacks exist. Modem
        // failures release the gate through receipt only after all parts settle.
        if (BulkQueuePolicy.isSettled(state)) bulkReceipt(c, id, state)
        else syncService(c)
    }

    /** Moves recipients of an overdue scheduled broadcast to "ارسال‌نشده‌ها" for the user to decide. */
    private fun expireScheduled(c: Context, ids: List<String>, now: Long) {
        val p = prefs(c)
        var expired = 0
        for (id in ids) {
            val item = runCatching { JSONObject(SecureVault.decryptQueue(p.getString("queue:$id", "")!!)) }
                .getOrNull() ?: continue
            if (!BulkQueuePolicy.scheduleExpired(item.optBoolean("scheduled"), item.optLong("due"), now)) continue
            check(p.edit().remove("queue:$id").remove("group:$id")
                .putString("status:$id", "send_failed:زمان ارسال گذشت و پیام فرستاده نشد.").commit())
            recordFailed(c, item.optString("to"), item.optString("body"), item.optLong("groupTime", now))
            expired++
        }
        if (expired > 0) notify(c, 5, "پیام زمان‌گذشته ارسال نشد",
            "$expired پیام گروهی بیش از یک روز از زمانش گذشته بود. متن آن در «ارسال‌نشده‌ها» است.")
        groupDues(p).minOrNull()?.let { scheduleGroup(c, maxOf(it, now + BULK_GAP_MS)) }
        syncService(c)
    }

    /** Why a send failed, by SMS row id; only for sends this app still remembers. */
    fun failureReasons(c: Context): Map<String, String> {
        val all = prefs(c).all
        return all.entries.filter { it.key.startsWith("status:") }.mapNotNull { (key, value) ->
            val reason = (value as? String)?.takeIf { it.startsWith("send_failed:") }?.substringAfter(':')
            val row = (all["row:" + key.removePrefix("status:")] as? String)?.substringAfterLast('/')
            if (reason.isNullOrBlank() || row.isNullOrBlank()) null else row to reason
        }.toMap()
    }

    fun receiveAlarm(c: Context, id: String) {
        if (id == GROUP_WAKE) drainGroup(c) else dispatch(c, id)
    }

    private fun alarmIntent(c: Context, id: String) = PendingIntent.getBroadcast(c, 0,
        Intent(c, QueueReceiver::class.java).setData(Uri.parse("payamyar:queue/$id")).putExtra("id", id),
        PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
    private fun arm(c: Context, id: String, due: Long) {
        val alarms = c.getSystemService(AlarmManager::class.java)
        // Exact alarm keeps the 5 s undo window honest when the app is in the background.
        // Android 12+ may deny exact alarms (default on Android 14); then fall back to an inexact one.
        try {
            if (Build.VERSION.SDK_INT < 31 || alarms.canScheduleExactAlarms())
                alarms.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, due, alarmIntent(c, id))
            else alarms.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, due, alarmIntent(c, id))
        } catch (_: SecurityException) {
            // Exact-alarm permission can be revoked between checking and scheduling.
            alarms.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, due, alarmIntent(c, id))
        }
    }
    const val ACTION_DRAIN = "ir.honarmardomi.payamyar.DRAIN_INCOMING"
    private fun incomingDir(c: Context) = java.io.File(c.filesDir, "incoming_sms")
    fun hasPendingIncoming(c: Context) = incomingDir(c).listFiles()?.any { it.extension == "json" } == true
    /** Retry saved incoming SMS that could not be written to the provider, without needing the app to open. */
    fun scheduleDrain(c: Context, delayMs: Long) {
        val intent = PendingIntent.getBroadcast(c, 1, Intent(c, QueueReceiver::class.java).setAction(ACTION_DRAIN),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        c.getSystemService(AlarmManager::class.java)
            .setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, System.currentTimeMillis() + delayMs, intent)
    }
    fun drainAndReschedule(c: Context, retryMs: Long) {
        if (!isDefault(c)) return
        drainIncoming(c)
        if (hasPendingIncoming(c)) scheduleDrain(c, retryMs)
    }
    /** Reuse one queue id and one alarm, never enqueue a second copy during an edit. */
    @Synchronized fun revise(c: Context, id: String, body: String, due: Long, sim: Int): Boolean {
        requireDefault(c)
        val now = System.currentTimeMillis()
        val p = prefs(c)
        if (p.contains("group:$id") || status(c,id)!="queued") return false
        val old = p.getString("queue:$id",null) ?: return false
        val item = JSONObject(SecureVault.decryptQueue(old))
        if (item.getLong("due") <= now || !item.optBoolean("scheduled")) return false
        require(body.isNotBlank() && body.length<=2000)
        require(due==0L || due-now in 5000L..2592000000L)
        val whenMs = if (due==0L) now else due
        val selected = resolveSubscription(c, if(sim>=0) sim else item.getInt("sim"))
        item.put("body",body).put("sim",selected).put("due",whenMs).put("scheduled",due!=0L)
        val sealedItem = SecureVault.encryptQueue(item.toString())
        arm(c,id,whenMs)
        if(!p.edit().putString("queue:$id",sealedItem).commit()){
            p.edit().putString("queue:$id",old).commit()
            arm(c,id,JSONObject(SecureVault.decryptQueue(old)).getLong("due"))
            return false
        }
        if (due==0L) runCatching { startShortTimer(c.applicationContext,id,0) }
        return true
    }

    @Synchronized fun cancel(c: Context, id: String): Boolean {
        if (status(c, id) != "queued") return false
        val item = runCatching { JSONObject(SecureVault.decryptQueue(prefs(c).getString("queue:$id", "{}")!!)) }.getOrNull() ?: return false
        if (System.currentTimeMillis() >= item.optLong("due") &&
            !prefs(c).contains("group:$id")) return false
        prefs(c).edit().remove("queue:$id").remove("group:$id").putString("status:$id", "cancelled").commit()
        c.getSystemService(AlarmManager::class.java).cancel(alarmIntent(c, id))
        syncService(c.applicationContext)
        return true
    }
    /** Removes bookkeeping of finished sends so the preferences file does not grow forever. */
    @Synchronized fun prune(c: Context, keep: Int = 600) {
        val p = prefs(c)
        val all = p.all
        val now = System.currentTimeMillis()
        fun age(id: String) = (all["t:$id"] as? Long) ?: 0L // missing (pre-upgrade) = oldest
        // Only terminal states. Dropping "queued"/"pending" (in-flight) would lose the row:
        // link and leave the provider row stuck in the outbox. "send_unconfirmed" may still
        // get its radio callback, so it is kept for a day.
        fun terminal(id: String, s: String) = s == "delivered" || s == "delivery_failed" ||
            s == "accepted_by_radio" || s.startsWith("send_failed") || s.startsWith("cancelled") ||
            s == "queue_unreadable" || (s == "send_unconfirmed" && now - age(id) > 24L * 60 * 60 * 1000)
        val finished = all.entries.filter { it.key.startsWith("status:") }
            .map { it.key.removePrefix("status:") to ((it.value as? String) ?: "") }
            .filter { (id, s) -> all["bulk.active"] != id &&
                !all.containsKey("queue:$id") && terminal(id, s) }
            .map { it.first }
            .sortedBy { age(it) } // oldest first, not HashMap order
        if (finished.size <= keep) return
        val edit = p.edit()
        finished.take(finished.size - keep).forEach { id ->
            listOf("sentTime:$id","deliveryTime:$id","status:$id", "row:$id", "notified:$id", "acks:$id:true", "acks:$id:false",
                "ok:$id:true", "ok:$id:false", "parts:$id", "t:$id", "uc:$id", "bulkid:$id").forEach { edit.remove(it) }
        }
        edit.apply()
    }
    /** Re-arm persisted bulk sends when the app starts, without replaying any
     * ambiguous radio attempt or altering unrelated scheduled SMS. */
    @Synchronized fun recoverBulk(c: Context) {
        migrateLegacyPause(c)
        val p = prefs(c)
        val now = System.currentTimeMillis()
        // Also called after the quiet hours were changed: they are checked again right away.
        p.edit().remove("bulk.holdUntil").commit()
        val active = p.getString("bulk.active", null)
        if (active != null) {
            scheduleGroup(c.applicationContext, maxOf(now, minOf(now, p.getLong("bulk.activeAt", now)) +
                BulkQueuePolicy.ackTimeoutMs(p.getInt("parts:$active", 1))))
            syncService(c.applicationContext)
            return
        }
        val first = p.all.entries.filter { it.key.startsWith("group:") && it.value is Long }
            .map { it.value as Long }.minOrNull()
        if (first != null) scheduleGroup(c.applicationContext,
            maxOf(now, first, BulkQueuePolicy.saneNextAt(p.getLong("bulk.nextAt", 0L), now)))
        syncService(c.applicationContext)
    }

    /** Keeps a never-attempted text visible under "ارسال‌نشده‌ها" instead of losing it. */
    fun recordFailed(c: Context, address: String, body: String, time: Long = System.currentTimeMillis()): Boolean {
        if (!isDefault(c) || address.isBlank() || body.isBlank()) return false
        return runCatching {
            c.contentResolver.insert(Telephony.Sms.CONTENT_URI, ContentValues().apply {
                put("address", address); put("body", body); put("date", time)
                put("read", 1); put("seen", 1); put("type", 5); put("status", 64)
                put("thread_id", Telephony.Threads.getOrCreateThreadId(c, address))
            }) != null
        }.getOrDefault(false)
    }

    /** A single send whose radio callback never came must not show "sending" forever.
     * It becomes "unconfirmed" (not failed, never retried); a late callback still wins. */
    @Synchronized fun settleStale(c: Context) {
        val p = prefs(c)
        val now = System.currentTimeMillis()
        val all = p.all
        all.entries.filter { it.key.startsWith("status:") && it.value == "pending" }.forEach { entry ->
            val id = entry.key.removePrefix("status:")
            if (all["bulk.active"] == id) return@forEach // the bulk gate has its own timeout
            if (!BulkQueuePolicy.staleAttempt((all["t:$id"] as? Long) ?: 0L, now)) return@forEach
            p.edit().putString("status:$id", "send_unconfirmed").commit()
            val row = all["row:$id"] as? String
            if (row != null && isDefault(c)) runCatching {
                c.contentResolver.update(Uri.parse(row), ContentValues().apply {
                    put("status", Telephony.TextBasedSmsColumns.STATUS_NONE) }, null, null)
            }
        }
    }

    /** Runs when the app opens. A force-stop deletes every alarm, which used to leave
     * single and scheduled messages "queued" forever. */
    @Synchronized fun resume(c: Context) {
        recoverBulk(c)
        settleStale(c)
        // Without the SMS role nothing can be sent or recorded; keep the queue intact.
        if (isDefault(c)) recoverSingles(c, afterBoot = false)
        prune(c)
    }

    private fun recoverSingles(c: Context, afterBoot: Boolean) {
        val now = System.currentTimeMillis()
        val p = prefs(c)
        var expired = 0
        p.all.keys.filter { it.startsWith("queue:") }.forEach { key ->
            val id = key.removePrefix("queue:")
            if (p.contains("group:$id")) return@forEach
            val entry = runCatching { JSONObject(SecureVault.decryptQueue(p.getString(key, "{}")!!)) }.getOrNull()
            if (entry == null) {
                p.edit().remove(key).putString("status:$id", "cancelled_after_restart").commit()
                return@forEach
            }
            val due = entry.optLong("due")
            when (BulkQueuePolicy.recoverSingle(due, now, entry.optBoolean("scheduled"), afterBoot)) {
                BulkQueuePolicy.Recovery.ARM -> arm(c, id, due)
                BulkQueuePolicy.Recovery.SEND -> dispatch(c, id)
                BulkQueuePolicy.Recovery.EXPIRE -> {
                    p.edit().remove(key).putString("status:$id",
                        "send_failed:زمان ارسال گذشت و پیام فرستاده نشد.").commit()
                    recordFailed(c, entry.optString("to"), entry.optString("body"))
                    expired++
                }
            }
        }
        if (expired > 0) notify(c, 5, "پیام زمان‌گذشته ارسال نشد",
            "$expired پیام در زمان خود ارسال نشد. متن آن در «ارسال‌نشده‌ها» است تا اگر خواستید دوباره بفرستید.")
    }

    /** After reboot: restore future scheduled sends. Never duplicate an ambiguous in-flight SMS.
     * The paced bulk queue persists separately and survives an app/process restart. */
    @Synchronized fun recover(c: Context) {
        settleStale(c)
        if (isDefault(c)) recoverSingles(c, afterBoot = true)
        recoverBulk(c)
    }
    /** Read native queued messages so their scheduled state remains visible after app restart. */
    fun receiptTimes(c:Context,rowId:Long):Map<String,Long>{
        val snap = prefs(c).all
        val id = snap.entries.firstOrNull { it.key.startsWith("row:") &&
            (it.value as? String)?.substringAfterLast('/') == rowId.toString() }?.key?.removePrefix("row:") ?: return emptyMap()
        return mapOf("sent" to (snap["sentTime:$id"] as? Long ?: 0L),
            "delivered" to (snap["deliveryTime:$id"] as? Long ?: 0L))
    }

    fun pending(c: Context): List<Map<String, Any>> {
        // Works on a snapshot, outside the lock: decrypting hundreds of rows at startup must
        // not hold back the inbox.
        val all = prefs(c).all
        return all.entries.filter { it.key.startsWith("queue:") }.mapNotNull { (key, value) ->
            val id = key.removePrefix("queue:")
            if (all["status:$id"] != "queued" || value !is String) return@mapNotNull null
            try {
                val item = JSONObject(SecureVault.decryptQueue(value))
                mapOf("id" to id, "to" to item.getString("to"), "body" to item.getString("body"),
                    "due" to item.getLong("due"), "scheduled" to item.optBoolean("scheduled"),
                    "bulk" to all.containsKey("group:$id"))
            } catch (_: Exception) { null }
        }.sortedBy { it["due"] as Long }
    }
    @Synchronized fun dispatch(c: Context, id: String) {
        val raw = prefs(c).getString("queue:$id", null) ?: return
        if (status(c, id) != "queued") return
        val item = try {
            JSONObject(SecureVault.decryptQueue(raw))
        } catch (_: Exception) {
            // A missing Keystore key or tampered queue must never send an SMS.
            prefs(c).edit().remove("queue:$id").remove("group:$id").putString("status:$id", "queue_unreadable").commit()
            return
        }
        if (System.currentTimeMillis() < item.getLong("due")) { arm(c, id, item.getLong("due")); return }
        // Commit before the radio call: never automatically retry an ambiguous send.
        check(prefs(c).edit().remove("queue:$id").remove("group:$id").putString("status:$id", "pending")
            .putLong("t:$id", System.currentTimeMillis()).commit())
        if (prefs(c).getString("bulk.active", null) == id) {
            prefs(c).edit().putString("bulk.recipientSuffix", item.getString("to").takeLast(4)).apply()
        }
        var row: Uri? = null
        try {
            requireDefault(c)
            val selected = resolveSubscription(c, item.getInt("sim"))
            @Suppress("DEPRECATION")
            val manager = if (Build.VERSION.SDK_INT >= 31) c.getSystemService(SmsManager::class.java).createForSubscriptionId(selected)
                else SmsManager.getSmsManagerForSubscriptionId(selected)
            val parts = manager.divideMessage(item.getString("body"))
            row = c.contentResolver.insert(Telephony.Sms.Outbox.CONTENT_URI, ContentValues().apply {
                put("address", item.getString("to")); put("body", item.getString("body"))
                put("date", item.optLong("groupTime", System.currentTimeMillis())); put("read", 1); put("type", 4); put("status", 32); put("sub_id", selected)
                put("thread_id", Telephony.Threads.getOrCreateThreadId(c, item.getString("to")))
            })
            check(row != null) { "ذخیره پیام ممکن نشد." }
            check(parts.isNotEmpty() && parts.size <= 255) { "تعداد بخش‌های پیامک نامعتبر است." }
            check(prefs(c).edit().putString("row:$id", row.toString())
                .putInt("parts:$id", parts.size).commit())
            fun callbacks(delivered: Boolean) = ArrayList(parts.indices.map { part ->
                PendingIntent.getBroadcast(c, 0, Intent(c, SendStatusReceiver::class.java)
                    .setData(Uri.parse("payamyar:status/$id/$delivered/$part"))
                    .putExtra("id", id).putExtra("part", part).putExtra("parts", parts.size).putExtra("delivered", delivered),
                    PendingIntent.FLAG_UPDATE_CURRENT or (if (delivered && Build.VERSION.SDK_INT >= 31) PendingIntent.FLAG_MUTABLE else if (delivered) 0 else PendingIntent.FLAG_IMMUTABLE))
            })
            if (parts.size == 1) {
                manager.sendTextMessage(item.getString("to"), null, parts[0], callbacks(false)[0], callbacks(true)[0])
            } else {
                manager.sendMultipartTextMessage(item.getString("to"), null, parts, callbacks(false), callbacks(true))
            }
            // Bookkeeping only: an error here must never mark an already sent SMS as failed.
            val app = c.applicationContext
            runCatching {
                groupWorker.schedule(Runnable {
                    // Avoid copying the entire history for every successful send.
                    if (status(app, id) == "pending") runCatching { settleStale(app) }
                },
                    BulkQueuePolicy.STALE_ATTEMPT_MS + 1_000L, java.util.concurrent.TimeUnit.MILLISECONDS)
            }
        } catch (e: Exception) {
            val reason = (e.message ?: e.javaClass.simpleName).take(180)
            prefs(c).edit().putString("status:$id", "send_failed:$reason").commit()
            if (row != null && isDefault(c)) runCatching {
                c.contentResolver.update(row, ContentValues().apply { put("type", 5); put("status", 64) }, null, null)
            }
            // The SIM/permission check failed before a provider row existed: keep the text.
            else if (row == null) recordFailed(c, item.getString("to"), item.getString("body"),
                item.optLong("groupTime", System.currentTimeMillis()))
            if (!prefs(c).getBoolean("bulkid:$id", false))
                notify(c, id.hashCode(), "ارسال پیامک انجام نشد", "پیام‌یار را باز کنید و وضعیت سیم‌کارت و مجوزها را بررسی کنید.")
        }
    }
    @Synchronized fun receipt(c: Context, intent: Intent, code: Int) {
        val id = intent.getStringExtra("id") ?: return
        val delivered = intent.getBooleanExtra("delivered", false)
        var deliveryFailure = false
        if (delivered) {
            val pdu = intent.getByteArrayExtra("pdu") ?: return
            @Suppress("DEPRECATION")
            val report = intent.getStringExtra("format")?.let { android.telephony.SmsMessage.createFromPdu(pdu, it) }
                ?: android.telephony.SmsMessage.createFromPdu(pdu)
            val reportStatus = report?.status ?: return
            deliveryFailure = deliveryReportFailure(reportStatus, intent.getStringExtra("format")) ?: return
        }
        val count = intent.getIntExtra("parts", 0)
        val part = intent.getIntExtra("part", -1)
        if (count !in 1..255 || part !in 0 until count ||
            intent.dataString != "payamyar:status/$id/$delivered/$part") return
        val preferences = prefs(c)
        val previous = status(c, id)
        if (previous == "unknown" || previous == "queued" ||
            previous == "queue_unreadable" || previous.startsWith("cancelled")) return
        // Callbacks issued by 3.0.23 have the same identity URI but no stored part count.
        if (preferences.getInt("parts:$id", count) != count) return
        val partKey = part.toString()
        val ackKey = "acks:$id:$delivered"
        val okKey = "ok:$id:$delivered"
        val acks = preferences.getStringSet(ackKey, emptySet())!!.toMutableSet()
        val accepted = preferences.getStringSet(okKey, emptySet())!!.toMutableSet()
        val first = acks.add(partKey)
        if (!delivered && !first &&
            !BulkQueuePolicy.acceptCorrection(previous, code, partKey in accepted)) return
        if (if (delivered) !deliveryFailure else code == Activity.RESULT_OK) {
            accepted.add(partKey)
        }
        // Each segment has an independent sent callback and an optional delivery report.
        // A single delivered segment is NOT proof that the whole multipart SMS arrived.
        // RESULT_CANCELED (0) is an ambiguous vendor callback, not a confirmed failure.
        val next = when {
            previous == "delivered" -> previous
            delivered && deliveryFailure -> "delivery_failed"
            delivered && accepted.size == count -> "delivered"
            delivered -> previous
            else -> BulkQueuePolicy.sentStatus(previous, code, acks.size,
                accepted.size, count, SmsSendDiagnostic.describe(code))
        }
        check(preferences.edit().putStringSet(ackKey, acks).putStringSet(okKey, accepted)
            .putString("status:$id", next).commit())
        if (next != previous) {
            settleLate(preferences, id, next)
            val at = System.currentTimeMillis()
            val edit = preferences.edit()
            if (BulkQueuePolicy.isAccepted(next) && !preferences.contains("sentTime:$id")) edit.putLong("sentTime:$id", at)
            if(next=="delivered") edit.putLong("deliveryTime:$id", at)
            edit.apply()
        }
        // Sent callbacks release the next queued recipient; delivery reports
        // may arrive hours later and cannot safely be used as a throughput gate.
        if (!delivered && BulkQueuePolicy.canAdvanceAfterSent(next, acks.size, count)) {
            bulkReceipt(c, id, next)
        }
        val row = prefs(c).getString("row:$id", null)
        if (row != null && isDefault(c)) {
            val values = ContentValues()
            if (next.startsWith("send_failed")) { values.put("type", 5); values.put("status", 64) }
            else if (next == "accepted_by_radio" || next == "delivered" || next == "delivery_failed") {
                values.put("type", 2); values.put("status", if (next == "delivered") 0 else if (next == "delivery_failed") 64 else 32)
            }
            else if (!delivered && next == "send_unconfirmed" && acks.size == count) {
                values.put("status", Telephony.TextBasedSmsColumns.STATUS_NONE)
            }
            if (values.size() > 0) runCatching {
                c.contentResolver.update(Uri.parse(row), values, null, null)
            }
        }
        // A broadcast has its own progress notification and one summary at the end.
        if (preferences.getBoolean("bulkid:$id", false)) return
        if ((next == "accepted_by_radio" || next == "delivered") && !prefs(c).getBoolean("notified:$id", false)) {
            prefs(c).edit().putBoolean("notified:$id", true).apply()
            Notifier.sent(c, id)
        }
        if (next.startsWith("send_failed") && next != previous)
            notify(c, id.hashCode(), "ارسال پیامک ناموفق بود",
                next.substringAfter(':', "شبکه ارسال را رد کرد؛ سیم‌کارت و وضعیت پیام را بررسی کنید."))
        else if (next == "delivered" && previous.startsWith("send_failed"))
            c.getSystemService(NotificationManager::class.java).cancel(id.hashCode())
    }
    private fun storeIncoming(c: Context, item: JSONObject) {
        val address = item.getString("address")
        val body = item.getString("body")
        val sent = item.getLong("sent")
        val sim = item.getInt("sim")
        // Retry a saved journal after provider errors without duplicating a completed insert.
        var exists = false
        c.contentResolver.query(Telephony.Sms.Inbox.CONTENT_URI, arrayOf("_id"),
            "address = ? AND body = ? AND date_sent = ? AND sub_id = ?",
            arrayOf(address, body, sent.toString(), sim.toString()), null)?.use { exists = it.moveToFirst() }
        if (!exists) {
            val uri = c.contentResolver.insert(Telephony.Sms.Inbox.CONTENT_URI, ContentValues().apply {
                put("address", address); put("body", body); put("date", item.getLong("received"))
                put("date_sent", sent); put("read", 0); put("seen", 0); put("sub_id", sim)
                put("thread_id", Telephony.Threads.getOrCreateThreadId(c, address))
            })
            check(uri != null)
            runCatching { InboxWidget.refresh(c) }
            if (!quietRule(c,address,body)) {
                Notifier.incoming(c, address, contactName(c, address), body, item.getLong("received"))
            }
        }
    }
    private fun quietRule(c: Context,address: String,body: String): Boolean = runCatching {
        val rules = JSONObject(SecureVault.get(c,"rules5") ?: return false)
        fun norm(s:String) = s.lowercase().replace('ي','ی').replace('ك','ک').replace("‌","")
        fun number(s:String) = norm(s).replace(Regex("""[\s()-]"""),"")
            .replaceFirst(Regex("""^(?:\+98|0098)(?=9)"""),"0")
        val trusted = rules.getJSONArray("trusted")
        val keywords = rules.getJSONArray("keywords")
        val text = norm(body)
        (0 until trusted.length()).none { number(trusted.getString(it)) == number(address) } &&
            (0 until keywords.length()).any {
                val key = norm(keywords.getString(it))
                key.isNotEmpty() && text.contains(key)
            }
    }.getOrDefault(false)

    /** Separate from the send lock: opening the inbox never waits for the send queue. */
    private val incomingLock = Any()
    fun drainIncoming(c: Context): Unit = synchronized(incomingLock) {
        val dir = incomingDir(c)
        dir.listFiles()?.filter { it.extension == "json" }?.forEach { file ->
            try {
                val item = JSONObject(SecureVault.decryptQueue(file.readText()))
                storeIncoming(c, item)
                file.delete()
            } catch (_: Exception) {
                // Keep the private journal for retry on the next inbox refresh.
            }
        }
    }
    fun receive(c: Context, intent: Intent): Unit = synchronized(incomingLock) {
        val parts = Telephony.Sms.Intents.getMessagesFromIntent(intent)
        if (parts.isEmpty()) return@synchronized
        val item = JSONObject().put("address", parts[0].originatingAddress ?: "ناشناس")
            .put("body", parts.joinToString("") { it.messageBody ?: "" })
            .put("sent", parts[0].timestampMillis).put("received", System.currentTimeMillis())
            .put("sim", intent.getIntExtra("android.telephony.extra.SUBSCRIPTION_INDEX", intent.getIntExtra("subscription", -1)))
        val dir = incomingDir(c).apply { mkdirs() }
        val file = android.util.AtomicFile(java.io.File(dir, "${UUID.randomUUID()}.json"))
        val ciphertext = try { SecureVault.encryptIncoming(item.toString()) } catch (_: Exception) {
            // A temporarily unavailable Keystore must not prevent normal inbox delivery.
            storeIncoming(c, item)
            return@synchronized
        }
        val output = file.startWrite()
        try { output.write(ciphertext.toByteArray(Charsets.UTF_8)); file.finishWrite(output) }
        catch (e: Exception) { file.failWrite(output); throw e }
        drainIncoming(c)
        runCatching { LocalBox.reply(c,item.getString("address"),item.optInt("sim",-1)) }
        if (hasPendingIncoming(c)) scheduleDrain(c, 60_000)
    }
    fun mutate(c: Context, ids: List<Number>, delete: Boolean): Int {
        check(isDefault(c)) { "ابتدا پیام‌یار را پیامک‌رسان پیش‌فرض کنید." }
        require(ids.size <= 500)
        val bin = delete && SecureVault.get(c,"bin4")=="on"
        var affected = 0
        ids.forEach { id ->
            require(id.toLong() > 0)
            val uri = ContentUris.withAppendedId(Telephony.Sms.CONTENT_URI, id.toLong())
            affected += if (bin) { check(LocalBox.move(c,id.toLong(),false)); 1 } else if (delete) c.contentResolver.delete(uri, null, null) else c.contentResolver.update(uri,
                ContentValues().apply { put("read", 1); put("seen", 1) }, null, null)
        }
        runCatching { InboxWidget.refresh(c) }
        return affected
    }
    /** Resolve address book labels for incoming SMS in local and international form. */
    fun contactName(c: Context, address: String): String? {
        if (ContextCompat.checkSelfPermission(c, Manifest.permission.READ_CONTACTS) != PackageManager.PERMISSION_GRANTED) return null
        if (address.none { it.isDigit() }) return null
        val variants = linkedSetOf(address)
        val digits = buildString {
            for (ch in address) {
                val digit = Character.digit(ch, 10)
                if (digit >= 0) append(digit)
            }
        }
        val local = when {
            digits.length == 11 && digits.startsWith("09") -> digits
            digits.length == 12 && digits.startsWith("989") -> "0" + digits.takeLast(10)
            digits.length == 14 && digits.startsWith("00989") -> "0" + digits.takeLast(10)
            else -> null
        }
        if (local != null) {
            variants.add(local)
            variants.add("+98" + local.drop(1))
            variants.add("0098" + local.drop(1))
        }
        return try {
            for (number in variants) {
                val uri = Uri.withAppendedPath(android.provider.ContactsContract.PhoneLookup.CONTENT_FILTER_URI, Uri.encode(number))
                c.contentResolver.query(uri, arrayOf(android.provider.ContactsContract.PhoneLookup.DISPLAY_NAME), null, null, null)?.use {
                    if (it.moveToFirst()) {
                        val name = it.getString(0)
                        if (!name.isNullOrBlank()) return name
                    }
                }
            }
            null
        } catch (_: Exception) { null }
    }
    fun notify(c: Context, id: Int, title: String, text: String) {
        val manager = c.getSystemService(NotificationManager::class.java)
        if (Build.VERSION.SDK_INT >= 26) manager.createNotificationChannel(NotificationChannel("alerts", "هشدارهای پیام‌یار", NotificationManager.IMPORTANCE_DEFAULT))
        if (Build.VERSION.SDK_INT >= 33 && ContextCompat.checkSelfPermission(c, Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) return
        val open = PendingIntent.getActivity(c, 0, Intent(c, MainActivity::class.java), PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        val n = NotificationCompat.Builder(c, "alerts").setSmallIcon(R.drawable.ic_stat_payamyar).setColor(0xFF087F81.toInt())
            .setContentTitle(title).setContentText(text).setStyle(NotificationCompat.BigTextStyle().bigText(text))
            .setContentIntent(open).setAutoCancel(true)
            .setVisibility(NotificationCompat.VISIBILITY_PRIVATE).build()
        NotificationManagerCompat.from(c).notify(id, n)
    }
}

class QueueReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val pending = goAsync()
        Thread {
            try {
                if (intent.action == SmsCore.ACTION_DRAIN) SmsCore.drainAndReschedule(context, 15 * 60_000L)
                else SmsCore.receiveAlarm(context, intent.getStringExtra("id") ?: "")
            } catch (_: Exception) {
            } finally { pending.finish() }
        }.start()
    }
}
class BootReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != Intent.ACTION_BOOT_COMPLETED) return
        val pending = goAsync()
        Thread {
            try {
                SmsCore.recover(context)
                try { Birthdays.run(context) } catch (_: Exception) { }
                try { Bills.run(context) } catch (_: Exception) { }
                SmsCore.prune(context)
                SmsCore.drainAndReschedule(context, 15 * 60_000L)
            } catch (_: Exception) {
            } finally { pending.finish() }
        }.start()
    }
}
class SendStatusReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        // goAsync() detaches the receiver's PendingResult. Reading resultCode
        // on the receiver afterwards turns even RESULT_OK into zero.
        val pending = goAsync()
        val code = pending.resultCode
        Thread { try { SmsCore.receipt(context, intent, code) } catch (_: Exception) { } finally { pending.finish() } }.start()
    }
}
class IncomingSmsReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != Telephony.Sms.Intents.SMS_DELIVER_ACTION || !SmsCore.isDefault(context)) return
        val pending = goAsync()
        Thread {
            try {
                SmsCore.receive(context, intent)
            } catch (_: Exception) {
                SmsCore.notify(context, 3, "خطا در ذخیره پیامک", "فضای ذخیره‌سازی و مجوزهای پیام‌یار را بررسی کنید.")
            } finally { pending.finish() }
        }.start()
    }
}
/** Preserve the carrier notification, never silently pretend MMS was downloaded. */
class MmsReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != Telephony.Sms.Intents.WAP_PUSH_DELIVER_ACTION) return
        if (!SmsCore.isDefault(context)) return
        val data = intent.getByteArrayExtra("data") ?: return
        if (data.size > 64 * 1024) return // A WAP push notification is tiny; ignore oversized payloads.
        val pending = goAsync()
        Thread {
            try {
                val dir = java.io.File(context.filesDir, "pending_mms").apply { mkdirs() }
                // Keep only the newest 50 notifications so private storage cannot grow without bound.
                dir.listFiles()?.sortedByDescending { it.lastModified() }?.drop(49)?.forEach { it.delete() }
                java.io.File(dir, "${System.currentTimeMillis()}.pdu").writeBytes(data)
                SmsCore.notify(context, 2, "پیام چندرسانه‌ای دریافت شد", "این نسخه MMS را دانلود نمی‌کند؛ برای دریافت از پیامک‌رسان قبلی استفاده کنید.")
            } catch (_: Exception) {
            } finally { pending.finish() }
        }.start()
    }
}
class RespondService : Service() {
    override fun onBind(intent: Intent?) = null
    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        // System phone app supplies the recipient and the explicitly chosen quick reply.
        // sms:/smsto: may carry several recipients separated by , or ; and a ?body= query.
        val recipients = intent?.data?.schemeSpecificPart.orEmpty().substringBefore('?')
            .split(',', ';').map { it.trim() }.filter { it.isNotEmpty() }.take(20)
        val body = intent?.getStringExtra(Intent.EXTRA_TEXT).orEmpty()
        Thread {
            try {
                // This service has no undo UI and its process may be frozen at once: send now.
                recipients.forEach { to ->
                    try { SmsCore.dispatch(this, SmsCore.queue(this, to, body, -1, 0)) }
                    catch (_: Exception) {
                        SmsCore.recordFailed(this, to, body)
                        SmsCore.notify(this, 4, "پاسخ ارسال نشد", "سیم‌کارت و مجوز پیامک را در پیام‌یار بررسی کنید.")
                    }
                }
            } finally { stopSelf(startId) }
        }.start()
        return START_NOT_STICKY
    }
}
