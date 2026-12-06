package com.mahmoudsafa.prayer_reconciliation_lock

import io.flutter.embedding.engine.FlutterEngine
import java.util.IdentityHashMap
import java.util.concurrent.Executors
import java.util.concurrent.ThreadFactory
import java.util.concurrent.RejectedExecutionException

/** Holds detached engine leases until that exact engine reports successful destruction. */
internal class DetachedEngineLeaseRegistry(
    private val releaseDispatcher: LeaseReleaseDispatcher,
) {
    private val monitor = Any()
    private val leasesByEngine = IdentityHashMap<Any, MutableList<PrayerLockLease>>()

    fun retain(engine: Any, leases: List<PrayerLockLease>) {
        if (leases.isEmpty()) return
        synchronized(monitor) {
            leasesByEngine.getOrPut(engine) { mutableListOf() }.addAll(leases)
        }
    }

    fun engineDestroySucceeded(engine: Any): Boolean {
        val leases = synchronized(monitor) { leasesByEngine.remove(engine) } ?: return false
        try {
            releaseDispatcher.releaseAll(leases) {}
        } catch (_: RejectedExecutionException) {
            // Fail closed if the process-wide closer cannot accept the release.
            synchronized(monitor) {
                leasesByEngine.getOrPut(engine) { mutableListOf() }.addAll(leases)
            }
            return false
        }
        return true
    }
}

/** Native entry point called by Workmanager and audio_service after their exact engine's destroy() returns normally. */
object PrayerReconciliationEngineLeaseCoordinator {
    private val releaseExecutor = Executors.newSingleThreadExecutor(
        ThreadFactory { runnable ->
            Thread(runnable, "prayer-engine-lease-release").apply { isDaemon = true }
        },
    )
    private val registry = DetachedEngineLeaseRegistry(LeaseReleaseDispatcher(releaseExecutor))

    internal fun retainDetachedEngineLeases(
        engine: FlutterEngine,
        leases: List<PrayerLockLease>,
    ) = registry.retain(engine, leases)

    @JvmStatic
    fun onEngineDestroySucceeded(engine: FlutterEngine) {
        registry.engineDestroySucceeded(engine)
    }
}
