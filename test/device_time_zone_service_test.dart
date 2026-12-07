import 'package:flutter_test/flutter_test.dart';
import 'package:muslim/core/services/device_time_zone_service.dart';
import 'package:muslim/core/services/native_location_service.dart';

void main() {
  setUp(DeviceTimeZoneService.resetForTesting);
  tearDown(DeviceTimeZoneService.resetForTesting);

  test(
    'uses the OS timezone identifier and current offset when available',
    () async {
      DeviceTimeZoneService.nativeInfoOverride = () async =>
          const NativeTimeZoneInfo(
            identifier: 'Africa/Cairo',
            offsetSeconds: 7200,
          );

      final first = await DeviceTimeZoneService.current();
      final second = await DeviceTimeZoneService.current();

      expect(first.identifier, 'Africa/Cairo');
      expect(first.offsetSeconds, 7200);
      expect(first.isCanonical, isTrue);
      expect(first.keySegment, 'Africa/Cairo:7200');
      expect(second.keySegment, first.keySegment);
    },
  );

  test(
    'unsupported-platform fallback is deterministic and marked noncanonical',
    () async {
      DeviceTimeZoneService.nativeInfoOverride = () async => null;
      DeviceTimeZoneService.fallbackNowOverride = () =>
          DateTime(2026, 7, 1, 12).toUtc();

      final first = await DeviceTimeZoneService.current();
      final second = await DeviceTimeZoneService.current();

      expect(first.identifier, 'UTC');
      expect(first.offsetSeconds, 0);
      expect(first.isCanonical, isFalse);
      expect(second.keySegment, first.keySegment);
    },
  );
}
