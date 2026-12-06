import 'package:flutter_test/flutter_test.dart';
import 'package:muslim/features/prayer_times/models/prayer_occurrence.dart';
import 'package:muslim/features/prayer_times/prayer_schedule_planner.dart';
import 'package:muslim/features/prayer_times/prayer_times_calculator.dart';

const _cairoLatitude = 30.0444;
const _cairoLongitude = 31.2357;
const _newYorkLatitude = 40.7128;
const _newYorkLongitude = -74.0060;
const _allPrayers = <PrayerIdentity>{
  PrayerIdentity.fajr,
  PrayerIdentity.dhuhr,
  PrayerIdentity.asr,
  PrayerIdentity.maghrib,
  PrayerIdentity.isha,
};

String _dateKey(DateTime date) =>
    '${date.year.toString().padLeft(4, '0')}'
    '-${date.month.toString().padLeft(2, '0')}'
    '-${date.day.toString().padLeft(2, '0')}';

List<String> _serialize(List<PrayerOccurrence> occurrences) => occurrences
    .map((occurrence) =>
        '${occurrence.occurrenceKey}|${occurrence.localTime.microsecondsSinceEpoch}')
    .toList();

void main() {
  group('PrayerOccurrence identity', () {
    test('uses explicit stable keys for all five prayer identities', () {
      const expectedKeys = <PrayerIdentity, String>{
        PrayerIdentity.fajr: '2026-12-31:fajr',
        PrayerIdentity.dhuhr: '2026-12-31:dhuhr',
        PrayerIdentity.asr: '2026-12-31:asr',
        PrayerIdentity.maghrib: '2026-12-31:maghrib',
        PrayerIdentity.isha: '2026-12-31:isha',
      };

      for (final entry in expectedKeys.entries) {
        final occurrence = PrayerOccurrence.fromCalculatedTime(
          prayer: entry.key,
          localTime: DateTime(2026, 12, 31, 12),
        );

        expect(occurrence.occurrenceKey, entry.value);
      }
    });

    test('rejects UTC input for a local calculated occurrence', () {
      expect(
        () => PrayerOccurrence.fromCalculatedTime(
          prayer: PrayerIdentity.fajr,
          localTime: DateTime.utc(2026, 12, 31, 12),
        ),
        throwsArgumentError,
      );
    });
  });

  group('PrayerSchedulePlanner basic planning', () {
    test('plans all five prayers in chronological order with stable keys', () {
      final occurrences = const PrayerSchedulePlanner(horizonDays: 1).plan(
        latitude: _cairoLatitude,
        longitude: _cairoLongitude,
        startLocalDate: DateTime(2026, 12, 31),
        evaluationTime: DateTime.utc(2026, 12, 31),
        enabledPrayers: _allPrayers,
      );

      expect(occurrences, hasLength(5));
      expect(
        occurrences.map((occurrence) => occurrence.prayer).toList(),
        PrayerIdentity.values,
      );
      expect(
        occurrences.map((occurrence) => occurrence.localTime.microsecondsSinceEpoch),
        orderedEquals(
          occurrences
              .map((occurrence) => occurrence.localTime.microsecondsSinceEpoch)
              .toList()
            ..sort(),
        ),
      );

      for (final occurrence in occurrences) {
        expect(occurrence.localTime.isUtc, isFalse);
        expect(
          occurrence.localDate,
          DateTime(
            occurrence.localTime.year,
            occurrence.localTime.month,
            occurrence.localTime.day,
          ),
        );
        expect(
          occurrence.occurrenceKey,
          '${_dateKey(occurrence.localDate)}:${occurrence.prayer.name}',
        );
      }
    });

    test('plans only the explicitly enabled subset', () {
      const enabled = {PrayerIdentity.fajr, PrayerIdentity.maghrib};
      final occurrences = const PrayerSchedulePlanner(horizonDays: 1).plan(
        latitude: _cairoLatitude,
        longitude: _cairoLongitude,
        startLocalDate: DateTime(2026, 12, 31),
        evaluationTime: DateTime.utc(2026, 12, 31),
        enabledPrayers: enabled,
      );

      expect(occurrences.map((item) => item.prayer).toSet(), enabled);
    });

    test('returns no occurrences when no prayers are enabled', () {
      final occurrences = const PrayerSchedulePlanner().plan(
        latitude: _cairoLatitude,
        longitude: _cairoLongitude,
        startLocalDate: DateTime(2026, 12, 31),
        evaluationTime: DateTime.utc(2026, 12, 31),
        enabledPrayers: const {},
      );

      expect(occurrences, isEmpty);
    });

    test('uses the configurable 14-day default and supports a 30-day horizon', () {
      expect(
        const PrayerSchedulePlanner().horizonDays,
        PrayerSchedulePlanner.defaultHorizonDays,
      );

      final occurrences = const PrayerSchedulePlanner(horizonDays: 30).plan(
        latitude: _cairoLatitude,
        longitude: _cairoLongitude,
        startLocalDate: DateTime(2026, 12, 31),
        evaluationTime: DateTime.utc(2020, 1, 1),
        enabledPrayers: _allPrayers,
      );

      expect(occurrences, hasLength(150));
    });
  });

  group('PrayerSchedulePlanner time filtering', () {
    test('includes all prayers when evaluation is before today’s first prayer', () {
      final occurrences = const PrayerSchedulePlanner(horizonDays: 1).plan(
        latitude: _cairoLatitude,
        longitude: _cairoLongitude,
        startLocalDate: DateTime(2026, 12, 31),
        evaluationTime: DateTime.utc(2026, 12, 31),
        enabledPrayers: _allPrayers,
      );

      expect(occurrences.map((item) => item.prayer).toSet(), _allPrayers);
    });

    test('excludes past prayers but retains future prayers today and tomorrow', () {
      final occurrences = const PrayerSchedulePlanner(horizonDays: 2).plan(
        latitude: _cairoLatitude,
        longitude: _cairoLongitude,
        startLocalDate: DateTime(2026, 12, 31),
        // Cairo Dhuhr is about 09:59 UTC and Asr about 12:47 UTC.
        evaluationTime: DateTime.utc(2026, 12, 31, 11),
        enabledPrayers: _allPrayers,
      );

      expect(
        occurrences.take(3).map((item) => item.prayer).toList(),
        [PrayerIdentity.asr, PrayerIdentity.maghrib, PrayerIdentity.isha],
      );
      expect(occurrences, hasLength(8));
    });

    test('excludes an occurrence exactly equal to evaluation time', () {
      const dhuhrEpochMicros = 1798711139000000;
      final occurrences = const PrayerSchedulePlanner(horizonDays: 2).plan(
        latitude: _cairoLatitude,
        longitude: _cairoLongitude,
        startLocalDate: DateTime(2026, 12, 31),
        evaluationTime: DateTime.fromMicrosecondsSinceEpoch(
          dhuhrEpochMicros,
          isUtc: true,
        ),
        enabledPrayers: _allPrayers,
      );

      expect(
        occurrences.where((item) =>
            item.localTime.microsecondsSinceEpoch == dhuhrEpochMicros),
        isEmpty,
      );
      expect(occurrences, hasLength(8));
    });

    test('excludes all remaining prayers today when evaluation is after Isha', () {
      final occurrences = const PrayerSchedulePlanner(horizonDays: 2).plan(
        latitude: _cairoLatitude,
        longitude: _cairoLongitude,
        startLocalDate: DateTime(2026, 12, 31),
        evaluationTime: DateTime.utc(2026, 12, 31, 20),
        enabledPrayers: _allPrayers,
      );

      expect(occurrences, hasLength(5));
      expect(
        occurrences.map((item) => item.prayer).toSet(),
        _allPrayers,
      );
    });
  });

  group('PrayerSchedulePlanner calendar dates', () {
    test('covers month and year boundaries using the exclusive end date', () {
      final occurrences = const PrayerSchedulePlanner(horizonDays: 2).plan(
        latitude: _cairoLatitude,
        longitude: _cairoLongitude,
        startLocalDate: DateTime(2026, 12, 31),
        evaluationTime: DateTime.utc(2020, 1, 1),
        enabledPrayers: _allPrayers,
      );

      final expectedTimes = [
        for (final date in [DateTime(2026, 12, 31), DateTime(2027, 1, 1)])
          ..._timesFor(_cairoLatitude, _cairoLongitude, date),
      ]..sort((a, b) => a.compareTo(b));

      expect(occurrences.map((item) => item.localTime), expectedTimes);
      expect(occurrences, hasLength(10));
    });

    test('includes leap day when the horizon crosses February', () {
      final occurrences = const PrayerSchedulePlanner(horizonDays: 3).plan(
        latitude: _cairoLatitude,
        longitude: _cairoLongitude,
        startLocalDate: DateTime(2028, 2, 28),
        evaluationTime: DateTime.utc(2020, 1, 1),
        enabledPrayers: _allPrayers,
      );

      final expectedTimes = [
        for (final date in [
          DateTime(2028, 2, 28),
          DateTime(2028, 2, 29),
          DateTime(2028, 3, 1),
        ])
          ..._timesFor(_cairoLatitude, _cairoLongitude, date),
      ]..sort((a, b) => a.compareTo(b));

      expect(occurrences.map((item) => item.localTime), expectedTimes);
      expect(occurrences, hasLength(15));
    });

    test('constructs local calendar dates around New York DST transition dates', () {
      // These dates are New York DST transition dates. The test does not set
      // or assert the runtime timezone, so it does not prove New York timezone
      // conversion or DST behavior on every device timezone.
      final start = DateTime(2027, 3, 13);
      final dates = [
        start,
        DateTime(start.year, start.month, start.day + 1),
        DateTime(start.year, start.month, start.day + 2),
      ];
      final occurrences = const PrayerSchedulePlanner(horizonDays: 3).plan(
        latitude: _newYorkLatitude,
        longitude: _newYorkLongitude,
        startLocalDate: start,
        evaluationTime: DateTime.utc(2020, 1, 1),
        enabledPrayers: _allPrayers,
      );
      final expectedTimes = [
        for (final date in dates)
          ..._timesFor(_newYorkLatitude, _newYorkLongitude, date),
      ]..sort((a, b) => a.compareTo(b));

      expect(occurrences.map((item) => item.localTime), expectedTimes);
      expect(occurrences, hasLength(15));
    });
  });

  test('respects every one of the 32 preference combinations', () {
    final values = PrayerIdentity.values;

    for (var mask = 0; mask < (1 << values.length); mask++) {
      final enabled = <PrayerIdentity>{
        for (var index = 0; index < values.length; index++)
          if ((mask & (1 << index)) != 0) values[index],
      };
      final occurrences = PrayerSchedulePlanner(horizonDays: 1).plan(
        latitude: _cairoLatitude,
        longitude: _cairoLongitude,
        startLocalDate: DateTime(2026, 12, 31),
        evaluationTime: DateTime.utc(2026, 12, 31),
        enabledPrayers: enabled,
      );

      expect(
        occurrences.map((item) => item.prayer).toSet(),
        enabled,
        reason: 'preference mask $mask',
      );
      expect(
        occurrences.every((item) => enabled.contains(item.prayer)),
        isTrue,
        reason: 'disabled prayer in preference mask $mask',
      );
    }
  });

  group('PrayerSchedulePlanner validation and determinism', () {
    test('rejects invalid coordinates', () {
      void plan({double latitude = _cairoLatitude, double longitude = _cairoLongitude}) {
        const PrayerSchedulePlanner().plan(
          latitude: latitude,
          longitude: longitude,
          startLocalDate: DateTime(2026, 12, 31),
          evaluationTime: DateTime.utc(2020, 1, 1),
          enabledPrayers: _allPrayers,
        );
      }

      expect(() => plan(latitude: -90.0001), throwsArgumentError);
      expect(() => plan(latitude: 90.0001), throwsArgumentError);
      expect(() => plan(longitude: -180.0001), throwsArgumentError);
      expect(() => plan(longitude: 180.0001), throwsArgumentError);
      expect(() => plan(latitude: double.nan), throwsArgumentError);
      expect(() => plan(longitude: double.infinity), throwsArgumentError);
      expect(() => plan(latitude: double.negativeInfinity), throwsArgumentError);
    });

    test('rejects non-positive horizons and UTC start dates', () {
      expect(
        () => const PrayerSchedulePlanner(horizonDays: 0).plan(
          latitude: _cairoLatitude,
          longitude: _cairoLongitude,
          startLocalDate: DateTime(2026, 12, 31),
          evaluationTime: DateTime.utc(2020, 1, 1),
          enabledPrayers: _allPrayers,
        ),
        throwsArgumentError,
      );
      expect(
        () => const PrayerSchedulePlanner(horizonDays: -1).plan(
          latitude: _cairoLatitude,
          longitude: _cairoLongitude,
          startLocalDate: DateTime(2026, 12, 31),
          evaluationTime: DateTime.utc(2020, 1, 1),
          enabledPrayers: _allPrayers,
        ),
        throwsArgumentError,
      );
      expect(
        () => const PrayerSchedulePlanner().plan(
          latitude: _cairoLatitude,
          longitude: _cairoLongitude,
          startLocalDate: DateTime.utc(2026, 12, 31),
          evaluationTime: DateTime.utc(2020, 1, 1),
          enabledPrayers: _allPrayers,
        ),
        throwsArgumentError,
      );
    });

    test('identical inputs produce identical results without mutating preferences', () {
      final enabled = <PrayerIdentity>{PrayerIdentity.fajr, PrayerIdentity.isha};
      final original = Set<PrayerIdentity>.of(enabled);
      const planner = PrayerSchedulePlanner(horizonDays: 4);

      final first = planner.plan(
        latitude: _cairoLatitude,
        longitude: _cairoLongitude,
        startLocalDate: DateTime(2026, 12, 31),
        evaluationTime: DateTime.utc(2026, 12, 31),
        enabledPrayers: enabled,
      );
      final second = planner.plan(
        latitude: _cairoLatitude,
        longitude: _cairoLongitude,
        startLocalDate: DateTime(2026, 12, 31),
        evaluationTime: DateTime.utc(2026, 12, 31),
        enabledPrayers: enabled,
      );

      expect(_serialize(first), _serialize(second));
      expect(enabled, original);
      expect(() => first.clear(), throwsUnsupportedError);
    });
  });
}

List<DateTime> _timesFor(double latitude, double longitude, DateTime date) {
  final model = PrayerTimesCalculator.calculate(
    latitude: latitude,
    longitude: longitude,
    localDate: date,
    evaluationTime: DateTime.utc(2020, 1, 1),
  );
  return [model.fajr, model.dhuhr, model.asr, model.maghrib, model.isha];
}
