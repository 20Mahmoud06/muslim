import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:muslim/core/services/native_location_service.dart';
import 'package:muslim/core/services/device_time_zone_service.dart';
import 'package:muslim/core/models/saved_location_snapshot.dart';
import 'package:muslim/features/prayer_times/services/prayer_times_service.dart';
import 'package:muslim/features/notifications/services/notification_service.dart';
import 'package:muslim/features/notifications/services/prayer_notification_reconciler.dart';
import 'package:muslim/features/prayer_times/models/prayer_times_model.dart';
import 'package:muslim/features/prayer_times/services/location_resume_coordinator.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('failed location lookup fallback', () {
    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      PrayerTimesService.resetLocationStateForTesting();
      NotificationService.resetReconciliationCoalescingForTesting();
      NativeLocationService.androidOverride = null;
      DeviceTimeZoneService.resetForTesting();
      DeviceTimeZoneService.nativeInfoOverride = () async =>
          const NativeTimeZoneInfo(
            identifier: 'Africa/Cairo',
            offsetSeconds: 7200,
          );
    });

    test('a fresh install defaults to Automatic Location', () async {
      expect(await PrayerTimesService.isManualLocation(), isFalse);
      expect(await PrayerTimesService.getSavedLocation(), isNull);
    });

    test(
      'an absent snapshot permits first-run Automatic location lookup',
      () async {
        var acquisitions = 0;
        PrayerTimesService.lastKnownLocationOverride = () async => null;
        PrayerTimesService.currentLocationOverride = () async {
          acquisitions++;
          return _position(40.7128, -74.006);
        };
        PrayerTimesService.cityNameOverride = (_, _) async => 'New York';

        final result = await PrayerTimesService.checkAndUpdateLocation();

        expect(acquisitions, 1);
        expect(result?['latitude'], 40.7128);
        expect(
          (await PrayerTimesService.getSavedLocation())?['mode'],
          'automatic',
        );
      },
    );

    test(
      'quarantine after native acquisition prevents geocoding and automatic commit',
      () async {
        final previous = SavedLocationSnapshot(
          latitude: 40.7128,
          longitude: -74.006,
          city: 'New York',
          source: 'gps',
          mode: 'automatic',
          checkedAtMillis: 1,
        );
        SharedPreferences.setMockInitialValues({
          'saved_location_snapshot_v1': previous.encode(),
        });
        final acquisitionStarted = Completer<void>();
        final acquisition = Completer<Position?>();
        var geocodingCalls = 0;
        var snapshotWriteCalls = 0;
        PrayerTimesService.locationPermissionOverride = () async => true;
        PrayerTimesService.lastKnownLocationOverride = () async => null;
        PrayerTimesService.currentLocationOverride = () {
          if (!acquisitionStarted.isCompleted) acquisitionStarted.complete();
          return acquisition.future;
        };
        PrayerTimesService.cityNameOverride = (_, _) async {
          geocodingCalls++;
          return 'San Francisco';
        };

        final lookup = PrayerTimesService.checkAndUpdateLocation();
        await acquisitionStarted.future;

        PrayerTimesService.locationSnapshotWriteOverride = (_, _) async {
          snapshotWriteCalls++;
          return false;
        };
        PrayerTimesService.locationSnapshotReloadOverride = () async {
          throw StateError('platform preferences unavailable');
        };
        final failedCommit = await PrayerTimesService.saveLocation(
          _position(37.7749, -122.4194),
          'San Francisco',
          expectedGeneration: PrayerTimesService.beginAutomaticLocationUpdate(),
        );
        expect(failedCommit, isFalse);

        acquisition.complete(_position(37.7749, -122.4194));
        expect(await lookup, isNull);
        expect(geocodingCalls, 0);
        expect(snapshotWriteCalls, 1);
        expect(await PrayerTimesService.getSavedLocation(), isNull);
      },
    );

    for (final durableValue in <String?>[null, '{malformed']) {
      test(
        'successful reload with ${durableValue == null ? 'absent' : 'malformed'} snapshot stays quarantined',
        () async {
          await PrayerTimesService.setManualLocation(
            latitude: 35.6762,
            longitude: 139.6503,
            city: 'Tokyo',
          );
          final prefs = await SharedPreferences.getInstance();
          PrayerTimesService.locationSnapshotWriteOverride =
              (key, value) async {
                await prefs.setString(key, value);
                return false;
              };
          PrayerTimesService.locationSnapshotReloadOverride = () async {
            SharedPreferences.setMockInitialValues({
              if (durableValue != null)
                'saved_location_snapshot_v1': durableValue,
            });
            await (await SharedPreferences.getInstance()).reload();
          };

          await expectLater(
            PrayerTimesService.setManualLocation(
              latitude: 40.7128,
              longitude: -74.006,
              city: 'New York',
            ),
            throwsStateError,
          );
          expect(
            await PrayerTimesService.getLocationModeState(),
            LocationSnapshotStateKind.quarantined,
          );

          var acquisitions = 0;
          PrayerTimesService.currentLocationOverride = () async {
            acquisitions++;
            return _position(51.5072, -0.1276);
          };
          expect(await PrayerTimesService.checkAndUpdateLocation(), isNull);
          expect(acquisitions, 0);
        },
      );
    }

    test(
      'valid Fixed value from reload clears quarantine and suppresses GPS',
      () async {
        await PrayerTimesService.setManualLocation(
          latitude: 35.6762,
          longitude: 139.6503,
          city: 'Tokyo',
        );
        final fixedRaw = (await SharedPreferences.getInstance()).getString(
          'saved_location_snapshot_v1',
        )!;
        final prefs = await SharedPreferences.getInstance();
        PrayerTimesService.locationSnapshotWriteOverride = (key, value) async {
          await prefs.setString(key, value);
          return false;
        };
        PrayerTimesService.locationSnapshotReloadOverride = () async {
          SharedPreferences.setMockInitialValues({
            'saved_location_snapshot_v1': fixedRaw,
          });
          await (await SharedPreferences.getInstance()).reload();
        };
        await expectLater(
          PrayerTimesService.setManualLocation(
            latitude: 40.7128,
            longitude: -74.006,
            city: 'New York',
          ),
          throwsStateError,
        );

        var acquisitions = 0;
        PrayerTimesService.currentLocationOverride = () async {
          acquisitions++;
          return _position(51.5072, -0.1276);
        };
        expect(await PrayerTimesService.isManualLocation(), isTrue);
        expect((await PrayerTimesService.getSavedLocation())?['city'], 'Tokyo');
        expect(
          (await PrayerTimesService.checkAndUpdateLocation())?['city'],
          'Tokyo',
        );
        expect(acquisitions, 0);
      },
    );

    test(
      'valid Automatic value from reload restores automatic lookup',
      () async {
        final automaticRaw = SavedLocationSnapshot(
          latitude: 40.7128,
          longitude: -74.006,
          city: 'New York',
          source: 'gps',
          mode: 'automatic',
          checkedAtMillis: 1,
        ).encode();
        SharedPreferences.setMockInitialValues({
          'saved_location_snapshot_v1': automaticRaw,
        });
        final prefs = await SharedPreferences.getInstance();
        PrayerTimesService.locationSnapshotWriteOverride = (key, value) async {
          await prefs.setString(key, value);
          return false;
        };
        PrayerTimesService.locationSnapshotReloadOverride = () async {
          SharedPreferences.setMockInitialValues({
            'saved_location_snapshot_v1': automaticRaw,
          });
          await (await SharedPreferences.getInstance()).reload();
        };
        await expectLater(
          PrayerTimesService.setManualLocation(
            latitude: 35.6762,
            longitude: 139.6503,
            city: 'Tokyo',
          ),
          throwsStateError,
        );
        expect(
          await PrayerTimesService.getLocationModeState(),
          LocationSnapshotStateKind.automatic,
        );

        var acquisitions = 0;
        PrayerTimesService.locationPermissionOverride = () async => true;
        PrayerTimesService.lastKnownLocationOverride = () async => null;
        PrayerTimesService.currentLocationOverride = () async {
          acquisitions++;
          return _position(40.713, -74.006);
        };
        PrayerTimesService.cityNameOverride = (_, _) async => 'New York';
        await PrayerTimesService.checkAndUpdateLocation();
        expect(acquisitions, 1);
      },
    );

    test(
      'quarantined snapshot blocks GPS and automatic commits until durable reload',
      () async {
        await PrayerTimesService.setManualLocation(
          latitude: 35.6762,
          longitude: 139.6503,
          city: 'Tokyo',
        );
        final prefs = await SharedPreferences.getInstance();
        final durableFixed = prefs.getString('saved_location_snapshot_v1')!;
        PrayerTimesService.locationSnapshotWriteOverride = (key, value) async {
          await (await SharedPreferences.getInstance()).setString(key, value);
          return false;
        };
        PrayerTimesService.locationSnapshotReloadOverride = () async {
          throw StateError('reload unavailable');
        };
        await expectLater(
          PrayerTimesService.setManualLocation(
            latitude: 40.7128,
            longitude: -74.006,
            city: 'New York',
          ),
          throwsStateError,
        );

        SharedPreferences.setMockInitialValues({
          'saved_location_snapshot_v1': durableFixed,
        });
        var acquisitions = 0;
        PrayerTimesService.currentLocationOverride = () async {
          acquisitions++;
          return _position(51.5072, -0.1276);
        };
        final resume = LocationResumeCoordinator(
          isFixedLocation: PrayerTimesService.isManualLocation,
          locationRevision: () => PrayerTimesService.locationRevision.value,
          locationReconciliationKey: (revision) async =>
              NotificationService.locationRevisionCoalescingKey(
                revision: revision,
              ),
          checkAutomaticLocation: () async {
            await PrayerTimesService.checkAndUpdateLocation();
          },
          reconcilePrayerNotifications: (_) async => true,
          refreshPrayerTimesForTimeZone: () async => true,
        );

        await resume.onResume(isAndroid: false);
        expect(acquisitions, 0);
        expect(await PrayerTimesService.getSavedLocation(), isNull);

        PrayerTimesService.locationSnapshotReloadOverride = () async {
          await (await SharedPreferences.getInstance()).reload();
        };
        final restored = await PrayerTimesService.getSavedLocation();
        expect(restored?['city'], 'Tokyo');
        expect(await PrayerTimesService.isManualLocation(), isTrue);
        expect(acquisitions, 0);
      },
    );

    test(
      'malformed or unknown v2 mode snapshots block acquisition and writes',
      () async {
        final invalidSnapshots = [
          '{broken',
          '{"version":2,"latitude":30.0,"longitude":31.0,"city":"Cairo","source":"manual","checkedAtMillis":1}',
          '{"version":2,"latitude":30.0,"longitude":31.0,"city":"Cairo","source":"manual","mode":"other","checkedAtMillis":1}',
        ];
        for (final raw in invalidSnapshots) {
          SharedPreferences.setMockInitialValues({
            'saved_location_snapshot_v1': raw,
          });
          PrayerTimesService.resetLocationStateForTesting();
          var acquisitions = 0;
          PrayerTimesService.lastKnownLocationOverride = () async {
            acquisitions++;
            return null;
          };
          PrayerTimesService.currentLocationOverride = () async {
            acquisitions++;
            return _position(40.7128, -74.006);
          };

          expect(await PrayerTimesService.checkAndUpdateLocation(), isNull);
          expect(await PrayerTimesService.getCurrentLocation(), isNull);
          expect(acquisitions, 0);
          expect(
            await PrayerTimesService.saveLocation(
              _position(40.7128, -74.006),
              'New York',
              expectedGeneration:
                  PrayerTimesService.beginAutomaticLocationUpdate(),
            ),
            isFalse,
          );
          final prefs = await SharedPreferences.getInstance();
          expect(prefs.getString('saved_location_snapshot_v1'), raw);
        }
      },
    );

    test(
      'two prayer-time consumers share one calculation for the same date and location',
      () async {
        final calculationGate = Completer<PrayerTimesModel?>();
        final started = Completer<void>();
        var calculations = 0;
        final model = _prayerModel();
        PrayerTimesService.prayerCalculationOverride =
            ({required latitude, required longitude, required localDate}) {
              calculations++;
              if (!started.isCompleted) started.complete();
              return calculationGate.future;
            };

        final first = PrayerTimesService.calculatePrayerTimes(
          latitude: 30.0444,
          longitude: 31.2357,
          scheduleNotifications: false,
        );
        final second = PrayerTimesService.calculatePrayerTimes(
          latitude: 30.0444,
          longitude: 31.2357,
          scheduleNotifications: false,
        );
        await started.future;
        expect(calculations, 1);
        calculationGate.complete(model);

        final results = await Future.wait([first, second]);
        expect(identical(results[0], results[1]), isTrue);
        expect(calculations, 1);
      },
    );

    test(
      'timezone identity and offset change the same-date cache key',
      () async {
        var timezoneIdentity = 'Zone A';
        var timezoneOffset = const Duration(hours: 2);
        var calculations = 0;
        DeviceTimeZoneService.nativeInfoOverride = () async =>
            NativeTimeZoneInfo(
              identifier: timezoneIdentity,
              offsetSeconds: timezoneOffset.inSeconds,
            );
        PrayerTimesService.prayerCalculationOverride =
            ({
              required latitude,
              required longitude,
              required localDate,
            }) async {
              calculations++;
              return _prayerModel();
            };

        await PrayerTimesService.calculatePrayerTimes(
          latitude: 30.0444,
          longitude: 31.2357,
          scheduleNotifications: false,
        );
        await PrayerTimesService.calculatePrayerTimes(
          latitude: 30.0444,
          longitude: 31.2357,
          scheduleNotifications: false,
        );
        expect(calculations, 1);
        final calculationZone = await DeviceTimeZoneService.current();
        final reconciliationKey =
            await NotificationService.locationRevisionCoalescingKey(
              revision: PrayerTimesService.locationRevision.value,
              localDate: DateTime.now(),
            );
        expect(
          reconciliationKey,
          contains(':${calculationZone.keySegment}:tz-transition-'),
        );

        timezoneOffset = const Duration(hours: 3);
        await PrayerTimesService.calculatePrayerTimes(
          latitude: 30.0444,
          longitude: 31.2357,
          scheduleNotifications: false,
        );
        expect(calculations, 2);

        timezoneIdentity = 'Zone B';
        await PrayerTimesService.calculatePrayerTimes(
          latitude: 30.0444,
          longitude: 31.2357,
          scheduleNotifications: false,
        );
        expect(calculations, 3);
        final changedZone = await DeviceTimeZoneService.current();
        final changedReconciliationKey =
            await NotificationService.locationRevisionCoalescingKey(
              revision: PrayerTimesService.locationRevision.value,
              localDate: DateTime.now(),
            );
        expect(
          changedReconciliationKey,
          contains(':${changedZone.keySegment}:tz-transition-'),
        );
      },
    );

    test(
      'same location revision shares calculation and notification reconciliation',
      () async {
        final calculationGate = Completer<PrayerTimesModel?>();
        final reconciliationGate = Completer<PrayerReconciliationResult>();
        final reconciliationStarted = Completer<void>();
        var calculations = 0;
        var reconciliations = 0;
        PrayerTimesService.prayerCalculationOverride =
            ({required latitude, required longitude, required localDate}) {
              calculations++;
              return calculationGate.future;
            };
        NotificationService.reconciliationOverride = () {
          reconciliations++;
          if (!reconciliationStarted.isCompleted) {
            reconciliationStarted.complete();
          }
          return reconciliationGate.future;
        };

        final first = PrayerTimesService.calculatePrayerTimes(
          latitude: 30.0444,
          longitude: 31.2357,
        );
        final second = PrayerTimesService.calculatePrayerTimes(
          latitude: 30.0444,
          longitude: 31.2357,
        );
        calculationGate.complete(_prayerModel());
        await reconciliationStarted.future;
        expect(calculations, 1);
        expect(reconciliations, 1);
        reconciliationGate.complete(
          const PrayerReconciliationResult(success: true),
        );
        await Future.wait([first, second]);
        expect(reconciliations, 1);
      },
    );

    test('only an explicit city selection enables Fixed Location', () async {
      await PrayerTimesService.saveLocation(
        _position(40.7128, -74.006),
        'New York',
        expectedGeneration: PrayerTimesService.beginAutomaticLocationUpdate(),
      );
      expect(await PrayerTimesService.isManualLocation(), isFalse);

      await PrayerTimesService.setManualLocation(
        latitude: 30.0444,
        longitude: 31.2357,
        city: 'القاهرة',
      );
      expect(await PrayerTimesService.isManualLocation(), isTrue);
      expect((await PrayerTimesService.getSavedLocation())?['mode'], 'fixed');
    });

    test(
      'a failed Fixed snapshot commit preserves the prior committed mode and city',
      () async {
        await PrayerTimesService.setManualLocation(
          latitude: 35.6762,
          longitude: 139.6503,
          city: 'Tokyo',
        );
        PrayerTimesService.locationSnapshotWriteOverride = (_, _) async =>
            false;

        await expectLater(
          PrayerTimesService.setManualLocation(
            latitude: 40.7128,
            longitude: -74.006,
            city: 'New York',
          ),
          throwsStateError,
        );

        expect(await PrayerTimesService.isManualLocation(), isTrue);
        final saved = await PrayerTimesService.getSavedLocation();
        expect(saved?['mode'], 'fixed');
        expect(saved?['city'], 'Tokyo');
        expect(saved?['latitude'], 35.6762);
      },
    );

    test(
      'switching Fixed to Automatic forces a fresh location check',
      () async {
        await PrayerTimesService.setManualLocation(
          latitude: 30.0444,
          longitude: 31.2357,
          city: 'القاهرة',
        );
        var acquisitions = 0;
        PrayerTimesService.currentLocationOverride = () async {
          acquisitions++;
          return _position(40.7128, -74.006);
        };
        PrayerTimesService.cityNameOverride = (_, _) async => 'New York';

        final result = await PrayerTimesService.clearManualLocation();

        expect(acquisitions, 1);
        expect(result?['locationRefreshed'], isTrue);
        expect(result?['latitude'], 40.7128);
        expect(await PrayerTimesService.isManualLocation(), isFalse);
      },
    );

    test(
      'automatic GPS checks are suppressed in Fixed Location mode',
      () async {
        await PrayerTimesService.setManualLocation(
          latitude: 35.6762,
          longitude: 139.6503,
          city: 'Tokyo',
        );
        var acquisitions = 0;
        PrayerTimesService.currentLocationOverride = () async {
          acquisitions++;
          return _position(40.7128, -74.006);
        };

        await PrayerTimesService.checkAndUpdateLocation();

        expect(acquisitions, 0);
        expect((await PrayerTimesService.getSavedLocation())?['city'], 'Tokyo');
      },
    );

    test(
      'failed forced lookup preserves location and does not claim a fresh fix',
      () async {
        await PrayerTimesService.setManualLocation(
          latitude: 40.7128,
          longitude: -74.006,
          city: 'New York',
        );
        PrayerTimesService.currentLocationOverride = () async => null;

        final result = await PrayerTimesService.clearManualLocation();
        final saved = await PrayerTimesService.getSavedLocation();

        expect(result?['latitude'], 40.7128);
        expect(result?['longitude'], -74.006);
        expect(result?['locationRefreshed'], isFalse);
        expect(saved?['latitude'], 40.7128);
        expect(saved?['isFresh'], isTrue);
        expect(await PrayerTimesService.isManualLocation(), isFalse);
      },
    );

    tearDown(() {
      PrayerTimesService.resetLocationStateForTesting();
      NotificationService.resetReconciliationCoalescingForTesting();
      NativeLocationService.androidOverride = null;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            NativeLocationService.methodChannelForTesting,
            null,
          );
    });

    test(
      'failed first-run lookup returns but does not persist fallback',
      () async {
        PrayerTimesService.lastKnownLocationOverride = () async => null;
        PrayerTimesService.currentLocationOverride = () async => null;

        final fallback = await PrayerTimesService.checkAndUpdateLocation();
        final prefs = await SharedPreferences.getInstance();

        expect(fallback?['latitude'], 30.0444);
        expect(fallback?['longitude'], 31.2357);
        expect(fallback?['isFallback'], isTrue);
        expect(prefs.getDouble('saved_latitude'), isNull);
        expect(prefs.getDouble('saved_longitude'), isNull);
        expect(prefs.getBool('saved_location_is_user'), isNull);
      },
    );

    test(
      'a later lookup failure preserves existing saved coordinates',
      () async {
        await PrayerTimesService.saveLocation(
          _position(40.7128, -74.006),
          'New York',
          expectedGeneration: PrayerTimesService.beginAutomaticLocationUpdate(),
        );
        final prefs = await SharedPreferences.getInstance();
        await prefs.setInt('last_location_check', 0);
        PrayerTimesService.currentLocationOverride = () async => null;

        final result = await PrayerTimesService.checkAndUpdateLocation();

        expect(result?['latitude'], 40.7128);
        expect(result?['longitude'], -74.006);
        expect(result?['isFallback'], isNull);
        expect(prefs.getDouble('saved_latitude'), 40.7128);
        expect(prefs.getDouble('saved_longitude'), -74.006);
      },
    );

    test(
      'GPS-saved and manually selected Cairo locations remain valid',
      () async {
        await PrayerTimesService.saveLocation(
          _position(30.0444, 31.2357),
          'القاهرة',
          expectedGeneration: PrayerTimesService.beginAutomaticLocationUpdate(),
        );
        expect(await PrayerTimesService.getSavedLocation(), isNotNull);

        await PrayerTimesService.setManualLocation(
          latitude: 30.0444,
          longitude: 31.2357,
          city: 'القاهرة',
        );
        final manual = await PrayerTimesService.getSavedLocation();
        expect(manual?['latitude'], 30.0444);
        expect(manual?['longitude'], 31.2357);
      },
    );

    test(
      'legacy persisted Cairo fallback is not returned as saved location',
      () async {
        SharedPreferences.setMockInitialValues({
          'saved_latitude': 30.0444,
          'saved_longitude': 31.2357,
          'saved_city': 'القاهرة',
        });

        expect(await PrayerTimesService.getSavedLocation(), isNull);
      },
    );

    test(
      'manual selection invalidates an older delayed automatic lookup',
      () async {
        final gpsResult = Completer<Position?>();
        final acquisitionStarted = Completer<void>();
        var cityLookups = 0;
        PrayerTimesService.lastKnownLocationOverride = () async => null;
        PrayerTimesService.currentLocationOverride = () {
          if (!acquisitionStarted.isCompleted) acquisitionStarted.complete();
          return gpsResult.future;
        };
        PrayerTimesService.cityNameOverride = (_, _) async {
          cityLookups++;
          return 'Old GPS city';
        };

        final pendingLookup = PrayerTimesService.checkAndUpdateLocation();
        await acquisitionStarted.future;
        await PrayerTimesService.setManualLocation(
          latitude: 35.6762,
          longitude: 139.6503,
          city: 'Tokyo',
        );
        gpsResult.complete(_position(40.7128, -74.006));

        final result = await pendingLookup;
        final saved = await PrayerTimesService.getSavedLocation();

        expect(result?['latitude'], 35.6762);
        expect(result?['longitude'], 139.6503);
        expect(saved?['city'], 'Tokyo');
        expect(saved?['latitude'], 35.6762);
        expect(cityLookups, 0);
      },
    );

    test(
      'switching back to Automatic waits for and invalidates an older GPS result',
      () async {
        final staleGps = Completer<Position?>();
        final freshGps = Completer<Position?>();
        final firstAcquisitionStarted = Completer<void>();
        final secondAcquisitionStarted = Completer<void>();
        var acquisitions = 0;
        PrayerTimesService.lastKnownLocationOverride = () async => null;
        PrayerTimesService.currentLocationOverride = () {
          acquisitions++;
          if (acquisitions == 1) {
            firstAcquisitionStarted.complete();
            return staleGps.future;
          }
          secondAcquisitionStarted.complete();
          return freshGps.future;
        };
        PrayerTimesService.cityNameOverride = (_, _) async => 'Fresh city';

        final staleCheck = PrayerTimesService.checkAndUpdateLocation();
        await firstAcquisitionStarted.future;
        await PrayerTimesService.setManualLocation(
          latitude: 35.6762,
          longitude: 139.6503,
          city: 'Tokyo',
        );
        final automaticSwitch = PrayerTimesService.clearManualLocation();

        staleGps.complete(_position(40.7128, -74.006));
        await staleCheck;
        await secondAcquisitionStarted.future;
        freshGps.complete(_position(51.5072, -0.1276));
        final result = await automaticSwitch;
        final saved = await PrayerTimesService.getSavedLocation();

        expect(acquisitions, 2);
        expect(result?['latitude'], 51.5072);
        expect(saved?['latitude'], 51.5072);
        expect(saved?['city'], 'Fresh city');
        expect(saved?['mode'], 'automatic');
      },
    );

    test(
      'switching back to Automatic waits for and invalidates an older GPS result',
      () async {
        final staleGps = Completer<Position?>();
        final freshGps = Completer<Position?>();
        final firstAcquisitionStarted = Completer<void>();
        final secondAcquisitionStarted = Completer<void>();
        var acquisitions = 0;
        PrayerTimesService.lastKnownLocationOverride = () async => null;
        PrayerTimesService.currentLocationOverride = () {
          acquisitions++;
          if (acquisitions == 1) {
            firstAcquisitionStarted.complete();
            return staleGps.future;
          }
          secondAcquisitionStarted.complete();
          return freshGps.future;
        };
        PrayerTimesService.cityNameOverride = (_, _) async => 'Fresh city';

        final staleCheck = PrayerTimesService.checkAndUpdateLocation();
        await firstAcquisitionStarted.future;
        await PrayerTimesService.setManualLocation(
          latitude: 35.6762,
          longitude: 139.6503,
          city: 'Tokyo',
        );
        final automaticSwitch = PrayerTimesService.clearManualLocation();

        staleGps.complete(_position(40.7128, -74.006));
        await staleCheck;
        await secondAcquisitionStarted.future;
        freshGps.complete(_position(51.5072, -0.1276));
        final result = await automaticSwitch;
        final saved = await PrayerTimesService.getSavedLocation();

        expect(acquisitions, 2);
        expect(result?['latitude'], 51.5072);
        expect(saved?['latitude'], 51.5072);
        expect(saved?['city'], 'Fresh city');
        expect(saved?['mode'], 'automatic');
      },
    );

    test(
      'concurrent checks share one acquisition and consistent result',
      () async {
        final gpsResult = Completer<Position?>();
        final acquisitionStarted = Completer<void>();
        var acquisitions = 0;
        PrayerTimesService.lastKnownLocationOverride = () async => null;
        PrayerTimesService.currentLocationOverride = () {
          acquisitions++;
          if (!acquisitionStarted.isCompleted) acquisitionStarted.complete();
          return gpsResult.future;
        };
        PrayerTimesService.cityNameOverride = (_, _) async => 'New York';

        final first = PrayerTimesService.checkAndUpdateLocation();
        final second = PrayerTimesService.checkAndUpdateLocation();
        expect(identical(first, second), isTrue);
        await acquisitionStarted.future;
        gpsResult.complete(_position(40.7128, -74.006));

        final results = await Future.wait([first, second]);
        expect(acquisitions, 1);
        expect(results[0], results[1]);
        expect(results.first?['city'], 'New York');
        expect(
          (await PrayerTimesService.getSavedLocation())?['city'],
          'New York',
        );
      },
    );

    test('concurrent permission callers share one pending request', () async {
      final permissionResult = Completer<bool>();
      var requests = 0;
      PrayerTimesService.locationPermissionOverride = () {
        requests++;
        return permissionResult.future;
      };

      final first = PrayerTimesService.requestLocationPermission();
      final second = PrayerTimesService.requestLocationPermission();
      expect(identical(first, second), isTrue);
      expect(requests, 1);

      permissionResult.complete(true);
      expect(await Future.wait([first, second]), [true, true]);
    });

    test('concurrent reverse geocoding for one fix is coalesced', () async {
      final cityResult = Completer<String?>();
      final lookupStarted = Completer<void>();
      var lookups = 0;
      PrayerTimesService.cityNameOverride = (_, _) {
        lookups++;
        if (!lookupStarted.isCompleted) lookupStarted.complete();
        return cityResult.future;
      };

      final first = PrayerTimesService.getCityName(40.7128, -74.006);
      final second = PrayerTimesService.getCityName(40.7128, -74.006);
      expect(identical(first, second), isTrue);
      await lookupStarted.future;
      expect(lookups, 1);

      cityResult.complete('New York');
      expect(await Future.wait([first, second]), ['New York', 'New York']);
    });

    test('a caller timeout does not cancel the shared acquisition', () async {
      final gpsResult = Completer<Position?>();
      final acquisitionStarted = Completer<void>();
      PrayerTimesService.lastKnownLocationOverride = () async => null;
      PrayerTimesService.currentLocationOverride = () {
        if (!acquisitionStarted.isCompleted) acquisitionStarted.complete();
        return gpsResult.future;
      };
      PrayerTimesService.cityNameOverride = (_, _) async => 'New York';

      final shared = PrayerTimesService.checkAndUpdateLocation();
      await acquisitionStarted.future;
      await expectLater(
        shared.timeout(Duration.zero),
        throwsA(isA<TimeoutException>()),
      );
      final waitingCaller = PrayerTimesService.checkAndUpdateLocation();
      expect(identical(shared, waitingCaller), isTrue);

      gpsResult.complete(_position(40.7128, -74.006));
      expect((await waitingCaller)?['city'], 'New York');
    });

    test(
      'a failed shared acquisition clears the flight and allows retry',
      () async {
        var attempts = 0;
        PrayerTimesService.currentLocationOverride = () async {
          attempts++;
          if (attempts == 1) return null;
          return _position(40.7128, -74.006);
        };

        expect(await PrayerTimesService.getCurrentLocation(), isNull);
        final retry = await PrayerTimesService.getCurrentLocation();

        expect(attempts, 2);
        expect(retry?.latitude, 40.7128);
      },
    );

    test('concurrent manual selections persist the latest selection', () async {
      final first = PrayerTimesService.setManualLocation(
        latitude: 40.7128,
        longitude: -74.006,
        city: 'New York',
      );
      final latest = PrayerTimesService.setManualLocation(
        latitude: 35.6762,
        longitude: 139.6503,
        city: 'Tokyo',
      );
      await Future.wait([first, latest]);

      final saved = await PrayerTimesService.getSavedLocation();
      expect(saved?['latitude'], 35.6762);
      expect(saved?['longitude'], 139.6503);
      expect(saved?['city'], 'Tokyo');
      expect(saved?['source'], 'manual');
    });

    test('persists a complete location snapshot as the authority', () async {
      final revisionBeforeSave = PrayerTimesService.locationRevision.value;
      await PrayerTimesService.saveLocation(
        _position(35.6762, 139.6503),
        'Tokyo',
        expectedGeneration: PrayerTimesService.beginAutomaticLocationUpdate(),
      );

      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString('saved_location_snapshot_v1');
      expect(raw, isNotNull);
      expect(raw, contains('"version":2'));
      expect(raw, contains('"latitude":35.6762'));
      expect(raw, contains('"longitude":139.6503'));
      expect(raw, contains('"city":"Tokyo"'));
      expect(raw, contains('"source":"gps"'));

      final saved = await PrayerTimesService.getSavedLocation();
      expect(saved?['latitude'], 35.6762);
      expect(saved?['longitude'], 139.6503);
      expect(saved?['city'], 'Tokyo');
      expect(saved?['isManual'], isFalse);
      expect(saved?['mode'], 'automatic');
      expect(PrayerTimesService.locationRevision.value, revisionBeforeSave + 1);
    });

    test(
      'failed snapshot commit preserves the previous valid location',
      () async {
        await PrayerTimesService.saveLocation(
          _position(35.6762, 139.6503),
          'Tokyo',
          expectedGeneration: PrayerTimesService.beginAutomaticLocationUpdate(),
        );
        final prefs = await SharedPreferences.getInstance();
        final previousSnapshot = prefs.getString('saved_location_snapshot_v1');
        PrayerTimesService.locationSnapshotWriteOverride = (_, _) async =>
            false;

        final saved = await PrayerTimesService.saveLocation(
          _position(40.7128, -74.006),
          'New York',
          expectedGeneration: PrayerTimesService.beginAutomaticLocationUpdate(),
        );

        expect(saved, isFalse);
        expect(prefs.getString('saved_location_snapshot_v1'), previousSnapshot);
        final loaded = await PrayerTimesService.getSavedLocation();
        expect(loaded?['city'], 'Tokyo');
        expect(loaded?['latitude'], 35.6762);
        expect(loaded?['longitude'], 139.6503);
      },
    );

    test(
      'incomplete legacy record is rejected and preserved unchanged',
      () async {
        SharedPreferences.setMockInitialValues({
          'saved_latitude': 35.6762,
          'saved_city': 'Tokyo',
          'is_manual_location': true,
        });
        final saved = await PrayerTimesService.getSavedLocation();
        final prefs = await SharedPreferences.getInstance();

        expect(saved, isNull);
        expect(prefs.getString('saved_location_snapshot_v1'), isNull);
        await prefs.setDouble('saved_longitude', 139.6503);
        expect(await PrayerTimesService.getSavedLocation(), isNull);
        expect(prefs.getString('saved_location_snapshot_v1'), isNull);
        expect(prefs.getDouble('saved_latitude'), 35.6762);
        expect(prefs.getDouble('saved_longitude'), 139.6503);
        expect(prefs.getString('saved_city'), 'Tokyo');
      },
    );

    test(
      'complete-looking potentially mixed legacy record is rejected',
      () async {
        SharedPreferences.setMockInitialValues({
          'saved_latitude': 40.7128,
          'saved_longitude': -74.006,
          'saved_city': 'Tokyo',
          'is_manual_location': true,
          'saved_location_is_user': true,
          'last_location_check': DateTime.now().millisecondsSinceEpoch,
        });

        expect(await PrayerTimesService.getSavedLocation(), isNull);
        final prefs = await SharedPreferences.getInstance();
        expect(prefs.getString('saved_location_snapshot_v1'), isNull);
        expect(prefs.getDouble('saved_latitude'), 40.7128);
        expect(prefs.getDouble('saved_longitude'), -74.006);
        expect(prefs.getString('saved_city'), 'Tokyo');
        expect(prefs.getBool('is_manual_location'), isTrue);
        expect(prefs.getBool('saved_location_is_user'), isTrue);
      },
    );

    test(
      'malformed snapshot is rejected and never replaced from stale keys',
      () async {
        SharedPreferences.setMockInitialValues({
          'saved_location_snapshot_v1': '{not-json',
          'saved_latitude': 35.6762,
          'saved_longitude': 139.6503,
          'saved_city': 'Tokyo',
          'is_manual_location': true,
        });
        final saved = await PrayerTimesService.getSavedLocation();
        final prefs = await SharedPreferences.getInstance();

        expect(saved, isNull);
        expect(prefs.getString('saved_location_snapshot_v1'), '{not-json');
      },
    );

    test('all legacy Cairo records are rejected without a snapshot', () async {
      SharedPreferences.setMockInitialValues({
        'saved_latitude': 30.0444,
        'saved_longitude': 31.2357,
        'saved_city': 'القاهرة',
        'is_manual_location': false,
        'saved_location_is_user': false,
      });
      expect(await PrayerTimesService.getSavedLocation(), isNull);
      final fallbackSettings =
          await NotificationService.loadPrayerNotificationSettingsForTesting();
      expect(fallbackSettings?.latitude, isNull);
      expect(fallbackSettings?.longitude, isNull);

      SharedPreferences.setMockInitialValues({
        'saved_latitude': 30.0444,
        'saved_longitude': 31.2357,
        'saved_city': 'القاهرة',
        'is_manual_location': true,
        'saved_location_is_user': true,
      });
      final manualCairo = await PrayerTimesService.getSavedLocation();
      expect(manualCairo, isNull);
      final manualCairoSettings =
          await NotificationService.loadPrayerNotificationSettingsForTesting();
      expect(manualCairoSettings?.latitude, isNull);
      expect(manualCairoSettings?.longitude, isNull);
      final legacyPrefs = await SharedPreferences.getInstance();
      expect(legacyPrefs.getDouble('saved_latitude'), 30.0444);
      expect(legacyPrefs.getDouble('saved_longitude'), 31.2357);
      expect(legacyPrefs.getBool('is_manual_location'), isTrue);

      PrayerTimesService.resetLocationStateForTesting();
      SharedPreferences.setMockInitialValues({});
      await PrayerTimesService.saveLocation(
        _position(30.0444, 31.2357),
        'القاهرة',
        expectedGeneration: PrayerTimesService.beginAutomaticLocationUpdate(),
      );
      final gpsCairo = await PrayerTimesService.getSavedLocation();
      expect(gpsCairo?['latitude'], 30.0444);
      expect(gpsCairo?['source'], 'gps');
    });

    test(
      'failed write and reload quarantine optimistic cache until recovery',
      () async {
        await PrayerTimesService.saveLocation(
          _position(35.6762, 139.6503),
          'Tokyo',
          expectedGeneration: PrayerTimesService.beginAutomaticLocationUpdate(),
        );
        final prefs = await SharedPreferences.getInstance();
        final durableSnapshot = prefs.getString('saved_location_snapshot_v1')!;
        var permitReload = false;
        PrayerTimesService.locationSnapshotWriteOverride = (key, value) async {
          // SharedPreferences updates its cache before the platform write.
          await (await SharedPreferences.getInstance()).setString(key, value);
          return false;
        };
        PrayerTimesService.locationSnapshotReloadOverride = () async {
          if (!permitReload) throw StateError('simulated reload failure');
          await (await SharedPreferences.getInstance()).reload();
        };

        final committed = await PrayerTimesService.saveLocation(
          _position(40.7128, -74.006),
          'New York',
          expectedGeneration: PrayerTimesService.beginAutomaticLocationUpdate(),
        );
        expect(committed, isFalse);
        expect(await PrayerTimesService.getSavedLocation(), isNull);

        // Restore the test platform's durable state to model the failed native
        // write, while leaving the service quarantine active.
        SharedPreferences.setMockInitialValues({
          'saved_location_snapshot_v1': durableSnapshot,
        });
        permitReload = true;
        final recovered = await PrayerTimesService.getSavedLocation();
        expect(recovered?['city'], 'Tokyo');
        expect(recovered?['latitude'], 35.6762);
        expect(recovered?['longitude'], 139.6503);
      },
    );

    test(
      'successful reload after a failed write restores prior snapshot',
      () async {
        await PrayerTimesService.saveLocation(
          _position(35.6762, 139.6503),
          'Tokyo',
          expectedGeneration: PrayerTimesService.beginAutomaticLocationUpdate(),
        );
        final durableSnapshot = (await SharedPreferences.getInstance())
            .getString('saved_location_snapshot_v1')!;
        PrayerTimesService.locationSnapshotWriteOverride = (key, value) async {
          await (await SharedPreferences.getInstance()).setString(key, value);
          return false;
        };
        PrayerTimesService.locationSnapshotReloadOverride = () async {
          SharedPreferences.setMockInitialValues({
            'saved_location_snapshot_v1': durableSnapshot,
          });
          await (await SharedPreferences.getInstance()).reload();
        };

        final committed = await PrayerTimesService.saveLocation(
          _position(40.7128, -74.006),
          'New York',
          expectedGeneration: PrayerTimesService.beginAutomaticLocationUpdate(),
        );

        expect(committed, isFalse);
        final restored = await PrayerTimesService.getSavedLocation();
        expect(restored?['city'], 'Tokyo');
        expect(restored?['latitude'], 35.6762);
        expect(restored?['longitude'], 139.6503);
      },
    );

    test(
      'manual write wins when it overlaps an automatic snapshot commit',
      () async {
        final automaticWriteStarted = Completer<void>();
        final allowAutomaticWrite = Completer<void>();
        PrayerTimesService.locationSnapshotWriteOverride = (key, value) async {
          if (!automaticWriteStarted.isCompleted) {
            automaticWriteStarted.complete();
          }
          await allowAutomaticWrite.future;
          final prefs = await SharedPreferences.getInstance();
          return prefs.setString(key, value);
        };
        final automaticToken =
            PrayerTimesService.beginAutomaticLocationUpdate();
        final automaticSave = PrayerTimesService.saveLocation(
          _position(40.7128, -74.006),
          'New York',
          expectedGeneration: automaticToken,
        );
        await automaticWriteStarted.future;

        final manualSave = PrayerTimesService.setManualLocation(
          latitude: 35.6762,
          longitude: 139.6503,
          city: 'Tokyo',
        );
        allowAutomaticWrite.complete();

        expect(await automaticSave, isFalse);
        await manualSave;
        final saved = await PrayerTimesService.getSavedLocation();
        expect(saved?['latitude'], 35.6762);
        expect(saved?['longitude'], 139.6503);
        expect(saved?['city'], 'Tokyo');
        expect(saved?['source'], 'manual');
      },
    );

    test(
      'notification settings read authoritative snapshot coordinates',
      () async {
        await PrayerTimesService.setManualLocation(
          latitude: 35.6762,
          longitude: 139.6503,
          city: 'Tokyo',
        );
        final prefs = await SharedPreferences.getInstance();
        await prefs.setDouble('saved_latitude', 40.7128);
        await prefs.setDouble('saved_longitude', -74.006);
        await prefs.setString('saved_city', 'New York');

        final settings =
            await NotificationService.loadPrayerNotificationSettingsForTesting();

        expect(settings?.latitude, 35.6762);
        expect(settings?.longitude, 139.6503);
      },
    );

    test('native MethodChannel timestamp is preserved in Position', () async {
      NativeLocationService.androidOverride = true;
      final sourceTime = DateTime.now().subtract(const Duration(minutes: 1));
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            NativeLocationService.methodChannelForTesting,
            (call) async => {
              'latitude': 40.7128,
              'longitude': -74.006,
              'accuracy': 10.0,
              'provider': 'gps',
              'timestampMillis': sourceTime.millisecondsSinceEpoch,
              'elapsedAgeMillis': 60000,
            },
          );
      PrayerTimesService.locationPermissionOverride = () async => true;
      PrayerTimesService.nativeCurrentLocationOverride =
          NativeLocationService.getCurrentLocation;

      final position = await PrayerTimesService.getCurrentLocation();

      expect(
        position?.timestamp,
        DateTime.fromMillisecondsSinceEpoch(sourceTime.millisecondsSinceEpoch),
      );
      expect(position?.latitude, 40.7128);
    });

    test(
      'a late older GPS result cannot replace a newer committed fix',
      () async {
        final olderToken = PrayerTimesService.beginAutomaticLocationUpdate();
        final newerToken = PrayerTimesService.beginAutomaticLocationUpdate();
        final newerPosition = _position(35.6762, 139.6503);
        final olderPosition = _position(40.7128, -74.006);

        expect(
          await PrayerTimesService.saveLocation(
            newerPosition,
            'Tokyo',
            expectedGeneration: newerToken,
          ),
          isTrue,
        );
        expect(
          await PrayerTimesService.saveLocation(
            olderPosition,
            'New York',
            expectedGeneration: olderToken,
          ),
          isFalse,
        );

        final saved = await PrayerTimesService.getSavedLocation();
        expect(saved?['city'], 'Tokyo');
        expect(saved?['latitude'], 35.6762);
        expect(saved?['longitude'], 139.6503);
      },
    );

    test(
      'stale native fix is rejected without replacing a saved location',
      () async {
        await PrayerTimesService.saveLocation(
          _position(40.7128, -74.006),
          'New York',
          expectedGeneration: PrayerTimesService.beginAutomaticLocationUpdate(),
        );
        final prefs = await SharedPreferences.getInstance();
        await prefs.setInt('last_location_check', 0);
        PrayerTimesService.locationPermissionOverride = () async => true;
        PrayerTimesService.nativeCurrentLocationOverride = () async =>
            _nativeResult(
              timestamp: DateTime.now().subtract(const Duration(minutes: 6)),
              elapsedAgeMillis: const Duration(minutes: 6).inMilliseconds,
            );
        PrayerTimesService.locationFallbackOverride = () async => null;

        final result = await PrayerTimesService.checkAndUpdateLocation();
        final saved = await PrayerTimesService.getSavedLocation();

        expect(result?['latitude'], 40.7128);
        expect(saved?['latitude'], 40.7128);
        expect(saved?['longitude'], -74.006);
        expect(prefs.getDouble('saved_latitude'), 40.7128);
      },
    );

    test('stale native fix is never persisted on first launch', () async {
      PrayerTimesService.lastKnownLocationOverride = () async => null;
      PrayerTimesService.locationPermissionOverride = () async => true;
      PrayerTimesService.nativeCurrentLocationOverride = () async =>
          _nativeResult(
            timestamp: DateTime.now().subtract(const Duration(minutes: 8)),
            elapsedAgeMillis: const Duration(minutes: 8).inMilliseconds,
          );
      PrayerTimesService.locationFallbackOverride = () async => null;

      final result = await PrayerTimesService.checkAndUpdateLocation();
      final prefs = await SharedPreferences.getInstance();

      expect(result?['isFallback'], isTrue);
      expect(prefs.getDouble('saved_latitude'), isNull);
      expect(prefs.getDouble('saved_longitude'), isNull);
    });

    test('missing, invalid, or future native timestamps fail safely', () async {
      final invalidResults = [
        _nativeResult(timestamp: null, elapsedAgeMillis: 1000),
        _nativeResult(
          timestamp: DateTime.now().add(const Duration(minutes: 1)),
          elapsedAgeMillis: 1000,
        ),
        _nativeResult(timestamp: DateTime.now(), elapsedAgeMillis: -1),
      ];

      for (final invalid in invalidResults) {
        PrayerTimesService.locationPermissionOverride = () async => true;
        PrayerTimesService.nativeCurrentLocationOverride = () async => invalid;
        PrayerTimesService.locationFallbackOverride = () async => null;

        expect(await PrayerTimesService.getCurrentLocation(), isNull);
        PrayerTimesService.resetLocationStateForTesting();
      }
    });

    test('missing timestamp in native channel data is rejected', () async {
      NativeLocationService.androidOverride = true;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            NativeLocationService.methodChannelForTesting,
            (call) async => {
              'latitude': 40.7128,
              'longitude': -74.006,
              'accuracy': 10.0,
              'provider': 'network',
              'elapsedAgeMillis': 1000,
            },
          );
      PrayerTimesService.locationPermissionOverride = () async => true;
      PrayerTimesService.nativeCurrentLocationOverride =
          NativeLocationService.getCurrentLocation;
      PrayerTimesService.locationFallbackOverride = () async => null;

      expect(await PrayerTimesService.getCurrentLocation(), isNull);
    });

    test(
      'failed stale native acquisition preserves valid saved coordinates',
      () async {
        await PrayerTimesService.saveLocation(
          _position(40.7128, -74.006),
          'New York',
          expectedGeneration: PrayerTimesService.beginAutomaticLocationUpdate(),
        );
        final prefs = await SharedPreferences.getInstance();
        await prefs.setInt('last_location_check', 0);
        PrayerTimesService.locationPermissionOverride = () async => true;
        PrayerTimesService.nativeCurrentLocationOverride = () async =>
            _nativeResult(timestamp: null, elapsedAgeMillis: -1);
        PrayerTimesService.locationFallbackOverride = () async => null;

        final result = await PrayerTimesService.checkAndUpdateLocation();

        expect(result?['city'], 'New York');
        expect(prefs.getDouble('saved_latitude'), 40.7128);
        expect(prefs.getDouble('saved_longitude'), -74.006);
      },
    );
  });
}

Position _position(double latitude, double longitude) => Position(
  latitude: latitude,
  longitude: longitude,
  accuracy: 1,
  altitude: 0,
  altitudeAccuracy: 0,
  heading: 0,
  headingAccuracy: 0,
  speed: 0,
  speedAccuracy: 0,
  timestamp: DateTime.now(),
);

NativeLocationResult _nativeResult({
  required DateTime? timestamp,
  required int elapsedAgeMillis,
}) => NativeLocationResult(
  latitude: 40.7128,
  longitude: -74.006,
  accuracy: 10,
  provider: 'gps',
  timestamp: timestamp,
  elapsedAgeMillis: elapsedAgeMillis,
);

PrayerTimesModel _prayerModel() {
  final now = DateTime.now();
  return PrayerTimesModel(
    fajr: now.add(const Duration(hours: 3)),
    sunrise: now.add(const Duration(hours: 4)),
    dhuhr: now.add(const Duration(hours: 8)),
    asr: now.add(const Duration(hours: 11)),
    maghrib: now.add(const Duration(hours: 14)),
    isha: now.add(const Duration(hours: 16)),
    currentPrayer: 'asr',
    nextPrayer: 'maghrib',
    nextPrayerTime: now.add(const Duration(hours: 1)),
  );
}
