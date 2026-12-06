package com.mahmoudsafa.prayer_reconciliation_lock

import android.os.Handler
import android.os.Looper
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.UUID
import java.util.concurrent.Executors
import java.util.concurrent.RejectedExecutionException
import java.util.concurrent.ThreadFactory
import java.util.concurrent.TimeUnit

class PrayerReconciliationLockPlugin : FlutterPlugin, MethodChannel.MethodCallHandler {
    private val coordinator = PrayerLockCoordinator()
    private val engineState = EngineLockRegistry()
    private val executor = Executors.newCachedThreadPool()
    private val releaseDispatcher = LeaseReleaseDispatcher(LEASE_RELEASE_EXECUTOR)
    private val mainHandler = Handler(Looper.getMainLooper())

    @Volatile
    private var lockFile: File? = null

    private var engineOwner: FlutterEngine? = null
    private var channel: MethodChannel? = null

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        @Suppress("DEPRECATION")
        engineOwner = binding.flutterEngine
        lockFile = File(
            binding.applicationContext.noBackupFilesDir,
            "prayer_reconciliation.lock",
        )
        channel = MethodChannel(binding.binaryMessenger, CHANNEL_NAME).also {
            it.setMethodCallHandler(this)
        }
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "acquire" -> acquire(call, result)
            "release" -> release(call, result)
            "cancelAcquire" -> cancelAcquire(call, result)
            else -> result.notImplemented()
        }
    }

    private fun acquire(call: MethodCall, result: MethodChannel.Result) {
        val requestId = call.argument<String>("requestId")
        val requestedTimeout = call.argument<Number>("timeoutMillis")?.toLong()
        if (requestId.isNullOrBlank() || requestedTimeout == null || requestedTimeout <= 0L) {
            result.error("invalid_request", "A request id and positive timeout are required.", null)
            return
        }
        if (!engineState.attached) {
            result.error("engine_detached", "The Flutter engine is detached.", null)
            return
        }

        val cancelled = engineState.beginRequest(requestId)
        if (cancelled == null) {
            result.error("duplicate_request", "This engine already has that request id.", null)
            return
        }
        val timeout = requestedTimeout.coerceAtMost(PrayerLockCoordinator.MAX_TIMEOUT_MILLIS)
        val deadlineNanos = System.nanoTime() + TimeUnit.MILLISECONDS.toNanos(timeout)

        try {
            executor.execute {
                var lease: PrayerLockLease? = null
                try {
                    val target = lockFile
                        ?: throw IllegalStateException("Prayer lock file is unavailable.")
                    lease = coordinator.acquireUntil(target, deadlineNanos) {
                        cancelled.get() || !engineState.attached
                    }
                    if (lease == null) {
                        val errorCode = if (cancelled.get() || !engineState.attached) {
                            "cancelled"
                        } else {
                            "timeout"
                        }
                        postToEngine(result) {
                            result.error(errorCode, "Could not acquire prayer reconciliation lock.", null)
                        }
                        return@execute
                    }

                    val token = UUID.randomUUID().toString()
                    val accepted = engineState.acceptLease(requestId, token, lease, cancelled)
                    if (!accepted) {
                        lease.close()
                        lease = null
                        return@execute
                    }
                    lease = null // Ownership moved to the token map.
                    postToEngine(result) { result.success(token) }
                } catch (error: Throwable) {
                    lease?.close()
                    postToEngine(result) {
                        result.error("lock_error", error.message ?: "Native lock failed.", null)
                    }
                } finally {
                    engineState.finishRequest(requestId)
                }
            }
        } catch (_: RejectedExecutionException) {
            engineState.finishRequest(requestId)
            if (engineState.attached) {
                result.error("engine_detached", "The Flutter engine is detaching.", null)
            }
        }
    }

    private fun release(call: MethodCall, result: MethodChannel.Result) {
        val token = call.argument<String>("token")
        if (token.isNullOrBlank()) {
            result.error("invalid_request", "A lease token is required.", null)
            return
        }
        val lease = engineState.takeLease(token)
        if (lease == null) {
            result.success(null) // Idempotent, including teardown races.
            return
        }
        // FileLock/channel close work is kept off the platform thread. The reply
        // is sent only after the lease has actually been released.
        try {
            releaseDispatcher.release(lease) { error ->
                postToEngine(result) {
                    if (error == null) {
                        result.success(null)
                    } else {
                        result.error(
                            "release_error",
                            error.message ?: "Native lock release failed.",
                            null,
                        )
                    }
                }
            }
        } catch (error: RejectedExecutionException) {
            // Keep the lease rather than unlocking without a release executor.
            retainUntilProcessDeath(listOf(lease))
            result.error("release_error", error.message ?: "Release executor unavailable.", null)
        }
    }

    private fun cancelAcquire(call: MethodCall, result: MethodChannel.Result) {
        val requestId = call.argument<String>("requestId")
        if (requestId.isNullOrBlank()) {
            result.error("invalid_request", "A request id is required.", null)
            return
        }
        engineState.cancelRequest(requestId)
        result.success(null)
    }

    private fun postToEngine(result: MethodChannel.Result, callback: () -> Unit) {
        mainHandler.post {
            if (engineState.attached) callback()
        }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        val heldLeases = engineState.detach()
        val detachedEngine = engineOwner
        engineOwner = null
        channel?.setMethodCallHandler(null)
        channel = null
        lockFile = null
        executor.shutdownNow()

        if (heldLeases.isNotEmpty()) {
            if (detachedEngine == null) {
                retainUntilProcessDeath(heldLeases)
            } else {
                // Detachment is not proof of destruction. The matching
                // Workmanager or audio_service post-destroy success signal may
                // release these engine-owned leases only after destroy() returns.
                PrayerReconciliationEngineLeaseCoordinator.retainDetachedEngineLeases(
                    detachedEngine,
                    heldLeases,
                )
            }
        }
    }

    companion object {
        const val CHANNEL_NAME = "com.mahmoudsafa.muslim/prayer_reconciliation_lock"

        private val LEASE_RELEASE_EXECUTOR = Executors.newSingleThreadExecutor(
            ThreadFactory { runnable ->
                Thread(runnable, "prayer-lock-release").apply { isDaemon = true }
            },
        )
        private val PROCESS_RETAINED_LEASES = mutableListOf<PrayerLockLease>()

        @Synchronized
        private fun retainUntilProcessDeath(leases: List<PrayerLockLease>) {
            PROCESS_RETAINED_LEASES.addAll(leases)
        }
    }
}
