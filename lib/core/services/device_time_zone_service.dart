import 'package:flutter/foundation.dart';

import 'native_location_service.dart';

@immutable
class DeviceTimeZoneContext {
  const DeviceTimeZoneContext({
    required this.identifier,
    required this.offsetSeconds,
    required this.isCanonical,
  });

  final String identifier;
  final int offsetSeconds;
  final bool isCanonical;

  String get keySegment => '$identifier:$offsetSeconds';
}

class DeviceTimeZoneService {
  @visibleForTesting
  static Future<NativeTimeZoneInfo?> Function()? nativeInfoOverride;
  @visibleForTesting
  static DateTime Function()? fallbackNowOverride;

  static Future<DeviceTimeZoneContext> current() async {
    final info = nativeInfoOverride == null
        ? await NativeLocationService.getTimeZoneInfo()
        : await nativeInfoOverride!.call();
    if (info != null) {
      return DeviceTimeZoneContext(
        identifier: info.identifier,
        offsetSeconds: info.offsetSeconds,
        isCanonical: true,
      );
    }

    // DateTime exposes a runtime timezone label rather than a guaranteed IANA
    // identifier. Keep this deterministic fallback for unsupported platforms
    // and native-channel failures.
    final now = fallbackNowOverride?.call() ?? DateTime.now();
    return DeviceTimeZoneContext(
      identifier: now.timeZoneName,
      offsetSeconds: now.timeZoneOffset.inSeconds,
      isCanonical: false,
    );
  }

  @visibleForTesting
  static void resetForTesting() {
    nativeInfoOverride = null;
    fallbackNowOverride = null;
  }
}
