package com.mahmoudsafa.prayer_reconciliation_lock

import java.util.concurrent.atomic.AtomicBoolean

/** Tracks leases and pending work for one Flutter engine/plugin instance. */
internal class EngineLockRegistry {
    private val monitor = Any()
    private val pending = mutableMapOf<String, AtomicBoolean>()
    private val leases = mutableMapOf<String, PrayerLockLease>()

    @Volatile
    var attached: Boolean = true
        private set

    fun beginRequest(requestId: String): AtomicBoolean? = synchronized(monitor) {
        if (!attached || pending.containsKey(requestId)) return null
        AtomicBoolean(false).also { pending[requestId] = it }
    }

    fun finishRequest(requestId: String) = synchronized(monitor) {
        pending.remove(requestId)
    }

    fun cancelRequest(requestId: String) = synchronized(monitor) {
        pending[requestId]?.set(true)
    }

    fun acceptLease(
        requestId: String,
        token: String,
        lease: PrayerLockLease,
        cancelled: AtomicBoolean,
    ): Boolean = synchronized(monitor) {
        if (!attached || cancelled.get() || pending[requestId] !== cancelled) {
            return false
        }
        leases[token] = lease
        true
    }

    fun takeLease(token: String): PrayerLockLease? = synchronized(monitor) {
        leases.remove(token)
    }

    fun detach(): List<PrayerLockLease> = synchronized(monitor) {
        if (!attached) return emptyList()
        attached = false
        pending.values.forEach { it.set(true) }
        pending.clear()
        leases.values.toList().also { leases.clear() }
    }
}
