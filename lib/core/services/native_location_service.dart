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
  });
}

class NativeLocationService {
  static const _channel = MethodChannel('com.mahmoudSafa.muslim/native_location');

  static bool get _isAndroid => Platform.isAndroid;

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

  static Future<NativeLocationResult?> getLastKnownLocation() async {
    if (!_isAndroid) return null;
    try {
      final result = await _channel.invokeMethod<Map<dynamic, dynamic>>(
        'getLastKnownLocation',
      );
      if (result != null) {
        return NativeLocationResult(
          latitude: (result['latitude'] as num).toDouble(),
          longitude: (result['longitude'] as num).toDouble(),
          accuracy: (result['accuracy'] as num?)?.toDouble() ?? 0.0,
          provider: (result['provider'] as String?) ?? 'unknown',
        );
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
        return NativeLocationResult(
          latitude: (result['latitude'] as num).toDouble(),
          longitude: (result['longitude'] as num).toDouble(),
          accuracy: (result['accuracy'] as num?)?.toDouble() ?? 0.0,
          provider: (result['provider'] as String?) ?? 'unknown',
        );
      }
    } on PlatformException catch (e) {
      debugPrint('⚠️ NativeLocationService.getCurrentLocation failed: ${e.message}');
    } catch (e) {
      debugPrint('⚠️ NativeLocationService.getCurrentLocation error: $e');
    }
    return null;
  }
}
