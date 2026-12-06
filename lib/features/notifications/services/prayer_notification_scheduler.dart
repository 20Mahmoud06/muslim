import 'package:awesome_notifications/awesome_notifications.dart';
import 'package:flutter/material.dart';

import '../../prayer_times/models/prayer_occurrence.dart';
import '../constants/notification_constants.dart';
import 'prayer_notification_id.dart';

typedef PrayerNotificationCreator =
    Future<bool> Function({
      required NotificationContent content,
      required NotificationSchedule? schedule,
    });
typedef PrayerNotificationCanceller = Future<void> Function(int id);

class PrayerNotificationFailure {
  const PrayerNotificationFailure({
    required this.occurrence,
    required this.error,
  });

  final PrayerOccurrence occurrence;
  final Object error;
}

class PrayerNotificationScheduleResult {
  PrayerNotificationScheduleResult({
    required List<PrayerOccurrence> scheduled,
    required List<PrayerNotificationFailure> failures,
  }) : scheduled = List.unmodifiable(scheduled),
       failures = List.unmodifiable(failures);

  final List<PrayerOccurrence> scheduled;
  final List<PrayerNotificationFailure> failures;

  bool get isSuccess => failures.isEmpty;
}

/// Schedules planner-generated prayer occurrences without changing app flow.
class PrayerNotificationScheduler {
  PrayerNotificationScheduler({
    PrayerNotificationCreator? createNotification,
    PrayerNotificationCanceller? cancelSchedule,
  }) : _createNotification = createNotification ?? _createWithPlugin,
       _cancelSchedule = cancelSchedule ?? _cancelWithPlugin;

  final PrayerNotificationCreator _createNotification;
  final PrayerNotificationCanceller _cancelSchedule;

  Future<PrayerNotificationScheduleResult> scheduleOccurrences(
    Iterable<PrayerOccurrence> occurrences,
  ) async {
    final scheduled = <PrayerOccurrence>[];
    final failures = <PrayerNotificationFailure>[];

    for (final occurrence in occurrences) {
      try {
        final created = await _createNotification(
          content: _contentFor(occurrence),
          schedule: NotificationCalendar.fromDate(
            date: occurrence.localTime,
            repeats: false,
            preciseAlarm: true,
            allowWhileIdle: true,
          ),
        );

        if (created) {
          scheduled.add(occurrence);
        } else {
          failures.add(
            PrayerNotificationFailure(
              occurrence: occurrence,
              error: StateError('createNotification returned false.'),
            ),
          );
        }
      } catch (error, stackTrace) {
        debugPrint(
          'Failed to schedule ${occurrence.occurrenceKey}: $error\n$stackTrace',
        );
        failures.add(
          PrayerNotificationFailure(occurrence: occurrence, error: error),
        );
      }
    }

    return PrayerNotificationScheduleResult(
      scheduled: scheduled,
      failures: failures,
    );
  }

  Future<void> cancelOccurrence(PrayerOccurrence occurrence) {
    return _cancelSchedule(PrayerNotificationId.forOccurrence(occurrence));
  }

  static Future<bool> _createWithPlugin({
    required NotificationContent content,
    required NotificationSchedule? schedule,
  }) {
    return AwesomeNotifications().createNotification(
      content: content,
      schedule: schedule,
    );
  }

  static Future<void> _cancelWithPlugin(int id) {
    return AwesomeNotifications().cancelSchedule(id);
  }

  static NotificationContent _contentFor(PrayerOccurrence occurrence) {
    // Keep the existing title/body wording and attach a stable prayer key.
    return NotificationContent(
      id: PrayerNotificationId.forOccurrence(occurrence),
      channelKey: NotificationConstants.prayerChannelKey,
      title: titleFor(occurrence.prayer),
      body: bodyFor(occurrence.prayer),
      payload: {'prayer': occurrence.prayer.stableKey},
      notificationLayout: NotificationLayout.Default,
      wakeUpScreen: true,
      fullScreenIntent: false,
      category: NotificationCategory.Reminder,
      criticalAlert: false,
      autoDismissible: true,
      backgroundColor: const Color(0xFF004437),
      color: Colors.white,
      locked: false,
    );
  }

  static String titleFor(PrayerIdentity prayer) => switch (prayer) {
    PrayerIdentity.fajr => 'حان الآن موعد صلاة الفجر',
    PrayerIdentity.dhuhr => 'حان الآن موعد صلاة الظهر',
    PrayerIdentity.asr => 'حان الآن موعد صلاة العصر',
    PrayerIdentity.maghrib => 'حان الآن موعد صلاة المغرب',
    PrayerIdentity.isha => 'حان الآن موعد صلاة العشاء',
  };

  static String bodyFor(PrayerIdentity prayer) => switch (prayer) {
    PrayerIdentity.fajr => 'الصلاة خير من النوم 🌅',
    PrayerIdentity.dhuhr ||
    PrayerIdentity.asr ||
    PrayerIdentity.maghrib ||
    PrayerIdentity.isha => 'حي على الصلاة 🕌',
  };
}
