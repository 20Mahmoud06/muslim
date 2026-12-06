import 'package:adhan_dart/adhan_dart.dart';

import 'models/prayer_times_model.dart';

/// Calculates prayer times for an explicit local calendar date and coordinates.
///
/// [localDate] is interpreted by its local year/month/day components. UTC dates
/// are rejected so a UTC instant is never silently reinterpreted as a local
/// calendar date. The time-of-day component is discarded. Prayer times retain
/// the existing device-local conversion performed by [PrayerTimesModel].
class PrayerTimesCalculator {
  const PrayerTimesCalculator._();

  static PrayerTimesModel calculate({
    required double latitude,
    required double longitude,
    required DateTime localDate,
    DateTime? evaluationTime,
  }) {
    if (localDate.isUtc) {
      throw ArgumentError.value(
        localDate,
        'localDate',
        'Must be a local calendar date, not a UTC DateTime.',
      );
    }

    // Rebuild local midnight from the calendar fields. This deliberately does
    // not convert the supplied date to UTC or apply a coordinate-based zone.
    final date = DateTime(localDate.year, localDate.month, localDate.day);
    final parameters = CalculationMethodParameters.egyptian()
      ..madhab = Madhab.shafi;

    final prayerTimes = PrayerTimes(
      coordinates: Coordinates(latitude, longitude),
      date: date,
      calculationParameters: parameters,
      precision: true,
    );

    return PrayerTimesModel.fromPrayerTimes(
      prayerTimes,
      evaluationTime: evaluationTime,
    );
  }
}
