import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:muslim/core/models/saved_location_snapshot.dart';
import 'package:muslim/core/services/device_time_zone_service.dart';
import 'package:muslim/core/services/native_location_service.dart';
import 'package:muslim/features/home/widgets/heading.dart';
import 'package:muslim/features/notifications/services/notification_service.dart';
import 'package:muslim/features/notifications/services/prayer_notification_reconciler.dart';
import 'package:muslim/features/prayer_times/models/prayer_times_model.dart';
import 'package:muslim/features/prayer_times/services/prayer_times_service.dart';
import 'package:muslim/features/prayer_times/services/location_resume_coordinator.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    await initializeDateFormatting('ar');
    SharedPreferences.setMockInitialValues({
      'saved_location_snapshot_v1': _fixedSnapshot().encode(),
    });
    PrayerTimesService.resetLocationStateForTesting();
    DeviceTimeZoneService.nativeInfoOverride = () async =>
        const NativeTimeZoneInfo(
          identifier: 'Africa/Cairo',
          offsetSeconds: 7200,
        );
    NotificationService.resetReconciliationCoalescingForTesting();
    NotificationService.reconciliationOverride = () async =>
        const PrayerReconciliationResult(success: true);
  });

  tearDown(() {
    PrayerTimesService.resetLocationStateForTesting();
    NotificationService.resetReconciliationCoalescingForTesting();
    DeviceTimeZoneService.resetForTesting();
  });

  testWidgets('expired displayed prayer does not load again every second', (
    tester,
  ) async {
    var calculations = 0;
    PrayerTimesService.prayerCalculationOverride =
        ({required latitude, required longitude, required localDate}) async {
          calculations++;
          return _prayerModel(nextPrayerTime: DateTime(2020));
        };

    await _mountHeading(tester);
    await tester.pump(const Duration(milliseconds: 20));
    expect(calculations, 1);

    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(milliseconds: 20));
    expect(calculations, 2);

    await tester.pump(const Duration(seconds: 6));
    expect(calculations, 2);
  });

  testWidgets('automatic save by the active load does not queue a reload', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    PrayerTimesService.resetLocationStateForTesting();
    var acquisitions = 0;
    var calculations = 0;
    PrayerTimesService.locationPermissionOverride = () async => true;
    PrayerTimesService.lastKnownLocationOverride = () async => null;
    PrayerTimesService.nativeCurrentLocationOverride = () async => null;
    PrayerTimesService.locationFallbackOverride = () async {
      acquisitions++;
      return _position(40.7128, -74.006);
    };
    PrayerTimesService.cityNameOverride = (_, _) async => 'New York';
    PrayerTimesService.prayerCalculationOverride =
        ({required latitude, required longitude, required localDate}) async {
          calculations++;
          return _prayerModel(
            nextPrayerTime: DateTime.now().add(const Duration(hours: 1)),
          );
        };

    await _mountHeading(tester);

    expect(acquisitions, 1);
    expect(calculations, 1);
    expect((await PrayerTimesService.getSavedLocation())?['city'], 'New York');
  });

  testWidgets(
    'external manual revision during calculation loads latest location',
    (tester) async {
      final firstCalculation = Completer<PrayerTimesModel?>();
      final calculationCoordinates = <(double, double)>[];
      PrayerTimesService.prayerCalculationOverride =
          ({required latitude, required longitude, required localDate}) {
            calculationCoordinates.add((latitude, longitude));
            if (calculationCoordinates.length == 1) {
              return firstCalculation.future;
            }
            return Future.value(
              _prayerModel(
                nextPrayerTime: DateTime.now().add(const Duration(hours: 1)),
              ),
            );
          };

      await _mountHeading(tester);
      await tester.pump(const Duration(milliseconds: 10));
      expect(calculationCoordinates, [(30.0444, 31.2357)]);

      await tester.runAsync(
        () => PrayerTimesService.setManualLocation(
          latitude: 35.6762,
          longitude: 139.6503,
          city: 'Tokyo',
        ),
      );
      firstCalculation.complete(_prayerModel(nextPrayerTime: DateTime.now()));
      for (var frame = 0; frame < 10; frame++) {
        await tester.pump(const Duration(milliseconds: 20));
      }

      expect(calculationCoordinates.length, greaterThanOrEqualTo(2));
      expect(calculationCoordinates.last, (35.6762, 139.6503));
    },
  );

  testWidgets(
    'independent automatic location save during calculation loads new coordinates',
    (tester) async {
      SharedPreferences.setMockInitialValues({
        'saved_location_snapshot_v1': SavedLocationSnapshot(
          latitude: 30.0444,
          longitude: 31.2357,
          city: 'Cairo',
          source: 'gps',
          mode: 'automatic',
          checkedAtMillis: DateTime.now().millisecondsSinceEpoch,
        ).encode(),
      });
      final firstCalculation = Completer<PrayerTimesModel?>();
      final calculationCoordinates = <(double, double)>[];
      PrayerTimesService.prayerCalculationOverride =
          ({required latitude, required longitude, required localDate}) {
            calculationCoordinates.add((latitude, longitude));
            if (calculationCoordinates.length == 1) {
              return firstCalculation.future;
            }
            return Future.value(
              _prayerModel(
                nextPrayerTime: DateTime.now().add(const Duration(hours: 1)),
              ),
            );
          };

      await _mountHeading(tester);
      expect(calculationCoordinates, [(30.0444, 31.2357)]);

      await tester.runAsync(
        () => PrayerTimesService.saveLocation(
          _position(37.7749, -122.4194),
          'San Francisco',
          expectedGeneration: PrayerTimesService.beginAutomaticLocationUpdate(),
        ),
      );
      firstCalculation.complete(_prayerModel(nextPrayerTime: DateTime.now()));
      for (var frame = 0; frame < 12; frame++) {
        await tester.pump(const Duration(milliseconds: 20));
      }

      expect(calculationCoordinates.length, greaterThanOrEqualTo(2));
      expect(calculationCoordinates.last, (37.7749, -122.4194));
      expect(
        (await PrayerTimesService.getSavedLocation())?['city'],
        'San Francisco',
      );
    },
  );

  testWidgets('manual selection wins a race with an automatic GPS lookup', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    PrayerTimesService.resetLocationStateForTesting();
    final acquisitionStarted = Completer<void>();
    final acquisition = Completer<Position?>();
    final calculationCoordinates = <(double, double)>[];
    PrayerTimesService.locationPermissionOverride = () async => true;
    PrayerTimesService.lastKnownLocationOverride = () async => null;
    PrayerTimesService.currentLocationOverride = () {
      if (!acquisitionStarted.isCompleted) acquisitionStarted.complete();
      return acquisition.future;
    };
    PrayerTimesService.cityNameOverride = (_, _) async => 'Old GPS result';
    PrayerTimesService.prayerCalculationOverride =
        ({required latitude, required longitude, required localDate}) async {
          calculationCoordinates.add((latitude, longitude));
          return _prayerModel(
            nextPrayerTime: DateTime.now().add(const Duration(hours: 1)),
          );
        };

    await _mountHeading(tester);
    await acquisitionStarted.future;
    await tester.runAsync(
      () => PrayerTimesService.setManualLocation(
        latitude: 30.0444,
        longitude: 31.2357,
        city: 'Cairo',
      ),
    );
    acquisition.complete(_position(40.7128, -74.006));
    for (var frame = 0; frame < 30; frame++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    final saved = await PrayerTimesService.getSavedLocation();
    expect(saved?['city'], 'Cairo');
    expect(saved?['latitude'], 30.0444);
    expect(calculationCoordinates, isEmpty);
  });

  testWidgets(
    'Fixed-mode timezone resume recalculates saved coordinates and reconciles',
    (tester) async {
      final coordinates = <(double, double)>[];
      var zone = const NativeTimeZoneInfo(
        identifier: 'Zone/A',
        offsetSeconds: 3600,
      );
      DeviceTimeZoneService.nativeInfoOverride = () async => zone;
      PrayerTimesService.prayerCalculationOverride =
          ({required latitude, required longitude, required localDate}) async {
            coordinates.add((latitude, longitude));
            return _prayerModel(
              nextPrayerTime: DateTime.now().add(const Duration(hours: 1)),
            );
          };
      var reconciliations = 0;
      NotificationService.reconciliationOverride = () async {
        reconciliations++;
        return const PrayerReconciliationResult(success: true);
      };

      await _mountHeading(tester);
      expect(coordinates, [(30.0444, 31.2357)]);
      final reconciliationsBeforeResume = reconciliations;

      final coordinator = LocationResumeCoordinator(
        isFixedLocation: PrayerTimesService.isManualLocation,
        locationRevision: () => PrayerTimesService.locationRevision.value,
        locationReconciliationKey: (revision) =>
            NotificationService.locationRevisionCoalescingKey(
              revision: revision,
              localDate: DateTime(2026, 12, 7),
            ),
        checkAutomaticLocation: () async =>
            fail('Fixed mode must not check GPS'),
        reconcilePrayerNotifications: (key) async {
          final result = await NotificationService.reconcilePrayerNotifications(
            coalescingKey: key,
          );
          return result.success &&
              result.scheduleFailures.isEmpty &&
              result.cancellationFailures.isEmpty;
        },
        refreshPrayerTimesForTimeZone: PrayerTimesService.notifyTimeZoneChanged,
        currentTimeZoneKey: () async =>
            (await DeviceTimeZoneService.current()).keySegment,
      );

      await coordinator.onResume(isAndroid: false);
      zone = const NativeTimeZoneInfo(
        identifier: 'Zone/B',
        offsetSeconds: 3600,
      );
      await coordinator.onResume(isAndroid: false);
      for (var frame = 0; frame < 8; frame++) {
        await tester.pump(const Duration(milliseconds: 20));
      }

      expect(coordinates.length, 2);
      expect(coordinates.last, (30.0444, 31.2357));
      expect(reconciliations, reconciliationsBeforeResume + 1);
    },
  );

  testWidgets('failed refresh stops retrying and location revision retries', (
    tester,
  ) async {
    var calculations = 0;
    PrayerTimesService.prayerCalculationOverride =
        ({required latitude, required longitude, required localDate}) async {
          calculations++;
          if (calculations == 2) return null;
          return _prayerModel(
            nextPrayerTime: calculations == 1
                ? DateTime(2020)
                : DateTime.now().add(const Duration(hours: 1)),
          );
        };

    await _mountHeading(tester);
    for (var frame = 0; frame < 10; frame++) {
      await tester.pump(const Duration(milliseconds: 20));
    }
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(milliseconds: 20));
    expect(calculations, 2);

    await tester.pump(const Duration(seconds: 5));
    expect(calculations, 2);

    _emitExternalLocationRevision();
    for (var frame = 0; frame < 10; frame++) {
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(calculations, 3);
    await tester.pump(const Duration(seconds: 4));
    expect(calculations, 3);
  });

  testWidgets('timer and location revision do not overlap a load', (
    tester,
  ) async {
    final secondCalculation = Completer<PrayerTimesModel?>();
    var calculations = 0;
    var activeCalculations = 0;
    var maximumActiveCalculations = 0;
    PrayerTimesService.prayerCalculationOverride =
        ({required latitude, required longitude, required localDate}) async {
          calculations++;
          activeCalculations++;
          if (activeCalculations > maximumActiveCalculations) {
            maximumActiveCalculations = activeCalculations;
          }
          try {
            if (calculations == 2) return await secondCalculation.future;
            return _prayerModel(
              nextPrayerTime: calculations == 1
                  ? DateTime(2020)
                  : DateTime.now().add(const Duration(hours: 1)),
            );
          } finally {
            activeCalculations--;
          }
        };

    await _mountHeading(tester);
    await tester.pump(const Duration(milliseconds: 20));
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(milliseconds: 20));
    expect(calculations, 2);
    expect(activeCalculations, 1);

    _emitExternalLocationRevision();
    await tester.pump(const Duration(milliseconds: 20));
    expect(calculations, 2);
    expect(maximumActiveCalculations, 1);

    secondCalculation.complete(_prayerModel(nextPrayerTime: DateTime(2020)));
    await tester.pump(const Duration(milliseconds: 20));
    expect(calculations, 3);
    expect(maximumActiveCalculations, 1);
  });

  testWidgets('disposing during a load prevents later widget state updates', (
    tester,
  ) async {
    final calculation = Completer<PrayerTimesModel?>();
    var calculations = 0;
    PrayerTimesService.prayerCalculationOverride =
        ({required latitude, required longitude, required localDate}) {
          calculations++;
          return calculation.future;
        };

    await _mountHeading(tester);
    await tester.pump(const Duration(milliseconds: 20));
    expect(calculations, 1);

    await tester.pumpWidget(const SizedBox.shrink());
    calculation.complete(_prayerModel(nextPrayerTime: DateTime.now()));
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));

    expect(tester.takeException(), isNull);
  });
}

