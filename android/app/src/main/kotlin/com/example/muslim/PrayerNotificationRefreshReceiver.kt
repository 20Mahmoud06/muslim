package com.mahmoudSafa.muslim

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import androidx.work.BackoffPolicy
import androidx.work.ExistingWorkPolicy
import androidx.work.WorkRequest
import dev.fluttercommunity.workmanager.BackoffPolicyTaskConfig
import dev.fluttercommunity.workmanager.WM
import java.util.concurrent.TimeUnit

internal object PrayerNotificationRefreshWork {
    const val UNIQUE_NAME = "prayer_notification_repair_v1"
    const val TASK_NAME = "refresh_prayer_notification_schedule"
    const val RETRY_BACKOFF_MILLIS = 15L * 60L * 1000L

    private val supportedActions = setOf(
        Intent.ACTION_TIME_CHANGED,
        Intent.ACTION_TIMEZONE_CHANGED,
        Intent.ACTION_BOOT_COMPLETED,
        Intent.ACTION_MY_PACKAGE_REPLACED,
    )

    fun dispatch(
        action: String?,
        enqueue: (String, String, ExistingWorkPolicy) -> Unit,
    ): Boolean {
        if (action !in supportedActions) return false
        enqueue(UNIQUE_NAME, TASK_NAME, ExistingWorkPolicy.KEEP)
        return true
    }

    fun enqueue(context: Context, action: String?): Boolean = dispatch(action) { name, task, policy ->
        WM.enqueueOneOffTask(
            context = context.applicationContext,
            uniqueName = name,
            dartTask = task,
            existingWorkPolicy = policy,
            backoffPolicyConfig = BackoffPolicyTaskConfig(
                BackoffPolicy.EXPONENTIAL,
                RETRY_BACKOFF_MILLIS,
                WorkRequest.MIN_BACKOFF_MILLIS,
            ),
        )
    }
}

class PrayerNotificationRefreshReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        PrayerNotificationRefreshWork.enqueue(context, intent.action)
    }
}
