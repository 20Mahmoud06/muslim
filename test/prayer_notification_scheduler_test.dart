import 'package:awesome_notifications/awesome_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muslim/features/notifications/constants/notification_constants.dart';
import 'package:muslim/features/notifications/services/prayer_notification_id.dart';
import 'package:muslim/features/notifications/services/prayer_notification_scheduler.dart';
import 'package:muslim/features/prayer_times/models/prayer_occurrence.dart';

PrayerOccurrence occurrence(PrayerIdentity prayer, DateTime localTime) =>
    PrayerOccurrence.fromCalculatedTime(prayer: prayer, localTime: localTime);

void main() {
  group('PrayerNotificationId', () {
    test('assigns distinct deterministic IDs to all prayers on one date', () {
      final date = DateTime(2025, 6, 1, 4, 30);
      final occurrences = PrayerIdentity.values
          .map((prayer) => occurrence(prayer, date))
          .toList();
      final ids = occurrences.map(PrayerNotificationId.forOccurrence).toList();

      expect(ids.toSet(), hasLength(PrayerIdentity.values.length));
      for (final item in occurrences) {
        expect(
          PrayerNotificationId.forOccurrence(item),
          PrayerNotificationId.forOccurrence(
            occurrence(item.prayer, item.localTime),
          ),
        );
      }
    });

    test(
      'different dates, month/year boundaries, leap day, and DST dates differ',
      () {
        const prayer = PrayerIdentity.fajr;
        final dates = [
          DateTime(2024, 12, 31, 5),
          DateTime(2025, 1, 1, 5),
          DateTime(2024, 2, 28, 5),
          DateTime(2024, 2, 29, 5),
          DateTime(2024, 3, 1, 5),
          // Calendar labels around common North American DST transitions.
          DateTime(2025, 3, 8, 5),
          DateTime(2025, 3, 9, 5),
          DateTime(2025, 3, 10, 5),
          DateTime(2025, 11, 1, 5),
          DateTime(2025, 11, 2, 5),
          DateTime(2025, 11, 3, 5),
        ];
        final ids = dates
            .map(
              (date) =>
                  PrayerNotificationId.forOccurrence(occurrence(prayer, date)),
            )
            .toList();

        expect(ids.toSet(), hasLength(dates.length));
        expect(
          PrayerNotificationId.forOccurrence(
            occurrence(prayer, DateTime(2025, 1, 1, 5)),
          ),
          isNot(
            PrayerNotificationId.forOccurrence(
              occurrence(prayer, DateTime(2025, 1, 2, 5)),
            ),
          ),
        );
      },
    );

    test(
      'IDs avoid existing ranges and fit supported DateTime/plugin bounds',
      () {
        final reservedIds = {
          ...List<int>.generate(5, (index) => index + 1),
          ...List<int>.generate(3, (index) => index + 100),
          ...List<int>.generate(5, (index) => index + 201),
          ...List<int>.generate(5, (index) => index + 301),
        };
        final dates = [
          DateTime(0, 1, 1),
          DateTime(2024, 2, 29),
          DateTime(9999, 12, 31),
        ];

        for (final date in dates) {
          for (final prayer in PrayerIdentity.values) {
            final id = PrayerNotificationId.forOccurrence(
              occurrence(prayer, date),
            );
            expect(id, greaterThan(0));
            expect(id, lessThanOrEqualTo(AwesomeNotifications.maxID));
            expect(reservedIds, isNot(contains(id)));
          }
        }
        expect(
          PrayerNotificationId.forOccurrence(
            occurrence(PrayerIdentity.isha, DateTime(9999, 12, 31, 5)),
          ),
          18263125,
        );
        expect(
          () => PrayerNotificationId.forOccurrence(
            occurrence(PrayerIdentity.fajr, DateTime(-1, 12, 31, 5)),
          ),
          throwsRangeError,
        );
        expect(
          () => PrayerNotificationId.forOccurrence(
            occurrence(PrayerIdentity.fajr, DateTime(10000, 1, 1, 5)),
          ),
          throwsRangeError,
        );
      },
    );
  });

  group('PrayerNotificationScheduler', () {
    test(
      'maps all prayer identities and preserves exact one-shot local times',
      () async {
        const titles = {
          PrayerIdentity.fajr: 'حان الآن موعد صلاة الفجر',
          PrayerIdentity.dhuhr: 'حان الآن موعد صلاة الظهر',
          PrayerIdentity.asr: 'حان الآن موعد صلاة العصر',
          PrayerIdentity.maghrib: 'حان الآن موعد صلاة المغرب',
          PrayerIdentity.isha: 'حان الآن موعد صلاة العشاء',
        };
        final scheduledContent = <NotificationContent>[];
        final schedules = <NotificationSchedule?>[];
        final items = PrayerIdentity.values
            .map((prayer) => occurrence(prayer, DateTime(2025, 6, 1, 4, 5, 37)))
            .toList();
        final scheduler = PrayerNotificationScheduler(
          createNotification: ({required content, required schedule}) async {
            scheduledContent.add(content);
            schedules.add(schedule);
            return true;
          },
        );

        final result = await scheduler.scheduleOccurrences(items);

        expect(result.isSuccess, isTrue);
        expect(result.scheduled, items);
        expect(result.failures, isEmpty);
        expect(
          scheduledContent.map((content) => content.title),
          items.map((item) => titles[item.prayer]),
        );
        for (var index = 0; index < items.length; index++) {
          final content = scheduledContent[index];
          final schedule = schedules[index]! as NotificationCalendar;
          expect(content.id, PrayerNotificationId.forOccurrence(items[index]));
          expect(content.channelKey, NotificationConstants.prayerChannelKey);
          expect(content.payload, {'prayer': items[index].prayer.stableKey});
          expect(schedule.repeats, isFalse);
          expect(schedule.preciseAlarm, isTrue);
          expect(schedule.allowWhileIdle, isTrue);
          expect(schedule.year, items[index].localTime.year);
          expect(schedule.month, items[index].localTime.month);
          expect(schedule.day, items[index].localTime.day);
          expect(schedule.hour, items[index].localTime.hour);
          expect(schedule.minute, items[index].localTime.minute);
          expect(schedule.second, 37);
        }
      },
    );

    test(
      'reports false results and continues after thrown exceptions',
      () async {
        final items = PrayerIdentity.values
            .map((prayer) => occurrence(prayer, DateTime(2025, 6, 1, 4)))
            .toList();
        var calls = 0;
        final scheduler = PrayerNotificationScheduler(
          createNotification: ({required content, required schedule}) async {
            final call = calls++;
            if (call == 0) return false;
            if (call == 1) throw ArgumentError('simulated platform failure');
            return true;
          },
        );

        final result = await scheduler.scheduleOccurrences(items);

        expect(calls, items.length);
        expect(result.scheduled, items.skip(2));
        expect(result.failures, hasLength(2));
        expect(result.failures[0].occurrence, items[0]);
        expect(result.failures[0].error, isA<StateError>());
        expect(result.failures[1].occurrence, items[1]);
        expect(result.failures[1].error, isA<ArgumentError>());
      },
    );

    test('retrying an occurrence uses the same deterministic ID', () async {
      final item = occurrence(
        PrayerIdentity.asr,
        DateTime(2025, 6, 1, 15, 12, 9),
      );
      final seenIds = <int>[];
      final scheduler = PrayerNotificationScheduler(
        createNotification: ({required content, required schedule}) async {
          seenIds.add(content.id!);
          return true;
        },
      );

      await scheduler.scheduleOccurrences([item]);
      await scheduler.scheduleOccurrences([item]);

      expect(seenIds, [
        PrayerNotificationId.forOccurrence(item),
        PrayerNotificationId.forOccurrence(item),
      ]);
    });

    test('cancels only the requested occurrence ID', () async {
      final item = occurrence(PrayerIdentity.maghrib, DateTime(2025, 6, 1, 19));
      final canceledIds = <int>[];
      final scheduler = PrayerNotificationScheduler(
        createNotification: ({required content, required schedule}) async =>
            true,
        cancelSchedule: (id) async => canceledIds.add(id),
      );

      await scheduler.cancelOccurrence(item);

      expect(canceledIds, [PrayerNotificationId.forOccurrence(item)]);
    });
  });
}
