package ir.honarmardomi.payamyar

import org.junit.Assert.*
import org.junit.Test

class BulkQueuePolicyTest {
    @Test fun ambiguousPartMayBeCorrectedExactlyOnce() {
        assertTrue(BulkQueuePolicy.acceptCorrection("send_unconfirmed", -1, false))
        assertEquals("accepted_by_radio",
            BulkQueuePolicy.sentStatus("send_unconfirmed", -1, 1, 1, 1, ""))
        assertFalse(BulkQueuePolicy.acceptCorrection("send_unconfirmed", 0, false))
        assertFalse(BulkQueuePolicy.acceptCorrection("pending", 4, true))
        assertFalse(BulkQueuePolicy.acceptCorrection("send_failed:x", -1, false))
        assertFalse(BulkQueuePolicy.acceptCorrection("delivered", 4, false))
        assertEquals("send_failed:x", BulkQueuePolicy.sentStatus("send_unconfirmed", 4, 1, 0, 1, "x"))
    }

    @Test fun successesContinueWithRadioPacingNotDeliveryWait() {
        repeat(3) {
            assertTrue(BulkQueuePolicy.isAccepted("accepted_by_radio"))
            assertEquals(1_000L, BulkQueuePolicy.nextDelayMs("accepted_by_radio", 0))
        }
        assertTrue(BulkQueuePolicy.isAccepted("delivered"))
        assertFalse(BulkQueuePolicy.isAccepted("pending"))
    }

    @Test fun networkFailureDoesNotRepeatItsRecipientAndSlowsLaterRecipients() {
        val delays = (1..6).map { BulkQueuePolicy.nextDelayMs("send_failed:no_service", it) }
        assertEquals(listOf(10_000L, 20_000L, 40_000L,
            80_000L, 120_000L, 120_000L), delays)
        repeat(3) {
            assertTrue(BulkQueuePolicy.isSettled("send_failed:no_service"))
            assertFalse(BulkQueuePolicy.canAutomaticallyRetryAttempted("send_failed:no_service"))
        }
    }

    @Test fun threeAmbiguousCallbacksOrTimeoutsAreNeverClaimedSentOrRetried() {
        repeat(3) { attempt ->
            assertEquals("send_unconfirmed", BulkQueuePolicy.afterTimeout("pending"))
            assertFalse(BulkQueuePolicy.isAccepted("send_unconfirmed"))
            assertTrue(BulkQueuePolicy.isSettled("send_unconfirmed"))
            assertFalse(BulkQueuePolicy.canAutomaticallyRetryAttempted("send_unconfirmed"))
            assertTrue(BulkQueuePolicy.nextDelayMs("send_unconfirmed", attempt + 1) >= 3_000L)
        }
        // A phone that never reports must not turn 200 recipients into days.
        assertEquals(15_000L, BulkQueuePolicy.nextDelayMs("send_unconfirmed", 200))
        assertEquals("queued", BulkQueuePolicy.afterTimeout("queued"))
        assertEquals("accepted_by_radio", BulkQueuePolicy.afterTimeout("accepted_by_radio"))
    }

    @Test fun repeatedSuccessfulSingleSegmentModemReceiptsAdvanceExactlyOnce() {
        repeat(3) {
            assertEquals("accepted_by_radio",
                BulkQueuePolicy.sentStatus("pending", -1, 1, 1, 1, ""))
            assertEquals(1_000L, BulkQueuePolicy.nextDelayMs("accepted_by_radio", 0))
        }
    }

    @Test fun partialMultipartAcknowledgementNeverClaimsWholeMessageWasSent() {
        repeat(3) {
            assertEquals("pending",
                BulkQueuePolicy.sentStatus("pending", -1, 1, 1, 2, ""))
            assertEquals("accepted_by_radio",
                BulkQueuePolicy.sentStatus("pending", -1, 2, 2, 2, ""))
            assertEquals("send_unconfirmed",
                BulkQueuePolicy.sentStatus("pending", 0, 1, 0, 2, ""))
            assertEquals("send_unconfirmed",
                BulkQueuePolicy.sentStatus("send_unconfirmed", -1, 2, 1, 2, ""))
            assertEquals("accepted_by_radio",
                BulkQueuePolicy.sentStatus("send_unconfirmed", -1, 2, 2, 2, ""))
        }
    }

