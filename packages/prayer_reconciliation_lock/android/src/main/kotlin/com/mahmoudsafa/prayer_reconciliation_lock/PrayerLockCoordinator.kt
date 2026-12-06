package com.mahmoudsafa.prayer_reconciliation_lock

import java.io.File
import java.io.RandomAccessFile
import java.nio.channels.FileChannel
import java.nio.channels.FileLock
import java.util.concurrent.Semaphore
import java.util.concurrent.TimeUnit
import java.util.concurrent.locks.LockSupport

internal class PrayerLockCoordinator {
    companion object {
        const val MAX_TIMEOUT_MILLIS = 30_000L
        private const val POLL_INTERVAL_NANOS = 20_000_000L

        // Kotlin object storage is process-wide and shared by all plugin instances.
        private val processSemaphore = Semaphore(1, true)

        internal fun releaseProcessSemaphore() = processSemaphore.release()
    }

    fun acquire(
        lockFile: File,
        timeoutMillis: Long,
        isCancelled: () -> Boolean = { false },
    ): PrayerLockLease? = acquireUntil(
        lockFile,
        System.nanoTime() + TimeUnit.MILLISECONDS.toNanos(
            timeoutMillis.coerceIn(1L, MAX_TIMEOUT_MILLIS),
        ),
        isCancelled,
    )

    fun acquireUntil(
        lockFile: File,
        deadlineNanos: Long,
        isCancelled: () -> Boolean = { false },
    ): PrayerLockLease? {
        var semaphoreHeld = false
        var randomAccessFile: RandomAccessFile? = null
        var channel: FileChannel? = null

        try {
            while (!isCancelled()) {
                val remaining = deadlineNanos - System.nanoTime()
                if (remaining <= 0L) return null
                val waitNanos = minOf(remaining, POLL_INTERVAL_NANOS)
                if (processSemaphore.tryAcquire(waitNanos, TimeUnit.NANOSECONDS)) {
                    semaphoreHeld = true
                    break
                }
            }
            if (!semaphoreHeld || isCancelled()) return null

            lockFile.parentFile?.let { parent ->
                if (!parent.exists() && !parent.mkdirs() && !parent.exists()) {
                    throw IllegalStateException("Could not create prayer lock directory.")
                }
            }
            // Keep this file permanently. Deleting/replacing it could split lock identity.
            val openedFile = RandomAccessFile(lockFile, "rw")
            randomAccessFile = openedFile
            val openedChannel = openedFile.channel
            channel = openedChannel

            while (!isCancelled()) {
                val remaining = deadlineNanos - System.nanoTime()
                if (remaining <= 0L) return null
                val acquired = openedChannel.tryLock()
                if (acquired != null) {
                    if (isCancelled()) {
                        acquired.release()
                        return null
                    }
                    val lease = PrayerLockLease(acquired, openedChannel, openedFile)
                    channel = null
                    randomAccessFile = null
                    semaphoreHeld = false
                    return lease
                }
                LockSupport.parkNanos(minOf(remaining, POLL_INTERVAL_NANOS))
                if (Thread.interrupted()) throw InterruptedException("Prayer lock acquisition interrupted.")
            }
            return null
        } finally {
            try {
                channel?.close()
            } finally {
                try {
                    randomAccessFile?.close()
                } finally {
                    if (semaphoreHeld) processSemaphore.release()
                }
            }
        }
    }
}

internal class PrayerLockLease(
    private val fileLock: FileLock,
    private val channel: FileChannel,
    private val randomAccessFile: RandomAccessFile,
) : AutoCloseable {
    private val released = java.util.concurrent.atomic.AtomicBoolean(false)

    override fun close() {
        if (!released.compareAndSet(false, true)) return
        try {
            fileLock.release()
        } finally {
            try {
                channel.close()
            } finally {
                try {
                    randomAccessFile.close()
                } finally {
                    // Semaphore permits are not thread-owned; release may run on any thread.
                    PrayerLockCoordinator.releaseProcessSemaphore()
                }
            }
        }
    }
}

