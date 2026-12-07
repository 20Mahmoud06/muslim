import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:muslim/core/models/saved_location_snapshot.dart';
import 'package:muslim/core/services/device_time_zone_service.dart';
import 'package:muslim/core/services/native_location_service.dart';
import 'package:muslim/features/home/widgets/prayer_times.dart';
import 'package:muslim/features/home/widgets/prayer_times_row.dart';
import 'package:muslim/features/notifications/services/notification_service.dart';
import 'package:muslim/features/notifications/services/prayer_notification_reconciler.dart';
import 'package:muslim/features/prayer_times/models/prayer_times_model.dart';
import 'package:muslim/features/prayer_times/services/prayer_times_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    PrayerTimesService.resetLocationStateForTesting();
    NotificationService.resetReconciliationCoalescingForTesting();
    DeviceTimeZoneService.nativeInfoOverride = () async =>
        const NativeTimeZoneInfo(
          identifier: 'Africa/Cairo',
          offsetSeconds: 7200,
        );
  });

  tearDown(() {
    PrayerTimesService.resetLocationStateForTesting();
    NotificationService.resetReconciliationCoalescingForTesting();
    DeviceTimeZoneService.resetForTesting();
  });

  testWidgets('discards an older location calculation after a newer revision', (
    tester,
  ) async {
    await initializeDateFormatting('ar');
    SharedPreferences.setMockInitialValues({
      'saved_location_snapshot_v1': _snapshot(
        latitude: 10,
        longitude: 20,
        city: 'Old location',
      ).encode(),
    });
    final oldCalculation = Completer<PrayerTimesModel?>();
    final oldStarted = Completer<void>();
    final oldModel = _model(1);
    final newModel = _model(2);
    var calculations = 0;
    PrayerTimesService.prayerCalculationOverride =
        ({required latitude, required longitude, required localDate}) {
          calculations++;
          if (latitude == 10) {
            oldStarted.complete();
            return oldCalculation.future;
          }
          return Future.value(newModel);
        };
    NotificationService.reconciliationOverride = () async =>
        const PrayerReconciliationResult(success: true);

    await tester.pumpWidget(
      ScreenUtilInit(
        designSize: const Size(360, 690),
        builder: (_, _) =>
            const MaterialApp(home: Scaffold(body: PrayerTimesWidget())),
      ),
    );
    await tester.pump(const Duration(milliseconds: 10));
    expect(oldStarted.isCompleted, isTrue);

    SharedPreferences.setMockInitialValues({
      'saved_location_snapshot_v1': _snapshot(
        latitude: 30,
        longitude: 31,
        city: 'New location',
      ).encode(),
    });
    PrayerTimesService.locationRevision.value++;
    oldCalculation.complete(oldModel);
    for (var frame = 0; frame < 12; frame++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    final row = tester.widget<PrayerTimesRow>(find.byType(PrayerTimesRow));
    expect(identical(row.prayerTimes, newModel), isTrue);
    expect(calculations, 2);
  });
}

SavedLocationSnapshot _snapshot({
  required double latitude,
  required double longitude,
  required String city,
}) => SavedLocationSnapshot(
  latitude: latitude,
  longitude: longitude,
  city: city,
  source: 'manual',
  mode: 'fixed',
  checkedAtMillis: DateTime.now().millisecondsSinceEpoch,
);

PrayerTimesModel _model(int hour) {
  final base = DateTime(2030, 1, 1, hour);
  return PrayerTimesModel(
    fajr: base,
    sunrise: base.add(const Duration(hours: 1)),
    dhuhr: base.add(const Duration(hours: 2)),
    asr: base.add(const Duration(hours: 3)),
    maghrib: base.add(const Duration(hours: 4)),
    isha: base.add(const Duration(hours: 5)),
    currentPrayer: 'fajr',
    nextPrayer: 'dhuhr',
    nextPrayerTime: base.add(const Duration(hours: 2)),
  );
}
