package com.mahmoudsafa.prayer_reconciliation_lock

import org.junit.Assert.assertFalse
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import java.nio.file.Files
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executor
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit

class PrayerLockCoordinatorTest {
    @Test
    fun separateCoordinatorInstancesSerializeSameProcessCallers() {
        val directory = Files.createTempDirectory("prayer-lock-same-process").toFile()
        val file = File(directory, "permanent.lock")
        val first = PrayerLockCoordinator().acquire(file, 2_000)!!
        val secondAcquired = CountDownLatch(1)
        val started = CountDownLatch(1)
        val executor = Executors.newSingleThreadExecutor()
        try {
            val second = executor.submit {
                started.countDown()
                PrayerLockCoordinator().acquire(file, 2_000).use {
                    if (it != null) secondAcquired.countDown()
                }
            }
            assertTrue(started.await(2, TimeUnit.SECONDS))
            assertFalse(secondAcquired.await(100, TimeUnit.MILLISECONDS))
            first.close()
            assertTrue(secondAcquired.await(2, TimeUnit.SECONDS))
            second.get(2, TimeUnit.SECONDS)
        } finally {
            first.close()
            executor.shutdownNow()
            directory.deleteRecursively()
        }
    }

    @Test
    fun crossProcessContentionAndReleaseAreVerifiedWithSeparateJvm() {
        val directory = Files.createTempDirectory("prayer-lock-cross-process").toFile()
        val lockFile = File(directory, "permanent.lock")
        val ready = File(directory, "child-ready")
        val release = File(directory, "child-release")
        val child = startChild("hold", lockFile, ready, release)
        try {
            awaitFile(ready)
            assertNull(PrayerLockCoordinator().acquire(lockFile, 200))
            release.createNewFile()
            assertTrue(child.waitFor(5, TimeUnit.SECONDS))
            assertTrue("child exit=${child.exitValue()}", child.exitValue() == 0)
            PrayerLockCoordinator().acquire(lockFile, 1_000).use {
                assertNotNull(it)
            }
        } finally {
            release.createNewFile()
            child.destroyForcibly()
            child.waitFor(5, TimeUnit.SECONDS)
            directory.deleteRecursively()
        }
    }

    @Test
    fun operatingSystemReleasesLockAfterHolderProcessDies() {
        val directory = Files.createTempDirectory("prayer-lock-process-death").toFile()
        val lockFile = File(directory, "permanent.lock")
        val ready = File(directory, "child-ready")
        val neverRelease = File(directory, "unused-release-signal")
        val child = startChild("hold", lockFile, ready, neverRelease)
        try {
            awaitFile(ready)
            child.destroyForcibly()
            assertTrue(child.waitFor(5, TimeUnit.SECONDS))
            PrayerLockCoordinator().acquire(lockFile, 2_000).use {
                assertNotNull(it)
            }
        } finally {
            child.destroyForcibly()
            child.waitFor(5, TimeUnit.SECONDS)
            directory.deleteRecursively()
        }
    }

    @Test
    fun timeoutIsBoundedAndDoesNotStealTheHeldLease() {
        val directory = Files.createTempDirectory("prayer-lock-timeout").toFile()
        val file = File(directory, "permanent.lock")
        val held = PrayerLockCoordinator().acquire(file, 1_000)!!
        try {
            assertNull(PrayerLockCoordinator().acquire(file, 100))
            assertTrue(file.exists()) // The lock file is persistent and never removed.
        } finally {
            held.close()
            directory.deleteRecursively()
        }
    }

    @Test
    fun leaseCanBeReleasedFromAnotherThread() {
        val directory = Files.createTempDirectory("prayer-lock-cross-thread").toFile()
        val file = File(directory, "permanent.lock")
        val held = PrayerLockCoordinator().acquire(file, 1_000)!!
        val executor = Executors.newSingleThreadExecutor()
        try {
            executor.submit { held.close() }.get(2, TimeUnit.SECONDS)
            PrayerLockCoordinator().acquire(file, 1_000).use {
                assertNotNull(it)
            }
        } finally {
            held.close()
            executor.shutdownNow()
            directory.deleteRecursively()
        }
    }