    @Test fun multipartFailureWaitsForTheLastRadioCallback() {
        val first = BulkQueuePolicy.sentStatus("pending", 4, 1, 0, 3, "no_service")
        assertEquals("send_failed:no_service", first)
        assertFalse(BulkQueuePolicy.canAdvanceAfterSent(first, 1, 3))
        assertFalse(BulkQueuePolicy.canAdvanceAfterSent(first, 2, 3))

        val last = BulkQueuePolicy.sentStatus(first, -1, 3, 2, 3, "")
        assertEquals(first, last)
        assertTrue(BulkQueuePolicy.canAdvanceAfterSent(last, 3, 3))
    }

    @Test fun earlyDeliveryReportDoesNotReleaseTheRadioGate() {
        assertFalse(BulkQueuePolicy.canAdvanceAfterSent("delivered", 1, 2))
        assertTrue(BulkQueuePolicy.canAdvanceAfterSent("delivered", 2, 2))
        assertFalse(BulkQueuePolicy.canAdvanceAfterSent("send_unconfirmed", 1, 2))
        assertTrue(BulkQueuePolicy.canAdvanceAfterSent("send_unconfirmed", 2, 2))
    }

    @Test fun repeatedRadioErrorsDoNotFabricateDeliveryOrAuthorizeRetries() {
        repeat(3) {
            assertEquals("send_failed:no_service",
                BulkQueuePolicy.sentStatus("pending", 4, 1, 0, 1, "no_service"))
            assertEquals("send_unconfirmed",
                BulkQueuePolicy.sentStatus("pending", 0, 1, 0, 1, ""))
            assertFalse(BulkQueuePolicy.canAutomaticallyRetryAttempted("send_unconfirmed"))
        }
    }

    @Test fun paceNeverReachesAndroidsThirtyPartsPerMinute() {
        for (parts in listOf(1, 2, 3, 5, 8)) {
            var now = 1_000_000L
            val attempts = ArrayList<Long>()
            repeat(60) {
                attempts.add(now)
                now = BulkQueuePolicy.nextAttemptAt("accepted_by_radio", 0, now, now, parts)
            }
            for (start in attempts) {
                val sent = attempts.count { it >= start && it < start + 60_000L } * parts
                // A message is never split, so at most one may straddle the edge of the minute.
                assertTrue("$parts parts: $sent", sent <= BulkQueuePolicy.PARTS_PER_MINUTE + parts - 1)
                assertTrue("$parts parts: $sent", sent < 32)
            }
        }
    }

    @Test fun twoHundredRecipientsTakeMinutesNotDays() {
        assertTrue(BulkQueuePolicy.estimateMs(200, 1) <= 15 * 60_000L)
        assertTrue(BulkQueuePolicy.estimateMs(200, 3) <= 30 * 60_000L)
        // Even when no callback ever arrives.
        val silent = 200 * (BulkQueuePolicy.ackTimeoutMs(1) + BulkQueuePolicy.nextDelayMs("send_unconfirmed", 200))
        assertTrue(silent <= 3 * 60 * 60_000L)
    }

    @Test fun longMessagesGetMoreTimeForTheirCallbacks() {
        assertEquals(30_000L, BulkQueuePolicy.ackTimeoutMs(1))
        assertEquals(50_000L, BulkQueuePolicy.ackTimeoutMs(5))
        assertEquals(90_000L, BulkQueuePolicy.ackTimeoutMs(200))
        assertFalse(BulkQueuePolicy.gateExpired(1_000L, 41_000L, 5))
        assertTrue(BulkQueuePolicy.gateExpired(1_000L, 51_000L, 5))
    }

    @Test fun offlineGuardRemainsConservative() {
        assertEquals(60_000L, BulkQueuePolicy.PREFLIGHT_RECHECK_MS)
        assertEquals(30_000L, BulkQueuePolicy.ACK_TIMEOUT_MS)
        assertFalse(BulkQueuePolicy.canAutomaticallyRetryAttempted("delivery_failed"))
    }

