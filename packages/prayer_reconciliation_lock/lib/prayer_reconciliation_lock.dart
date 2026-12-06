import 'package:flutter/services.dart';

abstract interface class PrayerReconciliationLock {
  Future<T> protect<T>(Future<T> Function() operation);
}

class AndroidPrayerReconciliationLock implements PrayerReconciliationLock {
  AndroidPrayerReconciliationLock({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel(channelName);

  static const String channelName =
      'com.mahmoudsafa.muslim/prayer_reconciliation_lock';
  static const Duration acquisitionTimeout = Duration(seconds: 30);
  static int _nextRequestId = 0;

  final MethodChannel _channel;

  @override
  Future<T> protect<T>(Future<T> Function() operation) async {
    final requestId = '${_nextRequestId++}';
    final token = await _channel.invokeMethod<String>('acquire', {
      'requestId': requestId,
      'timeoutMillis': acquisitionTimeout.inMilliseconds,
    });
    if (token == null || token.isEmpty) {
      throw const PrayerReconciliationLockException(
        'Native prayer reconciliation lock returned no lease token.',
      );
    }

    try {
      return await operation();
    } finally {
      await _channel.invokeMethod<void>('release', {'token': token});
    }
  }
}

class NoopPrayerReconciliationLock implements PrayerReconciliationLock {
  const NoopPrayerReconciliationLock();

  @override
  Future<T> protect<T>(Future<T> Function() operation) => operation();
}

class PrayerReconciliationLockException implements Exception {
  const PrayerReconciliationLockException(this.message);

  final String message;

  @override
  String toString() => message;
}
