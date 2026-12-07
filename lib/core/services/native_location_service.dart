import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

class NativeLocationResult {
  final double latitude;
  final double longitude;
  final double accuracy;
  final String provider;

  NativeLocationResult({
    required this.latitude,
    required this.longitude,
    required this.accuracy,
    required this.provider,
    required this.timestamp,
    required this.elapsedAgeMillis,
  });

  /// Wall-clock timestamp supplied by Android's source Location.
  final DateTime? timestamp;

  /// Monotonic age at the time Android serialized the source Location.
  /// Negative values mean Android could not establish a safe age.
  final int elapsedAgeMillis;
}

class NativeTimeZoneInfo {
  const NativeTimeZoneInfo({
    required this.identifier,
    required this.offsetSeconds,
  });

  final String identifier;
  final int offsetSeconds;
}

class NativeLocationService {
  static const _channel = MethodChannel(
    'com.mahmoudSafa.muslim/native_location',
  );

  @visibleForTesting
  static bool? androidOverride;

  @visibleForTesting
  static const MethodChannel methodChannelForTesting = _channel;

  static bool get _isAndroid => androidOverride ?? Platform.isAndroid;

  static Future<bool> isLocationEnabled() async {
    if (!_isAndroid) return true;
    try {
      final result = await _channel.invokeMethod<bool>('isLocationEnabled');
      return result ?? false;
    } catch (e) {
      debugPrint('⚠️ NativeLocationService.isLocationEnabled error: $e');
      return false;
    }
  }

  static Future<NativeTimeZoneInfo?> getTimeZoneInfo() async {
    try {
      final result = await _channel.invokeMethod<Map<dynamic, dynamic>>(
        'getTimeZoneInfo',
      );
      final identifier = result?['identifier'];
      final offsetSeconds = result?['offsetSeconds'];
      if (identifier is String &&
          identifier.trim().isNotEmpty &&
          offsetSeconds is int &&
          offsetSeconds.abs() <= 86400) {
        return NativeTimeZoneInfo(
          identifier: identifier,
          offsetSeconds: offsetSeconds,
        );
      }
    } catch (error) {
      debugPrint('Native timezone lookup failed: $error');
    }
    return null;
  }

  static Future<NativeLocationResult?> getLastKnownLocation() async {
    if (!_isAndroid) return null;
    try {
      final result = await _channel.invokeMethod<Map<dynamic, dynamic>>(
        'getLastKnownLocation',
      );
      if (result != null) {
        return _parseLocation(result);
      }
    } catch (e) {
      debugPrint('⚠️ NativeLocationService.getLastKnownLocation error: $e');
    }
    return null;
  }

  static Future<NativeLocationResult?> getCurrentLocation() async {
    if (!_isAndroid) return null;
    try {
      final result = await _channel.invokeMethod<Map<dynamic, dynamic>>(
        'getLocation',
      );
      if (result != null) {
        return _parseLocation(result);
      }
    } on PlatformException catch (e) {
      debugPrint(
        '⚠️ NativeLocationService.getCurrentLocation failed: ${e.message}',
      );
    } catch (e) {
      debugPrint('⚠️ NativeLocationService.getCurrentLocation error: $e');
    }
    return null;
  }

  static NativeLocationResult _parseLocation(Map<dynamic, dynamic> result) {
    DateTime? timestamp;
    final timestampValue = result['timestampMillis'];
    if (timestampValue is num &&
        timestampValue.isFinite &&
        timestampValue > 0 &&
        timestampValue <= 8640000000000000) {
      try {
        timestamp = DateTime.fromMillisecondsSinceEpoch(timestampValue.toInt());
      } catch (_) {
        timestamp = null;
      }
    }

    final ageValue = result['elapsedAgeMillis'];
    final elapsedAgeMillis =
        ageValue is num &&
            ageValue.isFinite &&
            ageValue >= 0 &&
            ageValue <= 8640000000000000
        ? ageValue.toInt()
        : -1;

    return NativeLocationResult(
      latitude: (result['latitude'] as num).toDouble(),
      longitude: (result['longitude'] as num).toDouble(),
      accuracy: (result['accuracy'] as num?)?.toDouble() ?? 0.0,
      provider: (result['provider'] as String?) ?? 'unknown',
      timestamp: timestamp,
      elapsedAgeMillis: elapsedAgeMillis,
    );
  }
}