    @Test fun cancelledOrUnknownGateDoesNotStallTheRemainingRecipients() {
        for (status in listOf("queued", "cancelled", "cancelled_after_restart", "unknown"))
            assertTrue(status, BulkQueuePolicy.releaseWithoutOutcome(status))
        for (status in listOf("pending", "accepted_by_radio", "send_unconfirmed", "send_failed:x"))
            assertFalse(status, BulkQueuePolicy.releaseWithoutOutcome(status))
    }

    @Test fun movingTheClockBackDoesNotFreezeTheQueue() {
        val now = 1_000_000_000L
        assertTrue(BulkQueuePolicy.gateExpired(now + 3_600_000L, now))
        assertFalse(BulkQueuePolicy.gateExpired(now - 1_000L, now))
        assertTrue(BulkQueuePolicy.gateExpired(now - 45_000L, now))
        assertEquals(now, BulkQueuePolicy.saneNextAt(now + 3_600_000L, now))
        assertEquals(now + 300_000L, BulkQueuePolicy.saneNextAt(now + 300_000L, now))
    }

    @Test fun restartSendsOnlyTimelyMessagesAndNeverDropsOneSilently() {
        val now = 1_000_000_000L
        fun plan(due: Long, scheduled: Boolean, boot: Boolean) =
            BulkQueuePolicy.recoverSingle(due, now, scheduled, boot)
        assertEquals(BulkQueuePolicy.Recovery.ARM, plan(now + 60_000L, true, false))
        assertEquals(BulkQueuePolicy.Recovery.SEND, plan(now - 60_000L, false, false))
        assertEquals(BulkQueuePolicy.Recovery.EXPIRE, plan(now - 7_200_000L, true, false))
        assertEquals(BulkQueuePolicy.Recovery.ARM, plan(now + 60_000L, true, true))
        assertEquals(BulkQueuePolicy.Recovery.EXPIRE, plan(now - 60_000L, true, true))
        assertEquals(BulkQueuePolicy.Recovery.EXPIRE, plan(now + 3_000L, false, true))
    }

    @Test fun quietHoursEndAtTheSameMomentAllNight() {
        val start = 22 * 60
        val end = 8 * 60
        val tenPm = 1_000_000L * 60_000L // any whole minute
        val morning = tenPm + 10 * 60 * 60_000L
        assertEquals(morning, BulkQueuePolicy.quietEnd(tenPm, start, start, end))
        assertEquals(morning, BulkQueuePolicy.quietEnd(tenPm + 180 * 60_000L + 42_000L, 60, start, end))
        assertEquals(0L, BulkQueuePolicy.quietEnd(morning, end, start, end))
        assertEquals(0L, BulkQueuePolicy.quietEnd(tenPm - 60_000L, start - 1, start, end))
        // A window inside one day, and an empty one.
        assertEquals(tenPm + 60 * 60_000L, BulkQueuePolicy.quietEnd(tenPm, 13 * 60, 13 * 60, 14 * 60))
        assertEquals(0L, BulkQueuePolicy.quietEnd(tenPm, 600, 600, 600))
    }

    @Test fun aScheduledBroadcastIsNotPartOfTheRunningOne() {
        val now = 1_000_000_000L
        assertTrue(BulkQueuePolicy.belongsToRun(now - 3_600_000L, now))
        assertTrue(BulkQueuePolicy.belongsToRun(now + 10_000L, now))
        assertFalse(BulkQueuePolicy.belongsToRun(now + 3_600_000L, now))
    }

    @Test fun onlyAScheduledBroadcastExpiresAndNeverBecauseOfOneNight() {
        val now = 1_000_000_000L
        val night = 14 * 60 * 60_000L
        assertFalse(BulkQueuePolicy.scheduleExpired(true, now - night, now))
        assertTrue(BulkQueuePolicy.scheduleExpired(true, now - 25 * 60 * 60_000L, now))
        // The old, slow queue of an earlier version must still be finished.
        assertFalse(BulkQueuePolicy.scheduleExpired(false, now - 3 * 24 * 60 * 60_000L, now))
    }

    @Test fun missingRadioCallbackSettlesAfterTwoMinutes() {
        assertFalse(BulkQueuePolicy.staleAttempt(1_000L, 60_000L))
        assertTrue(BulkQueuePolicy.staleAttempt(1_000L, 121_000L))
    }
}
