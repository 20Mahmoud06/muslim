/// The five obligatory prayers supported by the schedule planner.
enum PrayerIdentity {
  fajr,
  dhuhr,
  asr,
  maghrib,
  isha,
}

extension PrayerIdentityKey on PrayerIdentity {
  String get stableKey {
    switch (this) {
      case PrayerIdentity.fajr:
        return 'fajr';
      case PrayerIdentity.dhuhr:
        return 'dhuhr';
      case PrayerIdentity.asr:
        return 'asr';
      case PrayerIdentity.maghrib:
        return 'maghrib';
      case PrayerIdentity.isha:
        return 'isha';
    }
  }
}

/// One calculated prayer occurrence in the device's local timezone.
class PrayerOccurrence {
  const PrayerOccurrence._({
    required this.prayer,
    required this.localDate,
    required this.localTime,
    required this.occurrenceKey,
  });

  final PrayerIdentity prayer;

  /// Local midnight for the calendar date on which [localTime] occurs.
  final DateTime localDate;

  /// The exact calculated prayer time converted using the runtime timezone.
  final DateTime localTime;

  /// Stable key in `YYYY-MM-DD:prayer_key` form.
  final String occurrenceKey;

  factory PrayerOccurrence.fromCalculatedTime({
    required PrayerIdentity prayer,
    required DateTime localTime,
  }) {
    if (localTime.isUtc) {
      throw ArgumentError.value(
        localTime,
        'localTime',
        'Must be a local DateTime, not a UTC DateTime.',
      );
    }

    final localDate = DateTime(localTime.year, localTime.month, localTime.day);
    final dateKey = '${localDate.year.toString().padLeft(4, '0')}'
        '-${localDate.month.toString().padLeft(2, '0')}'
        '-${localDate.day.toString().padLeft(2, '0')}';

    return PrayerOccurrence._(
      prayer: prayer,
      localDate: localDate,
      localTime: localTime,
      occurrenceKey: '$dateKey:${prayer.stableKey}',
    );
  }
}
