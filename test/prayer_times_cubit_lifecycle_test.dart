import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:muslim/core/models/saved_location_snapshot.dart';
import 'package:muslim/features/notifications/services/notification_service.dart';
import 'package:muslim/features/notifications/services/prayer_notification_reconciler.dart';
import 'package:muslim/features/notifications/services/prayer_notification_scheduler.dart';
import 'package:muslim/features/prayer_times/models/prayer_times_model.dart';
import 'package:muslim/features/prayer_times/models/prayer_occurrence.dart';
import 'package:muslim/features/prayer_times/cubit/prayer_times_cubit.dart';
import 'package:muslim/features/prayer_times/cubit/prayer_times_state.dart';
import 'package:muslim/features/prayer_times/services/prayer_times_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    PrayerTimesService.resetLocationStateForTesting();
    NotificationService.resetReconciliationCoalescingForTesting();
  });

  tearDown(NotificationService.resetReconciliationCoalescingForTesting);

  test(
    'closing during an awaited load prevents later state emission',
    () async {
      SharedPreferences.setMockInitialValues({});
      PrayerTimesService.resetLocationStateForTesting();
      final gate = Completer<void>();
      final started = Completer<void>();
      final cubit = PrayerTimesCubit(
        beforeLoad: () {
          started.complete();
          return gate.future;
        },
      );
      final emitted = <PrayerTimesState>[];
      final subscription = cubit.stream.listen(emitted.add);

      final load = cubit.loadPrayerTimes();
      await started.future;
      await cubit.close();
      gate.complete();
      await load;

      expect(cubit.isClosed, isTrue);
      expect(emitted, [isA<PrayerTimesLoading>()]);
      await subscription.cancel();
      PrayerTimesService.resetLocationStateForTesting();
    },
  );

  test('idle Initial Cubit refreshes after a location revision', () async {
    var loads = 0;
    final started = Completer<void>();
    final cubit = PrayerTimesCubit(
      beforeLoad: () async {
        loads++;
        if (!started.isCompleted) started.complete();
        throw StateError('stop after observing refresh');
      },
    );

    await PrayerTimesService.setManualLocation(
      latitude: 30.0444,
      longitude: 31.2357,
      city: 'Cairo',
    );
    await started.future;
    await Future<void>.delayed(Duration.zero);

    expect(loads, 1);
    expect(cubit.state, isA<PrayerTimesError>());
    await cubit.close();
  });

  test('idle Error Cubit refreshes after a location revision', () async {
    var loads = 0;
    final secondLoad = Completer<void>();
    final cubit = PrayerTimesCubit(
      beforeLoad: () async {
        loads++;
        if (loads == 2) secondLoad.complete();
        throw StateError('stop after observing refresh');
      },
    );

    await cubit.loadPrayerTimes();
    expect(cubit.state, isA<PrayerTimesError>());
    await PrayerTimesService.setManualLocation(
      latitude: 30.0444,
      longitude: 31.2357,
      city: 'Cairo',
    );
    await secondLoad.future;
    await Future<void>.delayed(Duration.zero);

    expect(loads, 2);
    expect(cubit.state, isA<PrayerTimesError>());
    await cubit.close();
  });

  test('location revision during a load queues one latest refresh', () async {
    final firstLoadStarted = Completer<void>();
    final releaseFirst = Completer<void>();
    final secondLoadStarted = Completer<void>();
    var loads = 0;
    final cubit = PrayerTimesCubit(
      beforeLoad: () async {
        loads++;
        if (loads == 1) {
          firstLoadStarted.complete();
          await releaseFirst.future;
        } else if (loads == 2) {
          secondLoadStarted.complete();
        }
        throw StateError('stop after observing load');
      },
    );

    final initialLoad = cubit.loadPrayerTimes();
    await firstLoadStarted.future;
    await PrayerTimesService.setManualLocation(
      latitude: 30.0444,
      longitude: 31.2357,
      city: 'Cairo',
    );
    releaseFirst.complete();
    await initialLoad;
    await secondLoadStarted.future;
    await Future<void>.delayed(Duration.zero);

    expect(loads, 2);
    await cubit.close();
  });

  test(
    'prayer notification toggle exposes partial reconciliation failure',
    () async {
      final now = DateTime.now();
      SharedPreferences.setMockInitialValues({
        'saved_location_snapshot_v1': SavedLocationSnapshot(
          latitude: 30.0444,
          longitude: 31.2357,
          city: 'Cairo',
          source: 'manual',
          mode: 'fixed',
          checkedAtMillis: now.millisecondsSinceEpoch,
        ).encode(),
      });
      PrayerTimesService.prayerCalculationOverride =
          ({
            required double latitude,
            required double longitude,
            required DateTime localDate,
          }) async => PrayerTimesModel(
            fajr: now,
            sunrise: now.add(const Duration(hours: 1)),
            dhuhr: now.add(const Duration(hours: 2)),
            asr: now.add(const Duration(hours: 3)),
            maghrib: now.add(const Duration(hours: 4)),
            isha: now.add(const Duration(hours: 5)),
            currentPrayer: 'fajr',
            nextPrayer: 'dhuhr',
            nextPrayerTime: now.add(const Duration(hours: 2)),
          );
      var reconciliations = 0;
      NotificationService.reconciliationOverride = () async {
        reconciliations++;
        return reconciliations == 1
            ? const PrayerReconciliationResult(success: true)
            : const PrayerReconciliationResult(
                success: true,
                cancellationFailures: [123],
              );
      };
      final cubit = PrayerTimesCubit();
      final emitted = <PrayerTimesState>[];
      final subscription = cubit.stream.listen(emitted.add);

      await cubit.loadPrayerTimes();
      expect(cubit.state, isA<PrayerTimesLoaded>());
      await cubit.togglePrayerNotification('fajr', false);
      await pumpEventQueue();

      expect(emitted.whereType<PrayerTimesError>(), hasLength(1));
      expect(emitted.whereType<PrayerTimesNotificationUpdated>(), isEmpty);
      expect(reconciliations, 2);
      await subscription.cancel();
      await cubit.close();
    },
  );

  test(
    'prayer-time toggle preserves failure state for scheduling failures',
    () async {
      final now = DateTime.now();
      SharedPreferences.setMockInitialValues({
        'saved_location_snapshot_v1': SavedLocationSnapshot(
          latitude: 30.0444,
          longitude: 31.2357,
          city: 'Cairo',
          source: 'manual',
          mode: 'fixed',
          checkedAtMillis: now.millisecondsSinceEpoch,
        ).encode(),
      });
      final occurrence = PrayerOccurrence.fromCalculatedTime(
        prayer: PrayerIdentity.fajr,
        localTime: now.add(const Duration(hours: 1)),
      );
      PrayerTimesService.prayerCalculationOverride =
          ({
            required double latitude,
            required double longitude,
            required DateTime localDate,
          }) async => PrayerTimesModel(
            fajr: now,
            sunrise: now.add(const Duration(hours: 1)),
            dhuhr: now.add(const Duration(hours: 2)),
            asr: now.add(const Duration(hours: 3)),
            maghrib: now.add(const Duration(hours: 4)),
            isha: now.add(const Duration(hours: 5)),
            currentPrayer: 'fajr',
            nextPrayer: 'dhuhr',
            nextPrayerTime: now.add(const Duration(hours: 2)),
          );
      var reconciliations = 0;
      NotificationService.reconciliationOverride = () async {
        reconciliations++;
        return reconciliations == 1
            ? const PrayerReconciliationResult(success: true)
            : PrayerReconciliationResult(
                success: true,
                scheduleFailures: [
                  PrayerNotificationFailure(
                    occurrence: occurrence,
                    error: StateError('partial scheduling failure'),
                  ),
                ],
              );
      };
      final cubit = PrayerTimesCubit();
      final emitted = <PrayerTimesState>[];
      final subscription = cubit.stream.listen(emitted.add);

      await cubit.loadPrayerTimes();
      await cubit.togglePrayerNotification('fajr', false);
      await pumpEventQueue();

      expect(emitted.whereType<PrayerTimesError>(), hasLength(1));
      expect(emitted.whereType<PrayerTimesNotificationUpdated>(), isEmpty);
      expect(reconciliations, 2);
      await subscription.cancel();
      await cubit.close();
    },
  );
}
