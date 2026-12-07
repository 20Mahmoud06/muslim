import 'package:flutter/foundation.dart';
import 'package:workmanager/workmanager.dart';

/// Shared identifiers for periodic, event-triggered, and repair maintenance.
class PrayerNotificationWork {
  PrayerNotificationWork._();

  @visibleForTesting
  static Future<void> Function()? repairSchedulerOverride;

  static const String periodicUniqueName = 'prayer_notification_maintenance_v1';
  static const String repairUniqueName = 'prayer_notification_repair_v1';
  // Clock/boot events and failure repair share one KEEP one-off chain so a
  // running task cannot enqueue a parallel repair generation.
  static const String clockChangeUniqueName = repairUniqueName;
  static const String taskName = 'refresh_prayer_notification_schedule';

  static const Duration frequency = Duration(hours: 24);
  static const Duration retryBackoff = Duration(minutes: 15);

  static Future<void> scheduleRepairIfAndroid() async {
    if (defaultTargetPlatform != TargetPlatform.android) return;
    final override = repairSchedulerOverride;
    if (override != null) {
      await override();
      return;
    }
    await registerRepair(
      isAndroid: true,
      register: (uniqueName, taskName, policy, backoff, delay) =>
          Workmanager().registerOneOffTask(
            uniqueName,
            taskName,
            existingWorkPolicy: policy,
            backoffPolicy: backoff,
            backoffPolicyDelay: delay,
          ),
    );
  }

  @visibleForTesting
  static Future<bool> registerRepair({
    required bool isAndroid,
    required Future<void> Function(
      String uniqueName,
      String taskName,
      ExistingWorkPolicy policy,
      BackoffPolicy backoff,
      Duration backoffDelay,
    )
    register,
  }) async {
    if (!isAndroid) return false;
    await register(
      repairUniqueName,
      taskName,
      ExistingWorkPolicy.keep,
      BackoffPolicy.exponential,
      retryBackoff,
    );
    return true;
  }
}
