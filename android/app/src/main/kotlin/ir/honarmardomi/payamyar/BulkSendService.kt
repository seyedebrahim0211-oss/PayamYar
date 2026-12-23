package ir.honarmardomi.payamyar

import android.app.*
import android.content.*
import android.content.pm.ServiceInfo
import android.os.*
import androidx.core.app.NotificationCompat
import androidx.core.content.ContextCompat

/**
 * Keeps the process alive while a broadcast the user confirmed is being sent.
 *
 * Without it Android freezes the app soon after the screen turns off, and every recipient then
 * waits for a throttled alarm (many minutes each). The queue itself stays in [SmsCore]: this
 * service only shows progress. If Android refuses to start it, the alarms still move the queue.
 */
class BulkSendService : Service() {
    data class Progress(val run: Boolean, val left: Int, val accepted: Int, val issues: Int, val reason: String)

    companion object {
        private const val CHANNEL = "bulk_send_v1"
        private const val ID = 900_020
        private const val PAUSE = "payamyar.PAUSE_BULK"
        private val main = Handler(Looper.getMainLooper())
        @Volatile private var instance: BulkSendService? = null
        @Volatile private var latest = Progress(false, 0, 0, 0, "")

        /** Safe from any thread; never blocks the send queue. */
        fun sync(c: Context, progress: Progress) {
            latest = progress
            if (instance != null) { main.post { instance?.show() }; return }
            if (!progress.run) return
            try {
                ContextCompat.startForegroundService(c, Intent(c, BulkSendService::class.java))
            } catch (_: RuntimeException) {
                // Started from the background without an exemption: exact alarms carry on.
            }
        }
    }

    private var lastStartId = 0
    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        instance = this
        if (Build.VERSION.SDK_INT >= 26) getSystemService(NotificationManager::class.java)
            .createNotificationChannel(NotificationChannel(CHANNEL, "پیشرفت ارسال گروهی", NotificationManager.IMPORTANCE_LOW))
        foreground()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        lastStartId = startId
        foreground()
        if (intent?.action == PAUSE) Thread { runCatching { SmsCore.pauseBulk(applicationContext) } }.start()
        show()
        // The stored queue re-arms its own alarm; a restart without an intent is not needed.
        return START_NOT_STICKY
    }

    override fun onDestroy() {
        if (instance === this) instance = null
        super.onDestroy()
    }

    private fun foreground() {
        try {
            if (Build.VERSION.SDK_INT >= 34) startForeground(ID, build(), ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE)
            else startForeground(ID, build())
        } catch (_: RuntimeException) { stopSelf() }
    }

    private fun show() {
        // stopSelf(id) is ignored when a newer start is already on its way.
        if (!latest.run) { stopSelf(lastStartId); return }
        runCatching { getSystemService(NotificationManager::class.java).notify(ID, build()) }
    }

    private fun build(): Notification {
        val p = latest
        val done = p.accepted + p.issues
        val total = done + p.left
        val flags = PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        val open = PendingIntent.getActivity(this, 0, Intent(this, MainActivity::class.java), flags)
        val pause = PendingIntent.getService(this, 1,
            Intent(this, BulkSendService::class.java).setAction(PAUSE), flags)
        // No name, number or message text: this can be visible on the lock screen.
        val text = if (p.reason.isNotEmpty()) p.reason
            else "$done از $total انجام شد" + (if (p.issues > 0) " • ${p.issues} ناموفق یا بدون پاسخ" else "")
        return NotificationCompat.Builder(this, CHANNEL)
            .setSmallIcon(R.drawable.ic_stat_payamyar).setColor(0xFF087F81.toInt())
            .setContentTitle(if (p.reason.isNotEmpty()) "ارسال گروهی منتظر است" else "در حال ارسال پیام گروهی")
            .setContentText(text).setProgress(total.coerceAtLeast(1), done, total == 0)
            .setContentIntent(open).setOngoing(true).setOnlyAlertOnce(true).setSilent(true)
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .setCategory(NotificationCompat.CATEGORY_PROGRESS)
            .setForegroundServiceBehavior(NotificationCompat.FOREGROUND_SERVICE_IMMEDIATE)
            .addAction(0, "توقف موقت", pause).build()
    }
}
