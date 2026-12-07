import 'dart:async';

import 'package:awesome_notifications/awesome_notifications.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workmanager/workmanager.dart';
import 'package:prayer_reconciliation_lock/prayer_reconciliation_lock.dart';
import 'package:muslim/core/services/device_time_zone_service.dart';
import 'package:muslim/core/services/native_location_service.dart';
import 'package:muslim/features/notifications/services/notification_service.dart';
import 'package:muslim/features/notifications/services/prayer_notification_id.dart';
import 'package:muslim/features/notifications/services/prayer_notification_reconciler.dart';
import 'package:muslim/features/notifications/services/prayer_notification_scheduler.dart';
import 'package:muslim/features/notifications/services/prayer_notification_work.dart';
import 'package:muslim/features/notifications/services/prayer_notification_background_worker.dart';
import 'package:muslim/features/prayer_times/models/prayer_occurrence.dart';
import 'package:muslim/features/prayer_times/services/prayer_times_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('revision-keyed reconciliation coalescing', () {
    setUp(() {
      NotificationService.resetReconciliationCoalescingForTesting();
      PrayerNotificationWork.repairSchedulerOverride = null;
    });
    tearDown(() {
      NotificationService.resetReconciliationCoalescingForTesting();
      PrayerNotificationWork.repairSchedulerOverride = null;
    });

    test(
      'same revision and date coalesce; next date reconciles again',
      () async {
        final gate = Completer<PrayerReconciliationResult>();
        var calls = 0;
        NotificationService.reconciliationOverride = () {
          calls++;
          return gate.future;
        };

        final firstDate = DateTime(2026, 1, 1);
        Future<String> key(DateTime date) =>
            NotificationService.locationRevisionCoalescingKey(
              revision: 12,
              localDate: date,
            );
        final firstKey = await key(firstDate);
        final first = NotificationService.reconcilePrayerNotifications(
          coalescingKey: firstKey,
        );
        final second = NotificationService.reconcilePrayerNotifications(
          coalescingKey: firstKey,
        );
        expect(calls, 1);
        gate.complete(const PrayerReconciliationResult(success: true));
        final results = await Future.wait([first, second]);
        final later = await NotificationService.reconcilePrayerNotifications(
          coalescingKey: firstKey,
        );

        expect(results.every((result) => result.success), isTrue);
        expect(later.success, isTrue);
        expect(calls, 1);

        final nextDateKey = await key(DateTime(2026, 1, 2));
        final nextDate = await NotificationService.reconcilePrayerNotifications(
          coalescingKey: nextDateKey,
        );
        expect(nextDate.success, isTrue);
        expect(calls, 2);
      },
    );

    test('failed keyed reconciliation is retryable', () async {
      var calls = 0;
      NotificationService.reconciliationOverride = () async {
        calls++;
        return PrayerReconciliationResult(
          success: calls > 1,
          message: PrayerNotificationReconciler.missingLocationMessage,
        );
      };

      final sameDateKey =
          await NotificationService.locationRevisionCoalescingKey(
            revision: 13,
            localDate: DateTime(2026, 1, 1),
          );
      final failed = await NotificationService.reconcilePrayerNotifications(
        coalescingKey: sameDateKey,
      );
      final retried = await NotificationService.reconcilePrayerNotifications(
        coalescingKey: sameDateKey,
      );

      expect(failed.success, isFalse);
      expect(retried.success, isTrue);
      expect(calls, 2);
    });

    test(
      'timezone A-B-A transitions do not reuse an earlier success',
      () async {
        PrayerTimesService.resetLocationStateForTesting();
        DeviceTimeZoneService.resetForTesting();
        var zone = const NativeTimeZoneInfo(
          identifier: 'Zone/A',
          offsetSeconds: 3600,
        );
        DeviceTimeZoneService.nativeInfoOverride = () async => zone;
        var calls = 0;
        NotificationService.reconciliationOverride = () async {
          calls++;
          return const PrayerReconciliationResult(success: true);
        };

        Future<PrayerReconciliationResult>
        reconcileAtCurrentTransition() async {
          final key = await NotificationService.locationRevisionCoalescingKey(
            revision: 5,
            localDate: DateTime(2026, 1, 1),
          );
          return NotificationService.reconcilePrayerNotifications(
            coalescingKey: key,
          );
        }

        try {
          await reconcileAtCurrentTransition(); // A
          zone = const NativeTimeZoneInfo(
            identifier: 'Zone/B',
            offsetSeconds: 3600,
          );
          await PrayerTimesService.notifyTimeZoneChanged(); // A -> B
          await reconcileAtCurrentTransition(); // B
          zone = const NativeTimeZoneInfo(
            identifier: 'Zone/A',
            offsetSeconds: 3600,
          );
          await PrayerTimesService.notifyTimeZoneChanged(); // B -> A
          await reconcileAtCurrentTransition(); // A again

          expect(calls, 3);
        } finally {
          DeviceTimeZoneService.resetForTesting();
        }
      },
    );

    test(
      'same timezone transition callers share an in-flight reconciliation',
      () async {
        PrayerTimesService.resetLocationStateForTesting();
        await PrayerTimesService.notifyTimeZoneChanged();
        final gate = Completer<PrayerReconciliationResult>();
        var calls = 0;
        NotificationService.reconciliationOverride = () {
          calls++;
          return gate.future;
        };
        final key = await NotificationService.locationRevisionCoalescingKey(
          revision: 5,
          localDate: DateTime(2026, 1, 1),
        );

        final first = NotificationService.reconcilePrayerNotifications(
          coalescingKey: key,
        );
        final second = NotificationService.reconcilePrayerNotifications(
          coalescingKey: key,
        );
        expect(calls, 1);
        gate.complete(const PrayerReconciliationResult(success: true));
        await Future.wait([first, second]);

        expect(calls, 1);
      },
    );

    test(
      'partial reconciliation is not cached as a completed success',
      () async {
        final occurrence = PrayerOccurrence.fromCalculatedTime(
          prayer: PrayerIdentity.fajr,
          localTime: DateTime(2026, 1, 1, 5),
        );
        var calls = 0;
        NotificationService.reconciliationOverride = () async {
          calls++;
          return PrayerReconciliationResult(
            success: true,
            scheduleFailures: calls == 1
                ? [
                    PrayerNotificationFailure(
                      occurrence: occurrence,
                      error: StateError('partial schedule failure'),
                    ),
                  ]
                : const [],
          );
        };
        final key = await NotificationService.locationRevisionCoalescingKey(
          revision: 6,
          localDate: DateTime(2026, 1, 1),
        );

        final first = await NotificationService.reconcilePrayerNotifications(
          coalescingKey: key,
        );
        final retry = await NotificationService.reconcilePrayerNotifications(
          coalescingKey: key,
        );

        expect(first.scheduleFailures, hasLength(1));
        expect(retry.scheduleFailures, isEmpty);
        expect(calls, 2);
      },
    );

    test(
      'complete-success helper rejects partial schedule and cancellation results',
      () {
        final occurrence = PrayerOccurrence.fromCalculatedTime(
          prayer: PrayerIdentity.fajr,
          localTime: DateTime(2026, 1, 1, 5),
        );
        expect(
          NotificationService.isPrayerReconciliationComplete(
            PrayerReconciliationResult(
              success: true,
              scheduleFailures: [
                PrayerNotificationFailure(
                  occurrence: occurrence,
                  error: StateError('schedule failure'),
                ),
              ],
            ),
          ),
          isFalse,
        );
        expect(
          NotificationService.isPrayerReconciliationComplete(
            const PrayerReconciliationResult(
              success: true,
              cancellationFailures: [123],
            ),
          ),
          isFalse,
        );
        expect(
          NotificationService.isPrayerReconciliationComplete(
            const PrayerReconciliationResult(success: true),
          ),
          isTrue,
        );
        expect(
          NotificationService.isPrayerReconciliationComplete(
            const PrayerReconciliationResult(success: false),
          ),
          isFalse,
        );
      },
    );

    test(
      'repeated Android failures retain one unique KEEP repair chain',
      () async {
        final previousPlatform = debugDefaultTargetPlatformOverride;
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        final activeUniqueWork = <String>{};
        var registrationAttempts = 0;
        NotificationService.reconciliationOverride = () async =>
            const PrayerReconciliationResult(
              success: true,
              cancellationFailures: [123],
            );
        PrayerNotificationWork.repairSchedulerOverride = () async {
          await PrayerNotificationWork.registerRepair(
            isAndroid: true,
            register: (uniqueName, taskName, policy, backoff, delay) async {
              registrationAttempts++;
              expect(policy, ExistingWorkPolicy.keep);
              // Model WorkManager KEEP: an existing unique chain remains the
              // only outstanding repair when repeated callers register it.
              activeUniqueWork.add(uniqueName);
            },
          );
        };

        try {
          for (var attempt = 0; attempt < 8; attempt++) {
            final result =
                await NotificationService.reconcilePrayerNotifications();
            expect(
              NotificationService.isPrayerReconciliationComplete(result),
              isFalse,
            );
          }

          expect(registrationAttempts, 8);
          expect(activeUniqueWork, {PrayerNotificationWork.repairUniqueName});
        } finally {
          debugDefaultTargetPlatformOverride = previousPlatform;
          PrayerNotificationWork.repairSchedulerOverride = null;
        }
      },
    );

    test(
      'partial result is pending and invalidates older successful keys',
      () async {
        var calls = 0;
        NotificationService.reconciliationOverride = () async {
          calls++;
          return const PrayerReconciliationResult(success: true);
        };
        final key = await NotificationService.locationRevisionCoalescingKey(
          revision: 22,
          localDate: DateTime(2026, 1, 1),
        );
        await NotificationService.reconcilePrayerNotifications(
          coalescingKey: key,
        );
        expect(NotificationService.hasPendingPrayerReconciliation, isFalse);

        NotificationService.reconciliationOverride = () async =>
            const PrayerReconciliationResult(
              success: true,
              cancellationFailures: [123],
            );
        final partial =
            await NotificationService.reconcilePrayerNotifications();
        expect(
          NotificationService.isPrayerReconciliationComplete(partial),
          isFalse,
        );
        expect(NotificationService.hasPendingPrayerReconciliation, isTrue);

        NotificationService.reconciliationOverride = () async {
          calls++;
          return const PrayerReconciliationResult(success: true);
        };
        await NotificationService.reconcilePrayerNotifications(
          coalescingKey: key,
        );
        expect(calls, 2);
        expect(NotificationService.hasPendingPrayerReconciliation, isFalse);
      },
    );
  });

  group('platform selection', () {
    test('selects date-specific Android and repeating iOS strategies', () {
      expect(
        prayerNotificationPlatformFor(TargetPlatform.android),
        PrayerNotificationPlatform.android,
      );
      expect(
        prayerNotificationPlatformFor(TargetPlatform.iOS),
        PrayerNotificationPlatform.ios,
      );
      expect(
        prayerNotificationPlatformFor(TargetPlatform.linux),
        PrayerNotificationPlatform.unsupported,
      );
    });
  });

  group('cross-engine reconciliation lock boundary', () {
    test(
      'holds the lock across listing, scheduling, verification, cleanup, and fingerprint',
      () async {
        final lock = _TrackingLock();
        final backend = _FakeBackend()..addLegacy(1);
        backend.assertLockHeld = () => expect(lock.isHeld, isTrue);
        final reconciler = _reconciler(backend, lock: lock);

        final result = await reconciler.reconcile();

        expect(result.success, isTrue);
        expect(lock.events, ['acquire', 'release']);
        expect(backend.listCalls, greaterThanOrEqualTo(3));
        expect(backend.dateSpecificCalls, 1);
        expect(backend.cancelled, contains(1));
        expect(backend.fingerprintWrites, 1);
        expect(lock.isHeld, isFalse);
      },
    );

    test('releases the lock when reconciliation callbacks throw', () async {
      final lock = _TrackingLock();
      final backend = _FakeBackend()..listFailure = StateError('list failed');
      final result = await _reconciler(backend, lock: lock).reconcile();

      expect(result.success, isFalse);
      expect(lock.events, ['acquire', 'release']);
      expect(lock.isHeld, isFalse);
      expect(backend.cancelled, isEmpty);
      expect(backend.fingerprintWrites, 0);
    });

    test(
      'acquisition timeout fails before any notification or fingerprint operation',
      () async {
        final backend = _FakeBackend()
          ..addLegacy(1)
          ..addDailyReminders();
        final lock = _FailingLock();

        final result = await _reconciler(backend, lock: lock).reconcile();

        expect(result.success, isFalse);
        expect(result.message, contains('lock timeout'));
        expect(backend.listCalls, 0);
        expect(backend.dateSpecificCalls, 0);
        expect(backend.cancelled, isEmpty);
        expect(backend.entries.any((entry) => entry.id == 1), isTrue);
        expect(_dailyIds(backend), {100, 101, 102});
        expect(backend.fingerprintReads, 0);
        expect(backend.fingerprintWrites, 0);
      },
    );
  });

  group('preference selection', () {
    test('respects global preference and all 32 individual combinations', () {
      for (var mask = 0; mask < 32; mask++) {
        final individual = <String, bool>{};
        var enabledCount = 0;
        for (var index = 0; index < PrayerIdentity.values.length; index++) {
          final enabled = (mask & (1 << index)) != 0;
          individual[PrayerIdentity.values[index].stableKey] = enabled;
          if (enabled) enabledCount++;
        }
        final settings = _settings(individualEnabled: individual);
        expect(
          settings.enabledPrayers,
          hasLength(enabledCount),
          reason: 'mask=$mask',
        );
        expect(
          _settings(
            globalEnabled: false,
            individualEnabled: individual,
          ).enabledPrayers,
          isEmpty,
          reason: 'global off, mask=$mask',
        );
      }
    });
  });

  group('Android migration safety', () {
    test('failed lookup fallback cannot reach Android alarm migration', () async {
      SharedPreferences.setMockInitialValues({});
      PrayerTimesService.lastKnownLocationOverride = () async => null;
      PrayerTimesService.currentLocationOverride = () async => null;
      try {
        final fallback = await PrayerTimesService.checkAndUpdateLocation();
        final settings =
            await NotificationService.loadPrayerNotificationSettingsForTesting();
        final backend = _FakeBackend()
          ..addLegacy(1)
          ..addDailyReminders();
        final reconciler = _reconciler(backend, settings: settings);

        final result = await reconciler.reconcile();

        expect(fallback?['isFallback'], isTrue);
        expect(settings?.hasValidCoordinates, isFalse);
        expect(result.success, isFalse);
        expect(backend.dateSpecificCalls, 0);
        expect(backend.cancelled, isEmpty);
        expect(backend.entries.any((entry) => entry.id == 1), isTrue);
        expect(_dailyIds(backend), {100, 101, 102});
        expect(backend.fingerprint, isNull);
      } finally {
        PrayerTimesService.lastKnownLocationOverride = null;
        PrayerTimesService.currentLocationOverride = null;
      }
    });

    test(
      'production settings reject unmarked legacy Cairo before migration',
      () async {
        SharedPreferences.setMockInitialValues({
          'saved_latitude': 30.0444,
          'saved_longitude': 31.2357,
          'saved_city': 'القاهرة',
        });
        final settings =
            await NotificationService.loadPrayerNotificationSettingsForTesting();
        final backend = _FakeBackend()
          ..addLegacy(1)
          ..addDailyReminders();
        final reconciler = _reconciler(backend, settings: settings);

        final result = await reconciler.reconcile();

        expect(settings?.hasValidCoordinates, isFalse);
        expect(result.success, isFalse);
        expect(backend.dateSpecificCalls, 0);
        expect(backend.cancelled, isEmpty);
        expect(backend.entries.any((entry) => entry.id == 1), isTrue);
        expect(_dailyIds(backend), {100, 101, 102});
        expect(backend.fingerprint, isNull);
      },
    );

    test(
      'background missing-location pass preserves prayer and daily schedules',
      () async {
        final backend = _FakeBackend()
          ..addLegacy(1)
          ..addDailyReminders();
        final reconciler = _reconciler(
          backend,
          settings: _settings(latitude: null, longitude: null),
        );

        final result = await PrayerNotificationBackgroundWorker.runMaintenance(
          initializeNotifications: () async {},
          reconcile: reconciler.reconcile,
        );

        expect(result, isTrue);
        expect(backend.dateSpecificCalls, 0);
        expect(backend.cancelled, isEmpty);
        expect(backend.entries.any((entry) => entry.id == 1), isTrue);
        expect(_dailyIds(backend), {100, 101, 102});
        expect(backend.fingerprint, isNull);
      },
    );

    test('background worker retries partial reconciliation results', () async {
      final result = await PrayerNotificationBackgroundWorker.runMaintenance(
        initializeNotifications: () async {},
        reconcile: () async => const PrayerReconciliationResult(
          success: true,
          cancellationFailures: [123],
        ),
      );

      expect(result, isFalse);
    });

    test(
      'does not cancel legacy alarms after partial replacement failure',
      () async {
        final backend = _FakeBackend()
          ..addLegacy(1)
          ..addLegacy(2)
          ..addDailyReminders()
          ..failNextSchedule = true;
        final reconciler = _reconciler(backend);

        final result = await reconciler.reconcile();

        expect(result.success, isFalse);
        expect(result.scheduleFailures, isNotEmpty);
        expect(backend.cancelled, isEmpty);
        expect(backend.entries.any((entry) => entry.id == 1), isTrue);
        expect(backend.entries.any((entry) => entry.id == 2), isTrue);
        expect(backend.fingerprint, isNull);
        expect(backend.pendingState, startsWith('replacing|'));
        expect(_dailyIds(backend), {100, 101, 102});
      },
    );

    test(
      'retry resumes a persisted partial replacement without adding generations',
      () async {
        final backend = _FakeBackend()
          ..addLegacy(1)
          ..addDailyReminders()
          ..failNextSchedule = true;

        expect((await _reconciler(backend).reconcile()).success, isFalse);
        expect(backend.pendingState, startsWith('replacing|'));

        expect((await _reconciler(backend).reconcile()).success, isTrue);
        expect(backend.pendingState, isNull);
        final prayerEntries = backend.entries
            .where(
              (entry) => PrayerNotificationId.isPrayerNotificationId(entry.id),
            )
            .toList();
        expect(prayerEntries, hasLength(70));
        expect(prayerEntries.map((entry) => entry.id).toSet(), hasLength(70));
        expect(_dailyIds(backend), {100, 101, 102});
      },
    );

    test(
      'verification lookup failure leaves a recoverable replacement journal',
      () async {
        final backend = _FakeBackend()
          ..addLegacy(1)
          ..addDailyReminders()
          ..listFailure = StateError('verification unavailable')
          ..listFailureOnCall = 2;

        final interrupted = await _reconciler(backend).reconcile();
        expect(interrupted.success, isFalse);
        expect(backend.pendingState, startsWith('replacing|'));
        expect(backend.entries.any((entry) => entry.id == 1), isTrue);
        expect(backend.cancelled, isEmpty);
        expect(backend.fingerprint, isNull);

        backend.listFailure = null;
        backend.listFailureOnCall = null;
        expect((await _reconciler(backend).reconcile()).success, isTrue);
        expect(backend.pendingState, isNull);
        expect(_dailyIds(backend), {100, 101, 102});
      },
    );

    test(
      'partial cleanup remains pending and repeated retries stay bounded',
      () async {
        final backend = _FakeBackend()
          ..addLegacy(1)
          ..addDailyReminders()
          ..failCancelOnce.add(1);

        expect((await _reconciler(backend).reconcile()).success, isFalse);
        expect(backend.pendingState, startsWith('cleanup_pending|'));

        for (var attempt = 0; attempt < 3; attempt++) {
          expect((await _reconciler(backend).reconcile()).success, isTrue);
        }
        final prayerEntries = backend.entries
            .where(
              (entry) => PrayerNotificationId.isPrayerNotificationId(entry.id),
            )
            .toList();
        expect(prayerEntries, hasLength(70));
        expect(prayerEntries.map((entry) => entry.id).toSet(), hasLength(70));
        expect(backend.pendingState, isNull);
        expect(_dailyIds(backend), {100, 101, 102});
      },
    );

    test(
      'location replacement cannot accumulate schedule generations',
      () async {
        final backend = _FakeBackend()..addDailyReminders();
        final reconciler = _reconciler(backend);
        expect((await reconciler.reconcile()).success, isTrue);
        backend.settings = _settings(latitude: 40.7128, longitude: -74.0060);
        expect((await reconciler.reconcile()).success, isTrue);
        final replacementEntries = backend.entries
            .where(
              (entry) => PrayerNotificationId.isPrayerNotificationId(entry.id),
            )
            .toList();

        expect(replacementEntries, hasLength(70));
        expect(
          replacementEntries.map((entry) => entry.id).toSet(),
          hasLength(70),
        );
        expect(_dailyIds(backend), {100, 101, 102});
      },
    );

    test(
      'cleans only legacy prayer and obsolete IDs after all replacements verify',
      () async {
        final backend = _FakeBackend()..addDailyReminders();
        for (final id in _legacyIds) {
          backend.addLegacy(id);
        }
        final reconciler = _reconciler(backend);

        final result = await reconciler.reconcile();

        expect(result.success, isTrue);
        expect(backend.cancelled.toSet(), _legacyIds);
        expect(
          backend.entries.where((entry) => _legacyIds.contains(entry.id)),
          isEmpty,
        );
        expect(_dailyIds(backend), {100, 101, 102});
        expect(
          backend.entries.where(
            (entry) => _legacyIds.contains(entry.id) && entry.repeats,
          ),
          isEmpty,
        );
        expect(
          backend.entries.where(
            (entry) => PrayerNotificationId.isPrayerNotificationId(entry.id),
          ),
          hasLength(70),
        );
        expect(backend.fingerprint, isNotNull);
      },
    );

    test(
      'all prayers disabled cancels owned schedules but not daily reminders',
      () async {
        final backend = _FakeBackend()
          ..addLegacy(1)
          ..addLegacy(202)
          ..addLegacy(304)
          ..addNewPrayer(PrayerIdentity.asr, DateTime(2026, 12, 7, 15))
          ..addDailyReminders();
        final reconciler = _reconciler(
          backend,
          settings: _settings(
            globalEnabled: false,
            individualEnabled: const {
              'fajr': false,
              'dhuhr': false,
              'asr': false,
              'maghrib': false,
              'isha': false,
            },
          ),
        );

        final result = await reconciler.reconcile();

        expect(result.success, isTrue);
        expect(
          backend.entries.where((entry) => _legacyIds.contains(entry.id)),
          isEmpty,
        );
        expect(
          backend.entries.where(
            (entry) => PrayerNotificationId.isPrayerNotificationId(entry.id),
          ),
          isEmpty,
        );
        expect(_dailyIds(backend), {100, 101, 102});
        expect(backend.cancelled, isNot(contains(100)));
        expect(backend.cancelled, isNot(contains(101)));
        expect(backend.cancelled, isNot(contains(102)));
      },
    );

    test(
      'global off then on cancels and rebuilds only prayer schedules',
      () async {
        final backend = _FakeBackend()..addDailyReminders();
        backend.settings = _settings(globalEnabled: false);
        final reconciler = _reconciler(backend);

        expect((await reconciler.reconcile()).success, isTrue);
        expect(backend.dateSpecificCalls, 0);
        backend.settings = _settings(globalEnabled: true);
        expect((await reconciler.reconcile()).success, isTrue);
        expect(
          backend.entries.where(
            (entry) => PrayerNotificationId.isPrayerNotificationId(entry.id),
          ),
          hasLength(70),
        );
        expect(_dailyIds(backend), {100, 101, 102});
        expect(backend.cancelled, isNot(contains(100)));
        expect(backend.cancelled, isNot(contains(101)));
        expect(backend.cancelled, isNot(contains(102)));
      },
    );

    test('each individual prayer toggle removes only that prayer', () async {
      for (final disabledPrayer in PrayerIdentity.values) {
        final backend = _FakeBackend()..addDailyReminders();
        final reconciler = _reconciler(backend);
        expect((await reconciler.reconcile()).success, isTrue);

        backend.settings = _settings(
          individualEnabled: {disabledPrayer.stableKey: false},
        );
        expect((await reconciler.reconcile()).success, isTrue);
        expect(
          backend.entries.where(
            (entry) => PrayerNotificationId.isPrayerNotificationId(entry.id),
          ),
          hasLength(56),
          reason: 'disabled ${disabledPrayer.stableKey}',
        );
        expect(_dailyIds(backend), {100, 101, 102});
      }
    });

    test('invalid saved coordinates preserve all existing schedules', () async {
      final backend = _FakeBackend()
        ..addLegacy(1)
        ..addDailyReminders();
      final reconciler = _reconciler(
        backend,
        settings: _settings(latitude: 91),
      );

      final result = await reconciler.reconcile();

      expect(result.success, isFalse);
      expect(backend.cancelled, isEmpty);
      expect(backend.entries.map((entry) => entry.id), contains(1));
      expect(_dailyIds(backend), {100, 101, 102});
    });

    test('missing user coordinates preserve all existing schedules', () async {
      final backend = _FakeBackend()
        ..addLegacy(1)
        ..addNewPrayer(PrayerIdentity.fajr, DateTime(2026, 12, 6, 5))
        ..addDailyReminders();
      final originalIds = backend.entries.map((entry) => entry.id).toList();
      final reconciler = _reconciler(
        backend,
        settings: _settings(latitude: null, longitude: null),
      );

      final result = await reconciler.reconcile();

      expect(result.success, isFalse);
      expect(backend.dateSpecificCalls, 0);
      expect(backend.scheduleAttempts, 0);
      expect(backend.cancelled, isEmpty);
      expect(backend.entries.map((entry) => entry.id), originalIds);
      expect(_dailyIds(backend), {100, 101, 102});
    });

    test(
      'all prayers disabled with invalid coordinates cancels only prayer schedules',
      () async {
        final backend = _FakeBackend()
          ..addLegacy(1)
          ..addLegacy(202)
          ..addNewPrayer(PrayerIdentity.asr, DateTime(2026, 12, 12, 15))
          ..addDailyReminders();
        final reconciler = _reconciler(
          backend,
          settings: _settings(
            latitude: null,
            longitude: null,
            globalEnabled: false,
          ),
        );

        final result = await reconciler.reconcile();

        expect(result.success, isTrue);
        expect(backend.cancelled, containsAll([1, 202]));
        expect(
          backend.entries.where(
            (entry) => PrayerNotificationId.isPrayerNotificationId(entry.id),
          ),
          isEmpty,
        );
        expect(_dailyIds(backend), {100, 101, 102});
        expect(backend.pendingState, isNull);
      },
    );

    test(
      'partially enabled prayers with invalid coordinates preserve schedules',
      () async {
        final backend = _FakeBackend()
          ..addLegacy(1)
          ..addNewPrayer(PrayerIdentity.fajr, DateTime(2026, 12, 7, 5))
          ..addDailyReminders();
        final originalIds = backend.entries.map((entry) => entry.id).toSet();
        final reconciler = _reconciler(
          backend,
          settings: _settings(
            latitude: null,
            longitude: null,
            individualEnabled: const {'fajr': true},
          ),
        );

        final result = await reconciler.reconcile();

        expect(result.success, isFalse);
        expect(backend.cancelled, isEmpty);
        expect(backend.entries.map((entry) => entry.id).toSet(), originalIds);
        expect(_dailyIds(backend), {100, 101, 102});
      },
    );

    test('Cairo fallback cannot trigger legacy alarm migration', () async {
      final backend = _FakeBackend()
        ..addLegacy(1)
        ..addDailyReminders();
      final reconciler = _reconciler(
        backend,
        settings: _settings(latitude: null, longitude: null),
      );

      final result = await reconciler.reconcile();

      expect(result.success, isFalse);
      expect(backend.dateSpecificCalls, 0);
      expect(backend.cancelled, isEmpty);
      expect(backend.entries.any((entry) => entry.id == 1), isTrue);
      expect(_dailyIds(backend), {100, 101, 102});
    });

    test(
      'scheduled-list exception preserves all schedules and reports failure',
      () async {
        final backend = _FakeBackend()
          ..addLegacy(1)
          ..addNewPrayer(PrayerIdentity.isha, DateTime(2026, 12, 6, 20))
          ..addDailyReminders()
          ..listFailure = StateError('scheduled list unavailable');
        final originalIds = backend.entries.map((entry) => entry.id).toList();
        final reconciler = _reconciler(backend);

        final result = await reconciler.reconcile();

        expect(result.success, isFalse);
        expect(result.message, contains('scheduled list unavailable'));
        expect(backend.cancelled, isEmpty);
        expect(backend.scheduleAttempts, 0);
        expect(backend.entries.map((entry) => entry.id), originalIds);
        expect(_dailyIds(backend), {100, 101, 102});
        expect(backend.fingerprint, isNull);
      },
    );

    test(
      'retries failed legacy cleanup and does not store fingerprint early',
      () async {
        final backend = _FakeBackend()
          ..addLegacy(1)
          ..addDailyReminders()
          ..failCancelOnce.add(1);
        final reconciler = _reconciler(backend);

        final first = await reconciler.reconcile();
        expect(first.success, isFalse);
        expect(first.cancellationFailures, contains(1));
        expect(backend.fingerprint, isNull);
        expect(_dailyIds(backend), {100, 101, 102});

        final second = await reconciler.reconcile();
        expect(second.success, isTrue);
        expect(backend.entries.any((entry) => entry.id == 1), isFalse);
        expect(_dailyIds(backend), {100, 101, 102});
        expect(backend.fingerprint, isNotNull);
      },
    );

    test(
      'repairs actual-list mismatch and avoids duplicate scheduling on retry',
      () async {
        final backend = _FakeBackend()..addDailyReminders();
        final reconciler = _reconciler(backend);

        final first = await reconciler.reconcile();
        expect(first.success, isTrue);
        final scheduledCount = backend.scheduleAttempts;

        final second = await reconciler.reconcile();
        expect(second.success, isTrue);
        expect(backend.scheduleAttempts, scheduledCount);

        final sample = backend.entries.firstWhere(
          (entry) => PrayerNotificationId.isPrayerNotificationId(entry.id),
        );
        final sampleIndex = backend.entries.indexOf(sample);
        backend.entries[sampleIndex] = PrayerScheduledEntry(
          id: sample.id,
          prayerKey: sample.prayerKey,
          title: 'wrong prayer title',
          year: sample.year,
          month: sample.month,
          day: sample.day,
          hour: sample.hour,
          minute: sample.minute,
          second: sample.second,
          timeZone: sample.timeZone,
          repeats: sample.repeats,
        );
        final repaired = await reconciler.reconcile();
        expect(repaired.success, isTrue);
        expect(backend.scheduleAttempts, scheduledCount + 1);
      },
    );

    test('serializes concurrent reconciliation requests', () async {
      final gate = Completer<void>();
      final backend = _FakeBackend()..addDailyReminders();
      backend.scheduleGate = gate;
      final reconciler = _reconciler(backend);

      final first = reconciler.reconcile();
      await backend.firstScheduleStarted.future;
      final second = reconciler.reconcile();
      expect(backend.activeSchedules, 1);
      gate.complete();

      final results = await Future.wait([first, second]);
      expect(results.every((result) => result.success), isTrue);
      expect(backend.maxConcurrentSchedules, 1);
      expect(backend.scheduleAttempts, 70);
    });

    test(
      'same-day location changes and date rollover change fingerprints',
      () async {
        final backend = _FakeBackend()..addDailyReminders();
        final reconciler = _reconciler(backend);
        expect((await reconciler.reconcile()).success, isTrue);
        final firstFingerprint = backend.fingerprint;
        final previousSettings = backend.settings;
        backend.settings = _settings(
          latitude: previousSettings.latitude! + 1,
          longitude: previousSettings.longitude,
        );
        expect((await reconciler.reconcile()).success, isTrue);
        final locationFingerprint = backend.fingerprint;
        expect(locationFingerprint, isNot(firstFingerprint));
        backend.settings = _settings(now: DateTime(2026, 12, 7, 1));
        expect((await reconciler.reconcile()).success, isTrue);
        expect(backend.fingerprint, isNot(locationFingerprint));
        expect(_dailyIds(backend), {100, 101, 102});
      },
    );
  });

  test(
    'iOS keeps repeating alarms and never invokes date-specific scheduling',
    () async {
      final backend = _FakeBackend()..addDailyReminders();
      final reconciler = _reconciler(
        backend,
        platform: PrayerNotificationPlatform.ios,
      );

      final result = await reconciler.reconcile();

      expect(result.success, isTrue);
      expect(backend.dateSpecificCalls, 0);
      expect(
        backend.entries.where(
          (entry) => entry.id >= 1 && entry.id <= 5 && entry.repeats,
        ),
        hasLength(5),
      );
      expect(
        backend.entries.where(
          (entry) => PrayerNotificationId.isPrayerNotificationId(entry.id),
        ),
        isEmpty,
      );
      expect(_dailyIds(backend), {100, 101, 102});
    },
  );
}