void _emitExternalLocationRevision() {
  PrayerTimesService.locationRevision.value++;
  PrayerTimesService.locationRevisionChange.value = LocationRevisionChange(
    revision: PrayerTimesService.locationRevision.value,
    origin: Object(),
  );
}

Future<void> _mountHeading(WidgetTester tester) async {
  tester.view.physicalSize = const Size(800, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    ScreenUtilInit(
      designSize: const Size(800, 690),
      builder: (_, _) => const MaterialApp(home: Scaffold(body: Heading())),
    ),
  );
  for (var frame = 0; frame < 8; frame++) {
    await tester.pump(const Duration(milliseconds: 20));
  }
}

SavedLocationSnapshot _fixedSnapshot() => SavedLocationSnapshot(
  latitude: 30.0444,
  longitude: 31.2357,
  city: 'Cairo',
  source: 'manual',
  mode: 'fixed',
  checkedAtMillis: DateTime.now().millisecondsSinceEpoch,
);

Position _position(double latitude, double longitude) => Position(
  latitude: latitude,
  longitude: longitude,
  timestamp: DateTime.now(),
  accuracy: 5,
  altitude: 0,
  altitudeAccuracy: 0,
  heading: 0,
  headingAccuracy: 0,
  speed: 0,
  speedAccuracy: 0,
);

PrayerTimesModel _prayerModel({required DateTime nextPrayerTime}) {
  final now = DateTime.now();
  return PrayerTimesModel(
    fajr: now.add(const Duration(hours: 2)),
    sunrise: now.add(const Duration(hours: 3)),
    dhuhr: now.add(const Duration(hours: 5)),
    asr: now.add(const Duration(hours: 8)),
    maghrib: now.add(const Duration(hours: 11)),
    isha: now.add(const Duration(hours: 14)),
    currentPrayer: 'asr',
    nextPrayer: 'maghrib',
    nextPrayerTime: nextPrayerTime,
  );
}
