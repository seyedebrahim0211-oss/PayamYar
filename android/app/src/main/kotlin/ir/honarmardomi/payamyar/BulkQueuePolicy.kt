package ir.honarmardomi.payamyar

/**
 * Conservative pacing for user-approved bulk SMS.
 *
 * A radio SENT callback proves only that Android accepted the attempt, not that
 * the recipient received it. Unknown and failed attempts are never re-enqueued
 * automatically: only the untouched recipients continue after a cooldown.
 */
internal object BulkQueuePolicy {
    /** Rest after one recipient settled, before the next one is tried. */
    const val GAP_MS = 1_000L
    /** How long a one-part SMS may wait for Android's SENT callback. */
    const val ACK_TIMEOUT_MS = 30_000L
    private const val ACK_PER_EXTRA_PART_MS = 5_000L
    private const val ACK_LIMIT_MS = 90_000L
    /**
     * Android counts SMS *parts* per app (about 30 a minute) and then stops the queue behind a
     * system dialog. A long Persian text is several parts, so the pace follows parts, not
     * messages: 24 a minute, spread evenly so no 60-second span can exceed it.
     */
    const val PARTS_PER_MINUTE = 24
    const val PART_INTERVAL_MS = 60_000L / PARTS_PER_MINUTE
    const val PREFLIGHT_RECHECK_MS = 60_000L

    fun isAccepted(status: String): Boolean =
        status == "accepted_by_radio" || status == "delivered"

    fun isSettled(status: String): Boolean =
        isAccepted(status) || status == "send_unconfirmed" ||
            status == "queue_unreadable" || status.startsWith("send_failed") ||
            status == "delivery_failed"

    fun canAdvanceAfterSent(status: String, callbacks: Int, parts: Int): Boolean =
        callbacks == parts && isSettled(status)

    fun afterTimeout(status: String): String =
        if (status == "pending") "send_unconfirmed" else status

    fun ackTimeoutMs(parts: Int): Long =
        (ACK_TIMEOUT_MS + (parts.coerceAtLeast(1) - 1) * ACK_PER_EXTRA_PART_MS)
            .coerceAtMost(ACK_LIMIT_MS)

    /**
     * Rest after an outcome. A missing callback is not a network failure (many phones simply
     * never report), so it costs seconds. Real failures back off up to two minutes, which
     * still prevents an outage from draining 500 recipients.
     */
    fun nextDelayMs(status: String, consecutiveIssues: Int): Long {
        if (isAccepted(status)) return GAP_MS
        val exponent = (consecutiveIssues - 1).coerceIn(0, 5)
        return if (status == "send_unconfirmed") (3_000L shl exponent).coerceAtMost(15_000L)
            else (10_000L shl exponent).coerceAtMost(2 * 60_000L)
    }

    /** Earliest next attempt: the rest above, and never faster than the per-part pace. */
    fun nextAttemptAt(status: String, consecutiveIssues: Int, attemptedAt: Long,
                      now: Long, parts: Int): Long =
        maxOf(now + nextDelayMs(status, consecutiveIssues),
            minOf(attemptedAt, now) + parts.coerceIn(1, 255) * PART_INTERVAL_MS)

    /** Rough remaining time shown to the user; a radio round trip takes about three seconds. */
    fun estimateMs(queued: Int, parts: Int): Long =
        queued.coerceAtLeast(0) * maxOf(3_000L + GAP_MS, parts.coerceIn(1, 255) * PART_INTERVAL_MS)

    // A definitive callback can supersede an ambiguous zero for the same
    // part. Never count the part twice or downgrade an acknowledged part.
    fun acceptCorrection(previous: String, code: Int, alreadyAccepted: Boolean) =
        !alreadyAccepted && code != 0 && (previous == "pending" || previous == "send_unconfirmed")

    /**
     * Pure classification of Android's SENT callback across 1..255 SMS parts.
     * -1 is Activity.RESULT_OK; 0 is Activity.RESULT_CANCELED (ambiguous).
     * Network delivery receipts are interpreted separately.
     */
    fun sentStatus(previous: String, resultCode: Int, callbacks: Int,
                   accepted: Int, parts: Int, diagnostic: String): String = when {
        previous == "delivered" || previous == "accepted_by_radio" -> previous
        previous.startsWith("send_failed") || previous == "delivery_failed" -> previous
        resultCode != -1 && resultCode != 0 -> "send_failed:$diagnostic"
        callbacks < parts -> if (resultCode == 0 && previous == "pending")
            "send_unconfirmed" else previous
        accepted == parts -> "accepted_by_radio"
        else -> "send_unconfirmed"
    }

    /** A clock moved backwards must not keep the gate closed until that time returns. */
    fun gateExpired(startedAt: Long, now: Long, parts: Int = 1): Boolean =
        startedAt > now || now - startedAt >= ackTimeoutMs(parts)

    /** Anything beyond ten minutes is a clock change, not a legitimate pause. */
    fun saneNextAt(nextAt: Long, now: Long): Long =
        if (nextAt > now + 10 * 60_000L) now else nextAt

    /** True when the gate holds a message that was never attempted or was cancelled.
     *  Waiting for a radio outcome there would stall every remaining recipient. */
    fun releaseWithoutOutcome(status: String): Boolean =
        status == "queued" || !isSettled(afterTimeout(status))

    const val STALE_ATTEMPT_MS = 120_000L
    fun staleAttempt(attemptedAt: Long, now: Long): Boolean =
        attemptedAt > now || now - attemptedAt >= STALE_ATTEMPT_MS

    /** Recipients due later than this belong to a scheduled broadcast, not to the running one. */
    const val RUN_GAP_MS = 90_000L
    fun belongsToRun(due: Long, now: Long): Boolean = due <= now + RUN_GAP_MS

    /**
     * End of the user's no-sending window as a time, or 0 outside it. Rounded to the minute, so
     * every check inside one night gives the same value. Equal start and end mean "never quiet".
     */
    fun quietEnd(now: Long, minuteOfDay: Int, start: Int, end: Int): Long {
        val quiet = if (start <= end) minuteOfDay in start until end else minuteOfDay >= start || minuteOfDay < end
        if (!quiet) return 0L
        val left = (end - minuteOfDay + 1440) % 1440
        return (now / 60_000L + left) * 60_000L
    }

    /** A scheduled broadcast found a day late (phone was off) is handed back, not sent silently. */
    const val SCHEDULE_LATE_LIMIT_MS = 24 * 60 * 60_000L
    fun scheduleExpired(scheduled: Boolean, due: Long, now: Long): Boolean =
        scheduled && now - due > SCHEDULE_LATE_LIMIT_MS

    enum class Recovery { ARM, SEND, EXPIRE }
    const val LATE_SEND_LIMIT_MS = 60 * 60_000L

    /** Single message found in the durable queue after a restart. A late one is sent only
     *  while it is still timely; an old one is handed back to the user, never sent silently. */
    fun recoverSingle(due: Long, now: Long, scheduled: Boolean, afterBoot: Boolean): Recovery = when {
        afterBoot -> if (scheduled && due > now + 5_000L) Recovery.ARM else Recovery.EXPIRE
        due > now -> Recovery.ARM
        now - due <= LATE_SEND_LIMIT_MS -> Recovery.SEND
        else -> Recovery.EXPIRE
    }

    /** None of these statuses authorize a retry of the *same* attempted SMS. */
    fun canAutomaticallyRetryAttempted(status: String): Boolean = false
}
