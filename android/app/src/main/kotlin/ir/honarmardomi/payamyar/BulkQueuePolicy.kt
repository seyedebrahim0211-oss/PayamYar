package ir.honarmardomi.payamyar

/**
 * Conservative pacing for user-approved bulk SMS.
 *
 * A radio SENT callback proves only that Android accepted the attempt, not that
 * the recipient received it. Unknown and failed attempts are never re-enqueued
 * automatically: only the untouched recipients continue after a cooldown.
 */
internal object BulkQueuePolicy {
    const val GAP_MS = 4_000L
    const val ACK_TIMEOUT_MS = 45_000L
    const val WINDOW_MS = 60_000L
    const val WINDOW_LIMIT = 12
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

    /** Exponential backoff prevents a network outage from draining 500 failed sends. */
    fun nextDelayMs(status: String, consecutiveIssues: Int): Long {
        if (isAccepted(status)) return GAP_MS
        val exponent = (consecutiveIssues - 1).coerceIn(0, 5)
        return (20_000L shl exponent).coerceAtMost(5 * 60_000L)
    }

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
    fun gateExpired(startedAt: Long, now: Long): Boolean =
        startedAt > now || now - startedAt >= ACK_TIMEOUT_MS

    /** The longest legitimate pause is five minutes; anything later is a clock change. */
    fun saneNextAt(nextAt: Long, now: Long): Long =
        if (nextAt > now + 10 * 60_000L) now else nextAt

    /** True when the gate holds a message that was never attempted or was cancelled.
     *  Waiting for a radio outcome there would stall every remaining recipient. */
    fun releaseWithoutOutcome(status: String): Boolean =
        status == "queued" || !isSettled(afterTimeout(status))

    const val STALE_ATTEMPT_MS = 120_000L
    fun staleAttempt(attemptedAt: Long, now: Long): Boolean =
        attemptedAt > now || now - attemptedAt >= STALE_ATTEMPT_MS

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