    @Test
    fun engineDetachCancelsWaitersAndReleasesItsOwnedLease() {
        val directory = Files.createTempDirectory("prayer-lock-engine-detach").toFile()
        val file = File(directory, "permanent.lock")
        val registry = EngineLockRegistry()
        val request = registry.beginRequest("active-request")!!
        val lease = PrayerLockCoordinator().acquire(file, 1_000)!!
        assertTrue(registry.acceptLease("active-request", "token", lease, request))
        registry.finishRequest("active-request")
        val pending = registry.beginRequest("pending-request")!!

        registry.detach().forEach { it.close() }

        assertTrue(pending.get())
        assertFalse(registry.attached)
        PrayerLockCoordinator().acquire(file, 1_000).use {
            assertNotNull(it)
        }
        directory.deleteRecursively()
    }

    @Test
    fun workerAndForegroundSignalsReleaseOnlyTheirMatchingEngineLeases() {
        val directory = Files.createTempDirectory("prayer-lock-engine-signal").toFile()
        val file = File(directory, "permanent.lock")
        val releaseExecutor = Executors.newSingleThreadExecutor { runnable ->
            Thread(runnable, "prayer-lock-engine-signal-test")
        }
        val registry = DetachedEngineLeaseRegistry(LeaseReleaseDispatcher(releaseExecutor))
        val workerEngine = Any()
        val foregroundEngine = Any()
        var lease: PrayerLockLease? = null
        try {
            lease = PrayerLockCoordinator().acquire(file, 1_000)!!
            registry.retain(workerEngine, listOf(lease))

            // Foreground acquisition remains blocked while the worker owns it.
            assertFalse(registry.engineDestroySucceeded(foregroundEngine))
            PrayerLockCoordinator().acquire(file, 100).use { assertNull(it) }

            assertTrue(registry.engineDestroySucceeded(workerEngine))
            assertFalse(registry.engineDestroySucceeded(workerEngine))

            val foregroundLease = PrayerLockCoordinator().acquire(file, 1_000)!!
            registry.retain(foregroundEngine, listOf(foregroundLease))
            assertFalse(registry.engineDestroySucceeded(workerEngine))
            PrayerLockCoordinator().acquire(file, 100).use { assertNull(it) }
            assertTrue(registry.engineDestroySucceeded(foregroundEngine))
            PrayerLockCoordinator().acquire(file, 1_000).use { assertNotNull(it) }
        } finally {
            lease?.close()
            releaseExecutor.shutdownNow()
            directory.deleteRecursively()
        }
    }

    @Test
    fun successfulEngineDestroySignalsExactlyOnceAndExceptionSignalsNever() {
        val owner = Any()
        var destroyCalls = 0
        var successSignals = 0
        EngineDestroyCompletion.destroyThenSignal(
            owner,
            { destroyed ->
                assertSame(owner, destroyed)
                destroyCalls++
            },
            { destroyed ->
                assertSame(owner, destroyed)
                successSignals++
            },
        )
        assertEquals(1, destroyCalls)
        assertEquals(1, successSignals)

        var exceptionalSignals = 0
        try {
            EngineDestroyCompletion.destroyThenSignal(
                owner,
                { throw IllegalStateException("destroy failed") },
                { exceptionalSignals++ },
            )
            throw AssertionError("Expected destroy failure")
        } catch (error: IllegalStateException) {
            assertEquals("destroy failed", error.message)
        }
        assertEquals(0, exceptionalSignals)
    }

    @Test
    fun equalButDistinctEngineOwnersCannotReleaseEachOthersLease() {
        val directory = Files.createTempDirectory("prayer-lock-engine-identity").toFile()
        val file = File(directory, "permanent.lock")
        val lease = PrayerLockCoordinator().acquire(file, 1_000)!!
        val registry = DetachedEngineLeaseRegistry(LeaseReleaseDispatcher(Executor { it.run() }))
        val owner = EqualEngineOwner(1)
        val equalButDistinctOwner = EqualEngineOwner(1)
        try {
            registry.retain(owner, listOf(lease))
            assertFalse(registry.engineDestroySucceeded(equalButDistinctOwner))
            PrayerLockCoordinator().acquire(file, 100).use { assertNull(it) }
            assertTrue(registry.engineDestroySucceeded(owner))
            PrayerLockCoordinator().acquire(file, 1_000).use { assertNotNull(it) }
        } finally {
            lease.close()
            directory.deleteRecursively()
        }
    }

