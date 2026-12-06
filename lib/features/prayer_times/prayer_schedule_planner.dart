import 'models/prayer_occurrence.dart';
import 'models/prayer_times_model.dart';
import 'prayer_times_calculator.dart';

/// Pure planner for future, date-specific prayer occurrences.
///
/// Dates in the horizon are local calendar dates. The start date is included;
/// the date `horizonDays` calendar days later is excluded. Each next date is
/// constructed from calendar components so daylight-saving changes do not
/// turn a local day into a fixed 24-hour duration.
class PrayerSchedulePlanner {
  static const int defaultHorizonDays = 14;

  const PrayerSchedulePlanner({
    this.horizonDays = defaultHorizonDays,
  });

  final int horizonDays;

  List<PrayerOccurrence> plan({
    required double latitude,
    required double longitude,
    required DateTime startLocalDate,
    required DateTime evaluationTime,
    required Set<PrayerIdentity> enabledPrayers,
  }) {
    _validateCoordinates(latitude, longitude);
    _validateHorizon(horizonDays);
    if (startLocalDate.isUtc) {
      throw ArgumentError.value(
        startLocalDate,
        'startLocalDate',
        'Must be a local calendar date, not a UTC DateTime.',
      );
    }

    final enabled = Set<PrayerIdentity>.unmodifiable(enabledPrayers);
    if (enabled.isEmpty) return const [];

    final start = DateTime(
      startLocalDate.year,
      startLocalDate.month,
      startLocalDate.day,
    );
    final endExclusive = _calendarDateAfter(start, horizonDays);
    final occurrences = <PrayerOccurrence>[];

    var date = start;
    while (date.isBefore(endExclusive)) {
      final times = PrayerTimesCalculator.calculate(
        latitude: latitude,
        longitude: longitude,
        localDate: date,
        evaluationTime: evaluationTime,
      );

      for (final prayer in PrayerIdentity.values) {
        if (!enabled.contains(prayer)) continue;

        final time = _timeFor(prayer, times);
        if (!time.isAfter(evaluationTime)) continue;

        occurrences.add(
          PrayerOccurrence.fromCalculatedTime(
            prayer: prayer,
            localTime: time,
          ),
        );
      }

      date = _calendarDateAfter(date, 1);
    }

    occurrences.sort((a, b) {
      final timeOrder = a.localTime.compareTo(b.localTime);
      if (timeOrder != 0) return timeOrder;
      return a.prayer.index.compareTo(b.prayer.index);
    });

    return List<PrayerOccurrence>.unmodifiable(occurrences);
  }

  static DateTime _calendarDateAfter(DateTime date, int days) {
    try {
      final result = DateTime(date.year, date.month, date.day + days);
      if (!result.isAfter(date)) {
        throw ArgumentError('Calendar date range is outside DateTime limits.');
      }
      return result;
    } on RangeError {
      throw ArgumentError('Calendar date range is outside DateTime limits.');
    }
  }

  static void _validateCoordinates(double latitude, double longitude) {
    if (!latitude.isFinite || latitude < -90 || latitude > 90) {
      throw ArgumentError.value(latitude, 'latitude', 'Must be finite and in [-90, 90].');
    }
    if (!longitude.isFinite || longitude < -180 || longitude > 180) {
      throw ArgumentError.value(
        longitude,
        'longitude',
        'Must be finite and in [-180, 180].',
      );
    }
  }

  static void _validateHorizon(int days) {
    if (days <= 0) {
      throw ArgumentError.value(days, 'horizonDays', 'Must be greater than zero.');
    }
  }

  static DateTime _timeFor(PrayerIdentity prayer, PrayerTimesModel times) {
    switch (prayer) {
      case PrayerIdentity.fajr:
        return times.fajr;
      case PrayerIdentity.dhuhr:
        return times.dhuhr;
      case PrayerIdentity.asr:
        return times.asr;
      case PrayerIdentity.maghrib:
        return times.maghrib;
      case PrayerIdentity.isha:
        return times.isha;
    }
  }
}
