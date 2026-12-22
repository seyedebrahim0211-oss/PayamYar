package ir.honarmardomi.payamyar

import android.app.AlarmManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import org.json.JSONArray
import java.util.Calendar

internal object BillPolicy {
    const val HOUR = 9

    /** Days since 1970-01-01 of a calendar date, independent of time zone and daylight saving. */
    fun epochDay(year: Int, month: Int, day: Int): Long {
        val y = (if (month <= 2) year - 1 else year).toLong()
        val era = Math.floorDiv(y, 400L)
        val yearOfEra = y - era * 400
        val dayOfYear = (153 * (month + (if (month > 2) -3 else 9)) + 2) / 5 + day - 1
        return era * 146097 + yearOfEra * 365 + yearOfEra / 4 - yearOfEra / 100 + dayOfYear - 719468
    }

    fun parseDay(text: String): Long? {
        val m = Regex("^(\\d{4})-(\\d{2})-(\\d{2})$").find(text) ?: return null
        val (y, mo, d) = m.destructured
        return if (mo.toInt() in 1..12 && d.toInt() in 1..31) epochDay(y.toInt(), mo.toInt(), d.toInt()) else null
    }

    /** 1 = the day before, 0 = the due day, null = nothing to show now. */
    fun stage(due: Long, today: Long, hour: Int): Int? =
        if (hour < HOUR) null else (due - today).takeIf { it == 0L || it == 1L }?.toInt()
}

/** Reminders for instalments and bills found by lib/bill_logic.dart, also while the app is closed. */
object Bills {
    private const val KEY = "flutter.bills_v1"
    private const val STATE = "bill_state_v1"

    private class Item(val id: String, val title: String, val due: Long)

    private fun load(c: Context): List<Item> = try {
        val raw = c.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE).getString(KEY, null)
        if (raw.isNullOrBlank()) emptyList()
        else JSONArray(raw).let { a -> (0 until a.length()).mapNotNull { i ->
            val item = a.optJSONObject(i) ?: return@mapNotNull null
            val due = BillPolicy.parseDay(item.optString("due")) ?: return@mapNotNull null
            Item(item.optString("id"), item.optString("title"), due)
        } }
    } catch (_: Exception) { emptyList() }

    @Synchronized fun run(c: Context) {
        val now = Calendar.getInstance()
        val today = BillPolicy.epochDay(now.get(Calendar.YEAR), now.get(Calendar.MONTH) + 1, now.get(Calendar.DAY_OF_MONTH))
        val state = c.getSharedPreferences(STATE, Context.MODE_PRIVATE)
        val items = load(c)
        for (item in items) {
            val stage = BillPolicy.stage(item.due, today, now.get(Calendar.HOUR_OF_DAY)) ?: continue
            val key = "$stage:${item.id}"
            if (state.contains(key)) continue
            state.edit().putLong(key, item.due).commit()
            SmsCore.notify(c, 9100 + (item.id.hashCode() and 0x3FF),
                if (stage == 0) "امروز سررسید است" else "فردا سررسید است",
                "${item.title}. اگر پرداخت کرده‌اید، در «گزارش‌ها» آن را علامت بزنید.")
        }
        val old = state.all.filter { (it.value as? Long ?: 0L) < today - 30 }.keys
        if (old.isNotEmpty()) state.edit().apply { old.forEach { remove(it) } }.apply()
        schedule(c, now, items.any { it.due >= today })
    }

    private fun schedule(c: Context, now: Calendar, needed: Boolean) {
        val alarms = c.getSystemService(AlarmManager::class.java)
        val pending = PendingIntent.getBroadcast(c, 7008, Intent(c, BillReceiver::class.java),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        if (!needed) { alarms.cancel(pending); return }
        val next = (now.clone() as Calendar).apply {
            set(Calendar.HOUR_OF_DAY, BillPolicy.HOUR); set(Calendar.MINUTE, 0)
            set(Calendar.SECOND, 0); set(Calendar.MILLISECOND, 0)
            if (timeInMillis <= now.timeInMillis) add(Calendar.DAY_OF_YEAR, 1)
        }
        alarms.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, next.timeInMillis, pending)
    }
}

class BillReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val pending = goAsync()
        Thread {
            try { Bills.run(context) } catch (_: Exception) { } finally { pending.finish() }
        }.start()
    }
}