final Set<int> _legacyIds = {
  ...List<int>.generate(5, (i) => i + 1),
  ...List<int>.generate(5, (i) => i + 201),
  ...List<int>.generate(5, (i) => i + 301),
};

PrayerNotificationSettings _settings({
  double? latitude = 30.0444,
  double? longitude = 31.2357,
  bool globalEnabled = true,
  Map<String, bool> individualEnabled = const {},
  DateTime? now,
}) => PrayerNotificationSettings(
  latitude: latitude,
  longitude: longitude,
  globalEnabled: globalEnabled,
  individualEnabled: individualEnabled,
  now: now ?? DateTime(2026, 12, 6),
);

PrayerNotificationReconciler _reconciler(
  _FakeBackend backend, {
  PrayerNotificationPlatform platform = PrayerNotificationPlatform.android,
  PrayerNotificationSettings? settings,
  PrayerReconciliationLock lock = const NoopPrayerReconciliationLock(),
}) => PrayerNotificationReconciler(
  platform: platform,
  loadSettings: () async {
    backend.assertLockHeld?.call();
    return settings ?? backend.settings;
  },
  listScheduled: backend.list,
  scheduleDateSpecific: backend.scheduleDateSpecific,
  scheduleRepeating: backend.scheduleRepeating,
  cancelSchedule: backend.cancel,
  readFingerprint: () async {
    backend.assertLockHeld?.call();
    backend.fingerprintReads++;
    return backend.fingerprint;
  },
  writeFingerprint: (value) async {
    backend.assertLockHeld?.call();
    backend.fingerprintWrites++;
    backend.fingerprint = value;
  },
  writePendingState: (stage, targetFingerprint) async {
    backend.assertLockHeld?.call();
    backend.pendingState = '$stage|$targetFingerprint';
  },
  clearPendingState: () async {
    backend.assertLockHeld?.call();
    backend.pendingState = null;
  },
  reconciliationLock: lock,
);

