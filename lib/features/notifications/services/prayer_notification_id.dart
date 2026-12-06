import 'package:awesome_notifications/awesome_notifications.dart';

import '../../prayer_times/models/prayer_occurrence.dart';

/// Generates stable, positive IDs for date-specific prayer schedules.
///
/// This range is reserved for prayer occurrences and is intentionally separate
/// from the app's current reminder and legacy notification IDs.
class PrayerNotificationId {
  PrayerNotificationId._();

  static const int _baseId = 1000;
  static const int _prayersPerDay = 5;
  static const int minimumId = _baseId + 1;
  static const int maximumId = 18263125;

  static bool isPrayerNotificationId(int id) =>
      id >= minimumId && id <= maximumId;

  static int forOccurrence(PrayerOccurrence occurrence) {
    final date = occurrence.localDate;
    if (date.year < 0 || date.year > 9999) {
      throw RangeError.range(
        date.year,
        0,
        9999,
        'year',
        'Prayer notification IDs support calendar years 0000 through 9999.',
      );
    }
    final dayOrdinal = DateTime.utc(
      date.year,
      date.month,
      date.day,
    ).difference(DateTime.utc(0, 1, 1)).inDays;

    final id =
        _baseId +
        (dayOrdinal * _prayersPerDay) +
        _prayerCode(occurrence.prayer);

    if (id <= 0 || id > maximumId || id > AwesomeNotifications.maxID) {
      throw RangeError.range(
        id,
        1,
        AwesomeNotifications.maxID,
        'id',
        'Prayer notification ID is outside the supported range.',
      );
    }

    return id;
  }

  static int _prayerCode(PrayerIdentity prayer) {
    switch (prayer) {
      case PrayerIdentity.fajr:
        return 1;
      case PrayerIdentity.dhuhr:
        return 2;
      case PrayerIdentity.asr:
        return 3;
      case PrayerIdentity.maghrib:
        return 4;
      case PrayerIdentity.isha:
        return 5;
    }
  }
}
