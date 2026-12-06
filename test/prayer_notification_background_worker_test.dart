import 'package:flutter_test/flutter_test.dart';
import 'package:muslim/features/notifications/services/prayer_notification_background_worker.dart';
import 'package:muslim/features/notifications/services/prayer_notification_reconciler.dart';
import 'package:muslim/features/notifications/services/prayer_notification_work.dart';
import 'package:workmanager/workmanager.dart';

void main() {
  group('Android prayer work registration', () {
    test('does not initialize or register on iOS', () async {
      var initializeCalls = 0;
      var registrationCalls = 0;

      final registered =
          await PrayerNotificationBackgroundWorker.registerForPlatform(
            isAndroid: false,
            initialize: () async {
              initializeCalls++;
            },
            register: () async {
              registrationCalls++;
            },
          );

      expect(registered, isFalse);
      expect(initializeCalls, 0);
      expect(registrationCalls, 0);
    });

    test(
      'registers one stable Android periodic task with a 24-hour interval',
      () {
        expect(
          PrayerNotificationBackgroundWorker.uniqueWorkName,
          'prayer_notification_maintenance_v1',
        );
        expect(
          PrayerNotificationBackgroundWorker.taskName,
          'refresh_prayer_notification_schedule',
        );
        expect(
          PrayerNotificationBackgroundWorker.frequency,
          const Duration(hours: 24),
        );
      },
    );

    test('initializes Workmanager before Android registration', () async {
      final calls = <String>[];

      final registered =
          await PrayerNotificationBackgroundWorker.registerForPlatform(
            isAndroid: true,
            initialize: () async {
              calls.add('initialize');
            },
            register: () async {
              calls.add('register');
            },
          );

      expect(registered, isTrue);
      expect(calls, ['initialize', 'register']);
    });

    test(
      'clock-change repair is Android-only, unique, and backs off',
      () async {
        expect(
          PrayerNotificationWork.clockChangeUniqueName,
          PrayerNotificationWork.repairUniqueName,
        );
        var iOSRegistered = false;
        final iOSResult = await PrayerNotificationWork.registerRepair(
          isAndroid: false,
          register: (_, _, _, _, _) async => iOSRegistered = true,
        );
        expect(iOSResult, isFalse);
        expect(iOSRegistered, isFalse);

        final registrations =
            <
              ({
                String name,
                String task,
                ExistingWorkPolicy policy,
                BackoffPolicy backoff,
                Duration delay,
              })
            >[];
        for (var event = 0; event < 3; event++) {
          await PrayerNotificationWork.registerRepair(
            isAndroid: true,
            register: (name, task, policy, backoff, delay) async {
              registrations.add((
                name: name,
                task: task,
                policy: policy,
                backoff: backoff,
                delay: delay,
              ));
            },
          );
        }

        expect(registrations, hasLength(3));
        expect(registrations.map((entry) => entry.name).toSet(), {
          PrayerNotificationWork.repairUniqueName,
        });
        expect(registrations.map((entry) => entry.task).toSet(), {
          PrayerNotificationWork.taskName,
        });
        expect(registrations.map((entry) => entry.policy).toSet(), {
          ExistingWorkPolicy.keep,
        });
        expect(registrations.map((entry) => entry.backoff).toSet(), {
          BackoffPolicy.exponential,
        });
        expect(registrations.map((entry) => entry.delay).toSet(), {
          const Duration(minutes: 15),
        });
      },
    );
  });

  group('background maintenance result handling', () {
    test('treats missing saved location as a safe completed pass', () async {
      var reconcileCalls = 0;
      final result = await PrayerNotificationBackgroundWorker.runMaintenance(
        initializeNotifications: () async {},
        reconcile: () async {
          reconcileCalls++;
          return const PrayerReconciliationResult(
            success: false,
            message: PrayerNotificationReconciler.missingLocationMessage,
          );
        },
      );

      expect(result, isTrue);
      expect(reconcileCalls, 1);
    });

    test(
      'requests WorkManager retry after reconciliation or initialization failure',
      () async {
        final reconciliationFailure =
            await PrayerNotificationBackgroundWorker.runMaintenance(
              initializeNotifications: () async {},
              reconcile: () async => const PrayerReconciliationResult(
                success: false,
                message: 'scheduled notification list unavailable',
              ),
            );
        final initializationFailure =
            await PrayerNotificationBackgroundWorker.runMaintenance(
              initializeNotifications: () async =>
                  throw StateError('plugin initialization failed'),
              reconcile: () async =>
                  const PrayerReconciliationResult(success: true),
            );

        expect(reconciliationFailure, isFalse);
        expect(initializationFailure, isFalse);
      },
    );
  });
}
