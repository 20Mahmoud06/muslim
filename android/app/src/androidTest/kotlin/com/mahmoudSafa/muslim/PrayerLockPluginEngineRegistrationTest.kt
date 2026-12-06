package com.mahmoudSafa.muslim

import com.mahmoudsafa.prayer_reconciliation_lock.PrayerReconciliationLockPlugin
import io.flutter.embedding.engine.FlutterEngine
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

/**
 * Workmanager 0.6.0 constructs its background engine with FlutterEngine(context).
 * FlutterActivity also uses generated plugin registration for its implicit engine.
 */
@RunWith(AndroidJUnit4::class)
class PrayerLockPluginEngineRegistrationTest {
    @Test
    fun pluginIsRegisteredInForegroundAndWorkmanagerStyleEngines() {
        val instrumentation = InstrumentationRegistry.getInstrumentation()
        val context = instrumentation.targetContext.applicationContext
        val engines = mutableListOf<FlutterEngine>()
        try {
            instrumentation.runOnMainSync {
                // These use the same automatic GeneratedPluginRegistrant path as
                // FlutterActivity and Workmanager's BackgroundWorker.
                engines += FlutterEngine(context)
                engines += FlutterEngine(context)
            }

            assertTrue(
                engines[0].plugins.has(PrayerReconciliationLockPlugin::class.java),
            )
            assertTrue(
                engines[1].plugins.has(PrayerReconciliationLockPlugin::class.java),
            )
        } finally {
            instrumentation.runOnMainSync { engines.forEach { it.destroy() } }
        }
    }
}
