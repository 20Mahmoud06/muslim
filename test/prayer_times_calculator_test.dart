import 'package:flutter_test/flutter_test.dart';
import 'package:muslim/features/prayer_times/prayer_times_calculator.dart';

typedef _Fixture = ({
  String label,
  double latitude,
  double longitude,
  int year,
  int month,
  int day,
  List<int> prayerEpochMicros,
});

// Captured before extraction by running the legacy adhan_dart calculation and
// PrayerTimesModel conversion used inside PrayerTimesService on the repository's
// Egypt Standard Time runtime.
// Values are instants, so the expected local clock representation is runtime
// timezone dependent while these epoch-microsecond values are not.
// These tests do not set or verify the Dart runtime timezone; they prove
// instant parity only and do not establish behavior across multiple zones.
const _fixtures = <_Fixture>[
  (
    label: 'Cairo 2026-12-31',
    latitude: 30.0444,
    longitude: 31.2357,
    year: 2026,
    month: 12,
    day: 31,
    prayerEpochMicros: [
      1798687087000000,
      1798711139000000,
      1798721214000000,
      1798729522000000,
      1798734499000000,
    ],
  ),
  (
    label: 'Cairo 2027-01-01',
    latitude: 30.0444,
    longitude: 31.2357,
    year: 2027,
    month: 1,
    day: 1,
    prayerEpochMicros: [
      1798773507000000,
      1798797568000000,
      1798807654000000,
      1798815964000000,
      1798820938000000,
    ],
  ),
  (
    label: 'Cairo 2028-02-29',
    latitude: 30.0444,
    longitude: 31.2357,
    year: 2028,
    month: 2,
    day: 29,
    prayerEpochMicros: [
      1835405717000000,
      1835431708000000,
      1835443543000000,
      1835452417000000,
      1835457056000000,
    ],
  ),
  (
    label: 'New York coordinates 2027-03-14 (spring DST date)',
    latitude: 40.7128,
    longitude: -74.0060,
    year: 2027,
    month: 3,
    day: 14,
    prayerEpochMicros: [
      1805016619000000,
      1805043972000000,
      1805055987000000,
      1805065291000000,
      1805070610000000,
    ],
  ),
  (
    label: 'New York coordinates 2027-11-07 (fall DST date)',
    latitude: 40.7128,
    longitude: -74.0060,
    year: 2027,
    month: 11,
    day: 7,
    prayerEpochMicros: [
      1825581105000000,
      1825605641000000,
      1825615342000000,
      1825623942000000,
      1825629388000000,
    ],
  ),
  (
    label: 'New York coordinates 2027-01-01',
    latitude: 40.7128,
    longitude: -74.0060,
    year: 2027,
    month: 1,
    day: 1,
    prayerEpochMicros: [
      1798799608000000,
      1798822834000000,
      1798831300000000,
      1798839554000000,
      1798845296000000,
    ],
  ),
];

void main() {
  for (final fixture in _fixtures) {
    test('matches pre-refactor instants: ${fixture.label}', () {
      final model = PrayerTimesCalculator.calculate(
        latitude: fixture.latitude,
        longitude: fixture.longitude,
        localDate: DateTime(fixture.year, fixture.month, fixture.day),
        evaluationTime: DateTime(fixture.year, fixture.month, fixture.day, 12),
      );
      final prayerTimes = [
        model.fajr,
        model.dhuhr,
        model.asr,
        model.maghrib,
        model.isha,
      ];

      expect(
        prayerTimes.map((time) => time.microsecondsSinceEpoch).toList(),
        fixture.prayerEpochMicros,
      );
      for (var index = 0; index < prayerTimes.length; index++) {
        expect(
          prayerTimes[index],
          DateTime.fromMicrosecondsSinceEpoch(
            fixture.prayerEpochMicros[index],
            isUtc: true,
          ).toLocal(),
        );
        expect(prayerTimes[index].isUtc, isFalse);
      }
    });
  }

  test('normalizes the supplied local date without changing its calendar day', () {
    final midnight = PrayerTimesCalculator.calculate(
      latitude: 30.0444,
      longitude: 31.2357,
      localDate: DateTime(2026, 12, 31),
      evaluationTime: DateTime(2026, 12, 31, 12),
    );
    final afternoon = PrayerTimesCalculator.calculate(
      latitude: 30.0444,
      longitude: 31.2357,
      localDate: DateTime(2026, 12, 31, 17, 45),
      evaluationTime: DateTime(2026, 12, 31, 12),
    );

    expect(afternoon.fajr, midnight.fajr);
    expect(afternoon.dhuhr, midnight.dhuhr);
    expect(afternoon.asr, midnight.asr);
    expect(afternoon.maghrib, midnight.maghrib);
    expect(afternoon.isha, midnight.isha);
  });

  test('rejects UTC input instead of reinterpreting it as a local date', () {
    expect(
      () => PrayerTimesCalculator.calculate(
        latitude: 30.0444,
        longitude: 31.2357,
        localDate: DateTime.utc(2026, 12, 31),
        evaluationTime: DateTime(2026, 12, 31, 12),
      ),
      throwsArgumentError,
    );
  });

  test('uses explicit evaluation time for current and next prayer metadata', () {
    final beforeAsr = PrayerTimesCalculator.calculate(
      latitude: 30.0444,
      longitude: 31.2357,
      localDate: DateTime(2026, 12, 31),
      evaluationTime: DateTime.utc(2026, 12, 31, 11),
    );
    expect(beforeAsr.currentPrayer, 'dhuhr');
    expect(beforeAsr.nextPrayer, 'asr');
    expect(beforeAsr.nextPrayerTime, beforeAsr.asr);

    final afterIsha = PrayerTimesCalculator.calculate(
      latitude: 30.0444,
      longitude: 31.2357,
      localDate: DateTime(2026, 12, 31),
      evaluationTime: DateTime.utc(2026, 12, 31, 17),
    );
    expect(afterIsha.currentPrayer, 'isha');
    expect(afterIsha.nextPrayer, 'fajrAfter');
    expect(
      afterIsha.nextPrayerTime!.microsecondsSinceEpoch,
      _fixtures[1].prayerEpochMicros.first,
    );
  });
}