Set<int> _dailyIds(_FakeBackend backend) => backend.entries
    .map((entry) => entry.id)
    .where((id) => id >= 100 && id <= 102)
    .toSet();

class _FakeBackend {
  PrayerNotificationSettings settings = _settings();
  final List<PrayerScheduledEntry> entries = [];
  final List<int> cancelled = [];
  final Set<int> failCancelOnce = {};
  String? fingerprint;
  String? pendingState;
  bool failNextSchedule = false;
  Object? listFailure;
  int? listFailureOnCall;
  Completer<void>? scheduleGate;
  final Completer<void> firstScheduleStarted = Completer<void>();
  int scheduleAttempts = 0;
  int dateSpecificCalls = 0;
  int listCalls = 0;
  int fingerprintReads = 0;
  int fingerprintWrites = 0;
  void Function()? assertLockHeld;
  int activeSchedules = 0;
  int maxConcurrentSchedules = 0;

  Future<List<PrayerScheduledEntry>> list() async {
    assertLockHeld?.call();
    listCalls++;
    final failure = listFailure;
    if (failure != null &&
        (listFailureOnCall == null || listFailureOnCall == listCalls)) {
      throw failure;
    }
    return List.of(entries);
  }

  Future<PrayerNotificationScheduleResult> scheduleDateSpecific(
    Iterable<PrayerOccurrence> occurrences,
  ) async {
    assertLockHeld?.call();
    dateSpecificCalls++;
    activeSchedules++;
    if (activeSchedules > maxConcurrentSchedules) {
      maxConcurrentSchedules = activeSchedules;
    }
    if (!firstScheduleStarted.isCompleted) firstScheduleStarted.complete();
    await scheduleGate?.future;

    final scheduled = <PrayerOccurrence>[];
    final failures = <PrayerNotificationFailure>[];
    for (final occurrence in occurrences) {
      scheduleAttempts++;
      if (failNextSchedule) {
        failNextSchedule = false;
        failures.add(
          PrayerNotificationFailure(
            occurrence: occurrence,
            error: StateError('simulated create failure'),
          ),
        );
      } else {
        addNewPrayer(occurrence.prayer, occurrence.localTime);
        scheduled.add(occurrence);
      }
    }
    activeSchedules--;
    return PrayerNotificationScheduleResult(
      scheduled: scheduled,
      failures: failures,
    );
  }

