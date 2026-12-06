package com.mahmoudSafa.muslim

import android.content.Intent
import androidx.work.ExistingWorkPolicy
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class PrayerNotificationRefreshWorkTest {
    @Test
    fun clockTimezoneBootAndPackageEventsEnqueueUniqueMaintenance() {
        val actions = listOf(
            Intent.ACTION_TIME_CHANGED,
            Intent.ACTION_TIMEZONE_CHANGED,
            Intent.ACTION_BOOT_COMPLETED,
            Intent.ACTION_MY_PACKAGE_REPLACED,
        )

        for (action in actions) {
            var captured: Triple<String, String, ExistingWorkPolicy>? = null
            assertTrue(
                PrayerNotificationRefreshWork.dispatch(action) { name, task, policy ->
                    captured = Triple(name, task, policy)
                },
            )
            assertEquals(
                Triple(
                    PrayerNotificationRefreshWork.UNIQUE_NAME,
                    PrayerNotificationRefreshWork.TASK_NAME,
                    ExistingWorkPolicy.KEEP,
                ),
                captured,
            )
        }
    }

    @Test
    fun duplicateEventsUseTheSameKeepWorkIdentity() {
        val enqueued = mutableListOf<Triple<String, String, ExistingWorkPolicy>>()
        repeat(3) {
            assertTrue(
                PrayerNotificationRefreshWork.dispatch(Intent.ACTION_TIME_CHANGED) { name, task, policy ->
                    enqueued += Triple(name, task, policy)
                },
            )
        }

        assertEquals(3, enqueued.size)
        assertTrue(enqueued.all { it.first == PrayerNotificationRefreshWork.UNIQUE_NAME })
        assertTrue(enqueued.all { it.second == PrayerNotificationRefreshWork.TASK_NAME })
        assertTrue(enqueued.all { it.third == ExistingWorkPolicy.KEEP })
    }

    @Test
    fun unrelatedBroadcastsDoNotEnqueueMaintenance() {
        var called = false
        assertFalse(
            PrayerNotificationRefreshWork.dispatch("com.example.UNRELATED") { _, _, _ ->
                called = true
            },
        )
        assertFalse(called)
    }
}
