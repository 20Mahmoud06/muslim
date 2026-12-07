import 'package:flutter/foundation.dart';
import 'package:workmanager/workmanager.dart';

import 'notification_service.dart';
import 'prayer_notification_reconciler.dart';
import 'prayer_notification_work.dart';

/// Android-only rolling schedule maintenance; alarm delivery stays native.
/// WorkManager is inexact and Android may defer work. A force-stopped app will
/// not run this worker again until the user launches the app.
class PrayerNotificationBackgroundWorker {
  PrayerNotificationBackgroundWorker._();

  static const String uniqueWorkName =
      PrayerNotificationWork.periodicUniqueName;
  static const String taskName = PrayerNotificationWork.taskName;
  static const Duration frequency = PrayerNotificationWork.frequency;

  static Future<void> registerIfAndroid() async {
    if (defaultTargetPlatform != TargetPlatform.android) return;

    await registerForPlatform(
      isAndroid: true,
      initialize: () =>
          Workmanager().initialize(prayerNotificationWorkDispatcher),
      register: () => Workmanager().registerPeriodicTask(
        uniqueWorkName,
        taskName,
        frequency: frequency,
        existingWorkPolicy: ExistingWorkPolicy.keep,
        backoffPolicy: BackoffPolicy.exponential,
        backoffPolicyDelay: const Duration(minutes: 15),
      ),
    );
  }

  @visibleForTesting
  static Future<bool> registerForPlatform({
    required bool isAndroid,
    required Future<void> Function() initialize,
    required Future<void> Function() register,
  }) async {
    if (!isAndroid) return false;
    await initialize();
    await register();
    return true;
  }

  @visibleForTesting
  static Future<bool> runMaintenance({
    required Future<void> Function() initializeNotifications,
    required Future<PrayerReconciliationResult> Function() reconcile,
  }) async {
    try {
      await initializeNotifications();
      final result = await reconcile();
      if (NotificationService.isPrayerReconciliationComplete(result) ||
          result.message ==
              PrayerNotificationReconciler.missingLocationMessage) {
        return true;
      }
      return false;
    } catch (error, stackTrace) {
      debugPrint(
        'Prayer notification background maintenance failed: $error\n$stackTrace',
      );
      return false;
    }
  }
}

@pragma('vm:entry-point')
void prayerNotificationWorkDispatcher() {
  Workmanager().executeTask((task, inputData) async {
    if (task != PrayerNotificationBackgroundWorker.taskName) return true;

    return PrayerNotificationBackgroundWorker.runMaintenance(
      initializeNotifications: NotificationService.initializeForBackground,
      reconcile: NotificationService.reconcilePrayerNotifications,
    );
  });
}
