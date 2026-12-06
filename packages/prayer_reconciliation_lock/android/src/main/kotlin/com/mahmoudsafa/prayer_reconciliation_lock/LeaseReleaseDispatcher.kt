package com.mahmoudsafa.prayer_reconciliation_lock

import java.util.concurrent.Executor

/** Runs potentially blocking file/channel close operations away from the caller. */
internal class LeaseReleaseDispatcher(private val executor: Executor) {
    fun release(lease: PrayerLockLease, completed: (Throwable?) -> Unit) {
        executor.execute {
            val failure = try {
                lease.close()
                null
            } catch (error: Throwable) {
                error
            }
            completed(failure)
        }
    }

    fun releaseAll(leases: List<PrayerLockLease>, completed: () -> Unit) {
        executor.execute {
            leases.forEach { lease ->
                try {
                    lease.close()
                } catch (_: Throwable) {
                    // PrayerLockLease.close releases resources in nested finally blocks.
                }
            }
            completed()
        }
    }
}