  Future<bool> scheduleRepeating(PrayerIdentity prayer, DateTime time) async {
    assertLockHeld?.call();
    final id = PrayerIdentity.values.indexOf(prayer) + 1;
    entries.removeWhere((entry) => entry.id == id);
    entries.add(
      PrayerScheduledEntry(
        id: id,
        title: PrayerNotificationScheduler.titleFor(prayer),
        hour: time.hour,
        minute: time.minute,
        second: 0,
        timeZone: AwesomeNotifications.localTimeZoneIdentifier,
        repeats: true,
      ),
    );
    return true;
  }

  Future<void> cancel(int id) async {
    assertLockHeld?.call();
    cancelled.add(id);
    if (failCancelOnce.remove(id)) {
      throw StateError('simulated cancellation failure');
    }
    entries.removeWhere((entry) => entry.id == id);
  }

  void addLegacy(int id) {
    entries.add(
      PrayerScheduledEntry(
        id: id,
        title: id >= 1 && id <= 5
            ? PrayerNotificationScheduler.titleFor(
                PrayerIdentity.values[id - 1],
              )
            : null,
        hour: 4,
        minute: 30,
        timeZone: AwesomeNotifications.localTimeZoneIdentifier,
        repeats: true,
      ),
    );
  }

  void addNewPrayer(PrayerIdentity prayer, DateTime time) {
    final occurrence = PrayerOccurrence.fromCalculatedTime(
      prayer: prayer,
      localTime: time,
    );
    final id = PrayerNotificationId.forOccurrence(occurrence);
    entries.removeWhere((entry) => entry.id == id);
    entries.add(
      PrayerScheduledEntry(
        id: id,
        prayerKey: prayer.stableKey,
        title: PrayerNotificationScheduler.titleFor(prayer),
        year: time.year,
        month: time.month,
        day: time.day,
        hour: time.hour,
        minute: time.minute,
        second: time.second,
        timeZone: AwesomeNotifications.localTimeZoneIdentifier,
      ),
    );
  }

  void addDailyReminders() {
    for (final id in [100, 101, 102]) {
      entries.add(PrayerScheduledEntry(id: id, repeats: true));
    }
  }
}

class _TrackingLock implements PrayerReconciliationLock {
  bool isHeld = false;
  final List<String> events = [];

  @override
  Future<T> protect<T>(Future<T> Function() operation) async {
    if (isHeld) throw StateError('test lock was acquired twice');
    isHeld = true;
    events.add('acquire');
    try {
      return await operation();
    } finally {
      events.add('release');
      isHeld = false;
    }
  }
}

class _FailingLock implements PrayerReconciliationLock {
  @override
  Future<T> protect<T>(Future<T> Function() operation) async {
    throw StateError('lock timeout');
  }
}
