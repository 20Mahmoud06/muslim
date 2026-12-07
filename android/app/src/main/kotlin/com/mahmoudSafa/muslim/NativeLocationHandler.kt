package com.mahmoudSafa.muslim

import android.content.Context
import android.location.Criteria
import android.location.Location
import android.location.LocationListener
import android.location.LocationManager
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.os.Build
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.time.Instant
import java.time.ZoneId
import java.util.TimeZone
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

class NativeLocationHandler(private val context: Context) : MethodChannel.MethodCallHandler {

    companion object {
        private const val CHANNEL = "com.mahmoudSafa.muslim/native_location"
        private const val NETWORK_TIMEOUT_MS = 3000L
        private const val GPS_TIMEOUT_MS = 10000L
        private const val MAX_CURRENT_FIX_AGE_MS = 5 * 60 * 1000L
    }

    private val locationManager: LocationManager =
        context.getSystemService(Context.LOCATION_SERVICE) as LocationManager
    private val mainHandler = Handler(Looper.getMainLooper())

    fun register(engine: FlutterEngine) {
        MethodChannel(engine.dartExecutor.binaryMessenger, CHANNEL).setMethodCallHandler(this)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "getLocation" -> getLocation(result)
            "isLocationEnabled" -> isLocationEnabled(result)
            "getLastKnownLocation" -> getLastKnownLocation(result)
            "getTimeZoneInfo" -> getTimeZoneInfo(result)
            else -> result.notImplemented()
        }
    }

    private fun getTimeZoneInfo(result: MethodChannel.Result) {
        try {
            val nowMillis = System.currentTimeMillis()
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                val zone = ZoneId.systemDefault()
                result.success(
                    mapOf(
                        "identifier" to zone.id,
                        "offsetSeconds" to zone.rules
                            .getOffset(Instant.ofEpochMilli(nowMillis))
                            .totalSeconds,
                    ),
                )
            } else {
                // java.time is unavailable before API 26; Android's default
                // TimeZone retains the system Olson ID on the supported API 24+
                // range and supplies the effective offset for the same instant.
                val zone = TimeZone.getDefault()
                result.success(
                    mapOf(
                        "identifier" to zone.id,
                        "offsetSeconds" to zone.getOffset(nowMillis) / 1000,
                    ),
                )
            }
        } catch (_: Exception) {
            result.success(null)
        }
    }

    private fun isLocationEnabled(result: MethodChannel.Result) {
        try {
            val gps = locationManager.isProviderEnabled(LocationManager.GPS_PROVIDER)
            val network = locationManager.isProviderEnabled(LocationManager.NETWORK_PROVIDER)
            result.success(gps || network)
        } catch (_: Exception) {
            result.success(false)
        }
    }

    private fun getLastKnownLocation(result: MethodChannel.Result) {
        try {
            val loc = getAnyLastKnown()
            if (loc != null) {
                result.success(locationToMap(loc))
            } else {
                result.success(null)
            }
        } catch (_: Exception) {
            result.success(null)
        }
    }

    private fun getLocation(result: MethodChannel.Result) {
        Thread {
            try {
                val location = getCurrentLocation()
                mainHandler.post {
                    if (location != null) {
                        result.success(locationToMap(location))
                    } else {
                        result.error("LOCATION_FAILED", "No location available", null)
                    }
                }
            } catch (e: Exception) {
                mainHandler.post {
                    result.error("ERROR", e.message ?: "Unknown", null)
                }
            }
        }.start()
    }

    private fun getCurrentLocation(): Location? {
        val enabledProviders = locationManager.getProviders(true) ?: emptyList()

        // Step 1: try last known from any provider immediately (fastest)
        val anyLastKnown = getAnyLastKnown()
        if (anyLastKnown != null) return anyLastKnown

        // Step 2: try enabled providers in parallel using consecutive attempts
        // NETWORK first (fast, cell tower/WiFi based)
        if (enabledProviders.contains(LocationManager.NETWORK_PROVIDER)) {
            val loc = requestFreshLocation(LocationManager.NETWORK_PROVIDER, NETWORK_TIMEOUT_MS)
            if (loc != null) return loc
        }

        // GPS as second choice (slow but accurate)
        if (enabledProviders.contains(LocationManager.GPS_PROVIDER)) {
            val loc = requestFreshLocation(LocationManager.GPS_PROVIDER, GPS_TIMEOUT_MS)
            if (loc != null) return loc
        }

        // PASSIVE provider (listens to other apps' requests)
        if (enabledProviders.contains(LocationManager.PASSIVE_PROVIDER)) {
            val loc = requestFreshLocation(LocationManager.PASSIVE_PROVIDER, 2000L)
            if (loc != null) return loc
        }

        // Step 3: try last known from any provider even if stale
        return getAnyLastKnown(true)
    }

    private fun getAnyLastKnown(includeStale: Boolean = false): Location? {
        val providers = locationManager.allProviders ?: return null
        var best: Location? = null

        for (provider in providers) {
            try {
                val loc = locationManager.getLastKnownLocation(provider)
                if (loc != null) {
                    val ageNanos = SystemClock.elapsedRealtimeNanos() -
                        loc.elapsedRealtimeNanos
                    val isFresh = loc.time > 0L &&
                        loc.elapsedRealtimeNanos > 0L &&
                        ageNanos >= 0L &&
                        ageNanos <= TimeUnit.MILLISECONDS.toNanos(MAX_CURRENT_FIX_AGE_MS)
                    if (isFresh) return loc
                    if (includeStale && (best == null ||
                            loc.elapsedRealtimeNanos > best.elapsedRealtimeNanos)) {
                        best = loc
                    }
                }
            } catch (_: Exception) {}
        }
        return best
    }

    private fun requestFreshLocation(provider: String, timeoutMs: Long): Location? {
        val latch = CountDownLatch(1)
        var result: Location? = null

        val listener = object : LocationListener {
            override fun onLocationChanged(location: Location) {
                if (result == null) {
                    result = location
                    latch.countDown()
                }
            }
            override fun onStatusChanged(provider: String?, status: Int, extras: Bundle?) {}
            override fun onProviderEnabled(provider: String) {}
            override fun onProviderDisabled(provider: String) {}
        }

        try {
            locationManager.requestLocationUpdates(
                provider, 0L, 0f, listener, Looper.getMainLooper()
            )
            latch.await(timeoutMs, TimeUnit.MILLISECONDS)
        } catch (_: Exception) {
        } finally {
            locationManager.removeUpdates(listener)
        }

        return result
    }

    private fun locationToMap(location: Location): Map<String, Any> {
        val elapsedRealtimeNanos = location.elapsedRealtimeNanos
        val elapsedAgeNanos = SystemClock.elapsedRealtimeNanos() - elapsedRealtimeNanos
        val elapsedAgeMillis = if (
            elapsedRealtimeNanos > 0L && elapsedAgeNanos >= 0L
        ) {
            TimeUnit.NANOSECONDS.toMillis(elapsedAgeNanos)
        } else {
            -1L
        }
        return mapOf(
            "latitude" to location.latitude,
            "longitude" to location.longitude,
            "accuracy" to location.accuracy.toDouble(),
            "provider" to (location.provider ?: "unknown"),
            // Preserve the fix's wall-clock timestamp for Geolocator Position.
            "timestampMillis" to location.time,
            // Monotonic age is robust to wall-clock/timezone changes.
            "elapsedAgeMillis" to elapsedAgeMillis,
        )
    }
}