    @Test
    fun concurrentDartReleaseAndEngineDetachCloseLeaseExactlyOnce() {
        val directory = Files.createTempDirectory("prayer-lock-release-detach-race").toFile()
        val file = File(directory, "permanent.lock")
        val registry = EngineLockRegistry()
        val request = registry.beginRequest("release-race")!!
        val lease = PrayerLockCoordinator().acquire(file, 1_000)!!
        assertTrue(registry.acceptLease("release-race", "token", lease, request))
        registry.finishRequest("release-race")

        val start = CountDownLatch(1)
        val executor = Executors.newFixedThreadPool(2)
        try {
            val release = executor.submit<PrayerLockLease?> {
                start.await()
                registry.takeLease("token")
            }
            val detach = executor.submit<List<PrayerLockLease>> {
                start.await()
                registry.detach()
            }
            start.countDown()
            val taken = release.get(2, TimeUnit.SECONDS)
            val detached = detach.get(2, TimeUnit.SECONDS)

            // The registry monitor assigns ownership to exactly one path.
            assertTrue((taken == null) xor detached.isEmpty())
            (taken?.let(::listOf) ?: detached).forEach { it.close() }
            lease.close() // Idempotent close must not over-release the permit.
            PrayerLockCoordinator().acquire(file, 1_000).use { assertNotNull(it) }
        } finally {
            lease.close()
            executor.shutdownNow()
            directory.deleteRecursively()
        }
    }

    @Test
    fun releaseDispatcherClosesOffTheCallingThread() {
        val directory = Files.createTempDirectory("prayer-lock-release-thread").toFile()
        val file = File(directory, "permanent.lock")
        val lease = PrayerLockCoordinator().acquire(file, 1_000)!!
        val executor = Executors.newSingleThreadExecutor { runnable ->
            Thread(runnable, "prayer-lock-test-release")
        }
        val completed = CountDownLatch(1)
        val caller = Thread.currentThread()
        var releasedOn: Thread? = null
        try {
            LeaseReleaseDispatcher(executor).release(lease) { error ->
                assertNull(error)
                releasedOn = Thread.currentThread()
                completed.countDown()
            }
            assertTrue(completed.await(2, TimeUnit.SECONDS))
            assertTrue(releasedOn !== caller)
            PrayerLockCoordinator().acquire(file, 1_000).use { assertNotNull(it) }
        } finally {
            executor.shutdownNow()
            directory.deleteRecursively()
        }
    }

    private data class EqualEngineOwner(val id: Int)

    private fun startChild(mode: String, lock: File, ready: File, release: File): Process {
        val java = File(System.getProperty("java.home"), "bin/java.exe").let {
            if (it.exists()) it.path else File(System.getProperty("java.home"), "bin/java").path
        }
        return ProcessBuilder(
            java,
            "-cp",
            System.getProperty("java.class.path"),
            PrayerLockChildProcess::class.java.name,
            mode,
            lock.absolutePath,
            ready.absolutePath,
            release.absolutePath,
        ).redirectErrorStream(true).start()
    }

    private fun awaitFile(file: File) {
        val deadline = System.nanoTime() + TimeUnit.SECONDS.toNanos(10)
        while (!file.exists() && System.nanoTime() < deadline) Thread.sleep(10)
        assertTrue("Timed out waiting for ${file.name}", file.exists())
    }
}

/** Child JVM entry point used to verify actual cross-process OS locking. */
class PrayerLockChildProcess {
    companion object {
        @JvmStatic
        fun main(args: Array<String>) {
            require(args.size == 4)
            val lock = File(args[1])
            val ready = File(args[2])
            val release = File(args[3])
            val lease = PrayerLockCoordinator().acquire(lock, 10_000)
                ?: error("child could not acquire lock")
            ready.createNewFile()
            try {
                val deadline = System.nanoTime() + TimeUnit.SECONDS.toNanos(20)
                while (!release.exists() && System.nanoTime() < deadline) Thread.sleep(10)
                if (!release.exists()) error("child release timed out")
            } finally {
                lease.close()
            }
        }
    }
}
