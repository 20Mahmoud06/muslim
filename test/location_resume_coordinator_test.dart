import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:muslim/core/models/saved_location_snapshot.dart';
import 'package:muslim/core/services/device_time_zone_service.dart';
import 'package:muslim/core/services/native_location_service.dart';
import 'package:muslim/features/notifications/services/notification_service.dart';
import 'package:muslim/features/notifications/services/prayer_notification_reconciler.dart';
import 'package:muslim/features/prayer_times/services/location_resume_coordinator.dart';
import 'package:muslim/features/prayer_times/services/prayer_times_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(NotificationService.resetReconciliationCoalescingForTesting);
  tearDown(NotificationService.resetReconciliationCoalescingForTesting);

  group('LocationResumeCoordinator', () {
    test(
      'automatic resume checks location and reconciles changed location',
      () async {
        var revision = 0;
        var checks = 0;
        var reconciliations = 0;
        final coordinator = LocationResumeCoordinator(
          isFixedLocation: () async => false,
          locationRevision: () => revision,
          locationReconciliationKey: (revision) async =>
              'location:$revision:2026-01-01',
          checkAutomaticLocation: () async {
            checks++;
            revision++;
          },
          reconcilePrayerNotifications: (key) async {
            reconciliations++;
            return true;
          },
          refreshPrayerTimesForTimeZone: () async => true,
        );

        await coordinator.onResume(isAndroid: false);

        expect(checks, 1);
        expect(reconciliations, 1);
      },
    );

    test(
      'fixed resume does not check GPS; Android retains resume reconciliation',
      () async {
        var checks = 0;
        var reconciliations = 0;
        final coordinator = LocationResumeCoordinator(
          isFixedLocation: () async => true,
          locationRevision: () => 0,
          locationReconciliationKey: (revision) async =>
              'location:$revision:2026-01-01',
          checkAutomaticLocation: () async => checks++,
          reconcilePrayerNotifications: (key) async {
            reconciliations++;
            return true;
          },
          refreshPrayerTimesForTimeZone: () async => true,
        );

        await coordinator.onResume(isAndroid: false);
        expect(checks, 0);
        expect(reconciliations, 0);

        await coordinator.onResume(isAndroid: true);
        expect(checks, 0);
        expect(reconciliations, 1);
      },
    );

    test(
      'automatic resume without coordinate change does not reconcile on iOS',
      () async {
        var reconciliations = 0;
        final coordinator = LocationResumeCoordinator(
          isFixedLocation: () async => false,
          locationRevision: () => 3,
          locationReconciliationKey: (revision) async =>
              'location:$revision:2026-01-01',
          checkAutomaticLocation: () async {},
          reconcilePrayerNotifications: (key) async {
            reconciliations++;
            return true;
          },
          refreshPrayerTimesForTimeZone: () async => true,
        );

        await coordinator.onResume(isAndroid: false);
        expect(reconciliations, 0);
      },
    );

    test(
      'overlapping resumes share one location operation and reconciliation',
      () async {
        final check = Completer<void>();
        final started = Completer<void>();
        var checks = 0;
        var reconciliations = 0;
        final coordinator = LocationResumeCoordinator(
          isFixedLocation: () async => false,
          locationRevision: () => 0,
          locationReconciliationKey: (revision) async =>
              'location:$revision:2026-01-01',
          checkAutomaticLocation: () {
            checks++;
            if (!started.isCompleted) started.complete();
            return check.future;
          },
          reconcilePrayerNotifications: (key) async {
            reconciliations++;
            return true;
          },
          refreshPrayerTimesForTimeZone: () async => true,
        );

        final first = coordinator.onResume(isAndroid: true);
        await started.future;
        final second = coordinator.onResume(isAndroid: true);
        check.complete();
        await Future.wait([first, second]);

        expect(checks, 1);
        expect(reconciliations, 1);
      },
    );

    test(
      'changed Android resume uses the location revision key once',
      () async {
        var revision = 7;
        final keys = <String>[];
        final coordinator = LocationResumeCoordinator(
          isFixedLocation: () async => false,
          locationRevision: () => revision,
          locationReconciliationKey: (revision) async =>
              'location:$revision:2026-01-01',
          checkAutomaticLocation: () async => revision++,
          reconcilePrayerNotifications: (key) async {
            keys.add(key);
            return true;
          },
          refreshPrayerTimesForTimeZone: () async => true,
        );

        await coordinator.onResume(isAndroid: true);

        expect(keys, ['location:8:2026-01-01']);
      },
    );

    test(
      'each distinct unchanged Android resume remains scheduled once',
      () async {
        final keys = <String>[];
        final coordinator = LocationResumeCoordinator(
          isFixedLocation: () async => true,
          locationRevision: () => 4,
          locationReconciliationKey: (revision) async =>
              'location:$revision:2026-01-01',
          checkAutomaticLocation: () async {},
          reconcilePrayerNotifications: (key) async {
            keys.add(key);
            return true;
          },
          refreshPrayerTimesForTimeZone: () async => true,
        );

        await coordinator.onResume(isAndroid: true);
        await coordinator.onResume(isAndroid: true);

        expect(keys, ['resume:1', 'resume:2']);
      },
    );

    test(
      'revision listener and changed Android resume share one reconciliation',
      () async {
        var revision = 20;
        var reconciliations = 0;
        NotificationService.reconciliationOverride = () async {
          reconciliations++;
          return const PrayerReconciliationResult(success: true);
        };
        final coordinator = LocationResumeCoordinator(
          isFixedLocation: () async => false,
          locationRevision: () => revision,
          locationReconciliationKey: (revision) async =>
              NotificationService.locationRevisionCoalescingKey(
                revision: revision,
                localDate: DateTime(2026, 1, 1),
              ),
          checkAutomaticLocation: () async {
            revision++;
            await NotificationService.reconcilePrayerNotifications(
              coalescingKey:
                  await NotificationService.locationRevisionCoalescingKey(
                    revision: revision,
                    localDate: DateTime(2026, 1, 1),
                  ),
            );
          },
          reconcilePrayerNotifications: (key) async {
            await NotificationService.reconcilePrayerNotifications(
              coalescingKey: key,
            );
            return true;
          },
          refreshPrayerTimesForTimeZone: () async => true,
        );

        await coordinator.onResume(isAndroid: true);

        expect(reconciliations, 1);
      },
    );

    test(
      'timezone identity change is detected with an unchanged offset',
      () async {
        final keys = <String>[
          'Zone/A:3600',
          'Zone/B:3600',
          'Zone/B:3600',
          'Zone/B:3600',
        ];
        var reads = 0;
        var timezoneRefreshes = 0;
        final reconciliations = <String>[];
        final coordinator = LocationResumeCoordinator(
          isFixedLocation: () async => true,
          locationRevision: () => 4,
          locationReconciliationKey: (revision) async => 'location:$revision',
          checkAutomaticLocation: () async =>
              fail('Fixed mode must not check GPS'),
          reconcilePrayerNotifications: (key) async {
            reconciliations.add(key);
            return true;
          },
          refreshPrayerTimesForTimeZone: () async {
            timezoneRefreshes++;
            return true;
          },
          currentTimeZoneKey: () async => keys[reads++],
        );

        await coordinator.onResume(isAndroid: false);

        expect(timezoneRefreshes, 1);
        expect(reconciliations, ['location:4']);
      },
    );

    test(
      'prime baseline detects timezone change that happened while suspended',
      () async {
        final keys = <String>[
          'Zone/A:3600', // App foreground baseline.
          'Zone/B:3600', // First read after resume.
          'Zone/B:3600', // Stable through resume work.
        ];
        var reads = 0;
        var timezoneRefreshes = 0;
        final coordinator = LocationResumeCoordinator(
          isFixedLocation: () async => true,
          locationRevision: () => 4,
          locationReconciliationKey: (revision) async => 'location:$revision',
          checkAutomaticLocation: () async =>
              fail('Fixed mode must not check GPS'),
          reconcilePrayerNotifications: (_) async => true,
          refreshPrayerTimesForTimeZone: () async {
            timezoneRefreshes++;
            return true;
          },
          currentTimeZoneKey: () async => keys[reads++],
        );

        await coordinator.primeTimeZoneBaseline();
        await coordinator.onResume(isAndroid: false);

        expect(timezoneRefreshes, 1);
      },
    );

    test('timezone offset change is detected with stable identity', () async {
      final keys = <String>[
        'Zone/A:3600',
        'Zone/A:7200',
        'Zone/A:7200',
        'Zone/A:7200',
      ];
      var reads = 0;
      var timezoneRefreshes = 0;
      var reconciliations = 0;
      final coordinator = LocationResumeCoordinator(
        isFixedLocation: () async => true,
        locationRevision: () => 2,
        locationReconciliationKey: (revision) async => 'location:$revision',
        checkAutomaticLocation: () async =>
            fail('Fixed mode must not check GPS'),
        reconcilePrayerNotifications: (_) async {
          reconciliations++;
          return true;
        },
        refreshPrayerTimesForTimeZone: () async {
          timezoneRefreshes++;
          return true;
        },
        currentTimeZoneKey: () async => keys[reads++],
      );

      await coordinator.onResume(isAndroid: true);

      expect(timezoneRefreshes, 1);
      expect(reconciliations, 1);
    });

    test('unchanged timezone does not trigger timezone work', () async {
      var timezoneRefreshes = 0;
      var reconciliations = 0;
      final coordinator = LocationResumeCoordinator(
        isFixedLocation: () async => true,
        locationRevision: () => 2,
        locationReconciliationKey: (revision) async => 'location:$revision',
        checkAutomaticLocation: () async =>
            fail('Fixed mode must not check GPS'),
        reconcilePrayerNotifications: (_) async {
          reconciliations++;
          return true;
        },
        refreshPrayerTimesForTimeZone: () async {
          timezoneRefreshes++;
          return true;
        },
        currentTimeZoneKey: () async => 'Zone/A:3600',
      );

      await coordinator.onResume(isAndroid: false);

      expect(timezoneRefreshes, 0);
      expect(reconciliations, 0);
    });

    test(
      'timezone baseline advances only after refresh and reconciliation succeed',
      () async {
        var zone = 'Zone/A:3600';
        var refreshes = 0;
        var reconciliations = 0;
        var refreshSucceeds = false;
        var reconciliationSucceeds = false;
        final coordinator = LocationResumeCoordinator(
          isFixedLocation: () async => true,
          locationRevision: () => 1,
          locationReconciliationKey: (revision) async => 'location:$revision',
          checkAutomaticLocation: () async =>
              fail('Fixed mode must not check GPS'),
          currentTimeZoneKey: () async => zone,
          refreshPrayerTimesForTimeZone: () async {
            refreshes++;
            return refreshSucceeds;
          },
          reconcilePrayerNotifications: (_) async {
            reconciliations++;
            return reconciliationSucceeds;
          },
        );

        await coordinator.primeTimeZoneBaseline();
        zone = 'Zone/B:3600';
        expect(await coordinator.onResume(isAndroid: false), isFalse);
        expect(refreshes, 1);
        expect(reconciliations, 1);

        // A successful UI refresh alone must not commit the baseline.
        refreshSucceeds = true;
        await coordinator.onResume(isAndroid: false);
        expect(refreshes, 2);
        expect(reconciliations, 2);

        // Reconciliation alone cannot commit it either.
        reconciliationSucceeds = true;
        refreshSucceeds = false;
        await coordinator.onResume(isAndroid: false);
        expect(refreshes, 3);
        expect(reconciliations, 3);

        refreshSucceeds = true;
        expect(await coordinator.onResume(isAndroid: false), isTrue);
        expect(refreshes, 4);
        expect(reconciliations, 4);

        // The committed B baseline makes another unchanged iOS resume a no-op.
        await coordinator.onResume(isAndroid: false);
        expect(refreshes, 4);
        expect(reconciliations, 4);
      },
    );

    test('reconciliation failure retries on unchanged timezone', () async {
      var zone = 'Zone/A:3600';
      var refreshes = 0;
      var reconciliations = 0;
      final coordinator = LocationResumeCoordinator(
        isFixedLocation: () async => true,
        locationRevision: () => 0,
        locationReconciliationKey: (revision) async => 'location:$revision',
        checkAutomaticLocation: () async =>
            fail('Fixed mode must not check GPS'),
        currentTimeZoneKey: () async => zone,
        refreshPrayerTimesForTimeZone: () async {
          refreshes++;
          return true;
        },
        reconcilePrayerNotifications: (_) async => ++reconciliations > 1,
      );
      await coordinator.primeTimeZoneBaseline();
      zone = 'Zone/B:3600';

      expect(await coordinator.onResume(isAndroid: false), isFalse);
      expect(await coordinator.onResume(isAndroid: false), isTrue);
      expect(refreshes, 2);
      expect(reconciliations, 2);
    });

    test('UI refresh failure retries after reconciliation succeeded', () async {
      var zone = 'Zone/A:3600';
      var refreshes = 0;
      var reconciliations = 0;
      final coordinator = LocationResumeCoordinator(
        isFixedLocation: () async => true,
        locationRevision: () => 0,
        locationReconciliationKey: (revision) async => 'location:$revision',
        checkAutomaticLocation: () async =>
            fail('Fixed mode must not check GPS'),
        currentTimeZoneKey: () async => zone,
        refreshPrayerTimesForTimeZone: () async => ++refreshes > 1,
        reconcilePrayerNotifications: (_) async {
          reconciliations++;
          return true;
        },
      );
      await coordinator.primeTimeZoneBaseline();
      zone = 'Zone/B:3600';

      expect(await coordinator.onResume(isAndroid: false), isFalse);
      expect(await coordinator.onResume(isAndroid: false), isTrue);
      expect(refreshes, 2);
      expect(reconciliations, 2);
    });

    test(
      'concurrent resumes for one timezone transition share result',
      () async {
        final refreshGate = Completer<bool>();
        final refreshStarted = Completer<void>();
        var zone = 'Zone/A:3600';
        var refreshes = 0;
        var reconciliations = 0;
        late final LocationResumeCoordinator coordinator;
        coordinator = LocationResumeCoordinator(
          isFixedLocation: () async => true,
          locationRevision: () => 0,
          locationReconciliationKey: (revision) async => 'location:$revision',
          checkAutomaticLocation: () async =>
              fail('Fixed mode must not check GPS'),
          currentTimeZoneKey: () async => zone,
          refreshPrayerTimesForTimeZone: () {
            refreshes++;
            if (!refreshStarted.isCompleted) refreshStarted.complete();
            return refreshGate.future;
          },
          reconcilePrayerNotifications: (_) async {
            reconciliations++;
            return true;
          },
        );
        await coordinator.primeTimeZoneBaseline();
        zone = 'Zone/B:3600';

        final first = coordinator.onResume(isAndroid: false);
        await refreshStarted.future;
        final second = coordinator.onResume(isAndroid: false);
        refreshGate.complete(true);
        expect(await first, isTrue);
        expect(await second, isTrue);
        expect(refreshes, 1);
        expect(reconciliations, 1);
      },
    );

    test('timezone change during refresh runs one trailing pass', () async {
      final refreshGate = Completer<bool>();
      final refreshStarted = Completer<void>();
      var zone = 'Zone/A:3600';
      var refreshes = 0;
      var reconciliations = 0;
      final coordinator = LocationResumeCoordinator(
        isFixedLocation: () async => true,
        locationRevision: () => 4,
        locationReconciliationKey: (revision) async => 'location:$revision',
        checkAutomaticLocation: () async =>
            fail('Fixed mode must not check GPS'),
        currentTimeZoneKey: () async => zone,
        refreshPrayerTimesForTimeZone: () {
          refreshes++;
          if (refreshes == 1) {
            refreshStarted.complete();
            return refreshGate.future;
          }
          return Future.value(true);
        },
        reconcilePrayerNotifications: (_) async {
          reconciliations++;
          return true;
        },
      );
      await coordinator.primeTimeZoneBaseline();
      zone = 'Zone/B:3600';
      final first = coordinator.onResume(isAndroid: false);
      await refreshStarted.future;
      zone = 'Zone/C:3600';
      final concurrent = coordinator.onResume(isAndroid: false);
      refreshGate.complete(true);

      expect(await first, isTrue);
      expect(await concurrent, isTrue);
      expect(refreshes, 2);
      expect(reconciliations, 1);
    });

    test(
      'location change during reconciliation runs one latest-location pass',
      () async {
        final reconciliationGate = Completer<bool>();
        final reconciliationStarted = Completer<void>();
        var revision = 0;
        var reconciliations = 0;
        final keys = <String>[];
        final coordinator = LocationResumeCoordinator(
          isFixedLocation: () async => true,
          locationRevision: () => revision,
          locationReconciliationKey: (value) async => 'location:$value',
          checkAutomaticLocation: () async =>
              fail('Fixed mode must not check GPS'),
          currentTimeZoneKey: () async => 'Zone/A:3600',
          refreshPrayerTimesForTimeZone: () async => true,
          reconcilePrayerNotifications: (key) {
            reconciliations++;
            keys.add(key);
            if (reconciliations == 1) {
              reconciliationStarted.complete();
              return reconciliationGate.future;
            }
            return Future.value(true);
          },
        );

        final first = coordinator.onResume(isAndroid: true);
        await reconciliationStarted.future;
        revision = 1;
        final concurrent = coordinator.onResume(isAndroid: true);
        reconciliationGate.complete(true);

        expect(await first, isTrue);
        expect(await concurrent, isTrue);
        expect(reconciliations, 2);
        expect(keys.last, 'location:1');
      },
    );

    test('multiple changes during one pass coalesce to latest state', () async {
      final gate = Completer<bool>();
      final started = Completer<void>();
      var revision = 0;
      var reconciliations = 0;
      final keys = <String>[];
      final coordinator = LocationResumeCoordinator(
        isFixedLocation: () async => true,
        locationRevision: () => revision,
        locationReconciliationKey: (value) async => 'location:$value',
        checkAutomaticLocation: () async =>
            fail('Fixed mode must not check GPS'),
        currentTimeZoneKey: () async => 'Zone/A:3600',
        refreshPrayerTimesForTimeZone: () async => true,
        reconcilePrayerNotifications: (key) {
          reconciliations++;
          keys.add(key);
          if (reconciliations == 1) {
            started.complete();
            return gate.future;
          }
          return Future.value(true);
        },
      );
      final first = coordinator.onResume(isAndroid: true);
      await started.future;
      revision = 1;
      final second = coordinator.onResume(isAndroid: true);
      revision = 2;
      coordinator.markLocationReconciliationPending(2);
      final third = coordinator.onResume(isAndroid: true);
      gate.complete(true);

      expect(await first, isTrue);
      expect(await second, isTrue);
      expect(await third, isTrue);
      expect(reconciliations, 2);
      expect(keys.last, 'location:2');
    });

    test('unchanged concurrent resume does not add a trailing pass', () async {
      final gate = Completer<bool>();
      final started = Completer<void>();
      var reconciliations = 0;
      final coordinator = LocationResumeCoordinator(
        isFixedLocation: () async => true,
        locationRevision: () => 0,
        locationReconciliationKey: (revision) async => 'location:$revision',
        checkAutomaticLocation: () async =>
            fail('Fixed mode must not check GPS'),
        currentTimeZoneKey: () async => 'Zone/A:3600',
        refreshPrayerTimesForTimeZone: () async => true,
        reconcilePrayerNotifications: (_) {
          reconciliations++;
          started.complete();
          return gate.future;
        },
      );
      final first = coordinator.onResume(isAndroid: true);
      await started.future;
      final concurrent = coordinator.onResume(isAndroid: true);
      gate.complete(true);

      expect(await first, isTrue);
      expect(await concurrent, isTrue);
      expect(reconciliations, 1);
    });

    test('failed unchanged pass waits for a later explicit resume', () async {
      var zone = 'Zone/A:3600';
      var refreshes = 0;
      final coordinator = LocationResumeCoordinator(
        isFixedLocation: () async => true,
        locationRevision: () => 0,
        locationReconciliationKey: (revision) async => 'location:$revision',
        checkAutomaticLocation: () async =>
            fail('Fixed mode must not check GPS'),
        currentTimeZoneKey: () async => zone,
        refreshPrayerTimesForTimeZone: () async => ++refreshes > 1,
        reconcilePrayerNotifications: (_) async => true,
      );
      await coordinator.primeTimeZoneBaseline();
      zone = 'Zone/B:3600';

      expect(await coordinator.onResume(isAndroid: false), isFalse);
      expect(refreshes, 1);
      expect(await coordinator.onResume(isAndroid: false), isTrue);
      expect(refreshes, 2);
    });

    test(
      'newer timezone during the trailing pass queues one more pass',
      () async {
        var zone = 'Zone/A:3600';
        var refreshes = 0;
        var reconciliations = 0;
        final coordinator = LocationResumeCoordinator(
          isFixedLocation: () async => true,
          locationRevision: () => 0,
          locationReconciliationKey: (revision) async => 'location:$revision',
          checkAutomaticLocation: () async =>
              fail('Fixed mode must not check GPS'),
          currentTimeZoneKey: () async => zone,
          refreshPrayerTimesForTimeZone: () async {
            refreshes++;
            if (refreshes == 1) zone = 'Zone/C:3600';
            if (refreshes == 2) zone = 'Zone/D:3600';
            return true;
          },
          reconcilePrayerNotifications: (_) async {
            reconciliations++;
            return true;
          },
        );
        await coordinator.primeTimeZoneBaseline();
        zone = 'Zone/B:3600';

        expect(await coordinator.onResume(isAndroid: false), isTrue);
        expect(refreshes, 3);
        expect(reconciliations, 1);
      },
    );

    test(
      'location change on the third pass remains pending for a later resume',
      () async {
        var revision = 0;
        var reconciliations = 0;
        late final LocationResumeCoordinator coordinator;
        coordinator = LocationResumeCoordinator(
          isFixedLocation: () async => true,
          locationRevision: () => revision,
          locationReconciliationKey: (value) async => 'location:$value',
          checkAutomaticLocation: () async =>
              fail('Fixed mode must not check GPS'),
          currentTimeZoneKey: () async => 'Zone/A:3600',
          refreshPrayerTimesForTimeZone: () async => true,
          reconcilePrayerNotifications: (_) async {
            reconciliations++;
            if (reconciliations <= 3) {
              revision++;
              coordinator.markLocationReconciliationPending(revision);
            }
            return true;
          },
        );
        coordinator.markLocationReconciliationPending(0);

        expect(await coordinator.onResume(isAndroid: false), isFalse);
        expect(reconciliations, 3);

        expect(await coordinator.onResume(isAndroid: false), isTrue);
        expect(reconciliations, 4);
      },
    );

    test(
      'timezone change on the third pass remains pending for a later resume',
      () async {
        var zone = 'Zone/A:3600';
        var refreshes = 0;
        var reconciliations = 0;
        final coordinator = LocationResumeCoordinator(
          isFixedLocation: () async => true,
          locationRevision: () => 0,
          locationReconciliationKey: (revision) async => 'location:$revision',
          checkAutomaticLocation: () async =>
              fail('Fixed mode must not check GPS'),
          currentTimeZoneKey: () async => zone,
          refreshPrayerTimesForTimeZone: () async {
            refreshes++;
            if (refreshes <= 3) zone = 'Zone/${refreshes + 1}:3600';
            return true;
          },
          reconcilePrayerNotifications: (_) async {
            reconciliations++;
            return true;
          },
        );
        await coordinator.primeTimeZoneBaseline();
        zone = 'Zone/B:3600';

        expect(await coordinator.onResume(isAndroid: false), isFalse);
        expect(refreshes, 3);

        expect(await coordinator.onResume(isAndroid: false), isTrue);
        expect(refreshes, 4);
        expect(reconciliations, 1);
      },
    );

    test(
      'failed pass preserves newer location and timezone state for a follow-up',
      () async {
        var revision = 0;
        var zone = 'Zone/A:3600';
        var reconciliations = 0;
        final keys = <String>[];
        late final LocationResumeCoordinator coordinator;
        coordinator = LocationResumeCoordinator(
          isFixedLocation: () async => true,
          locationRevision: () => revision,
          locationReconciliationKey: (value) async => 'location:$value:$zone',
          checkAutomaticLocation: () async =>
              fail('Fixed mode must not check GPS'),
          currentTimeZoneKey: () async => zone,
          refreshPrayerTimesForTimeZone: () async => true,
          reconcilePrayerNotifications: (key) async {
            keys.add(key);
            reconciliations++;
            if (reconciliations == 1) {
              revision = 1;
              zone = 'Zone/B:3600';
              coordinator.markLocationReconciliationPending(revision);
              return false;
            }
            return true;
          },
        );
        await coordinator.primeTimeZoneBaseline();
        coordinator.markLocationReconciliationPending(0);

        expect(await coordinator.onResume(isAndroid: false), isTrue);
        expect(reconciliations, 2);
        expect(keys.last, 'location:1:Zone/B:3600');
      },
    );

    test('resume at drain completion shares the active drain future', () async {
      var reconciliations = 0;
      Future<bool>? boundaryResume;
      final boundaryRequested = Completer<void>();
      late final LocationResumeCoordinator coordinator;
      coordinator = LocationResumeCoordinator(
        isFixedLocation: () async => true,
        locationRevision: () => 0,
        locationReconciliationKey: (revision) async => 'location:$revision',
        checkAutomaticLocation: () async =>
            fail('Fixed mode must not check GPS'),
        currentTimeZoneKey: () async => 'Zone/A:3600',
        refreshPrayerTimesForTimeZone: () async => true,
        reconcilePrayerNotifications: (_) async {
          reconciliations++;
          boundaryResume = coordinator.onResume(isAndroid: true);
          boundaryRequested.complete();
          return true;
        },
      );

      final activeDrain = coordinator.onResume(isAndroid: true);
      await boundaryRequested.future;
      expect(identical(boundaryResume, activeDrain), isTrue);
      expect(await activeDrain, isTrue);
      expect(await boundaryResume!, isTrue);
      expect(reconciliations, 1);
      expect(coordinator.isResumeInFlight, isFalse);
    });

    test('resume during final state sampling retries a failed pass', () async {
      final reconciliationStarted = Completer<void>();
      final releaseReconciliation = Completer<bool>();
      final stateReadStarted = Completer<void>();
      final releaseStateRead = Completer<String>();
      var timeZoneReads = 0;
      var reconciliations = 0;
      final coordinator = LocationResumeCoordinator(
        isFixedLocation: () async => true,
        locationRevision: () => 0,
        locationReconciliationKey: (revision) async => 'location:$revision',
        checkAutomaticLocation: () async =>
            fail('Fixed mode must not check GPS'),
        currentTimeZoneKey: () {
          timeZoneReads++;
          if (timeZoneReads == 4) {
            stateReadStarted.complete();
            return releaseStateRead.future;
          }
          return Future<String>.value('Zone/A:3600');
        },
        refreshPrayerTimesForTimeZone: () async => true,
        reconcilePrayerNotifications: (_) {
          reconciliations++;
          if (reconciliations == 1) {
            reconciliationStarted.complete();
            return releaseReconciliation.future;
          }
          return Future<bool>.value(true);
        },
      );
      coordinator.markLocationReconciliationPending(0);

      final firstResume = coordinator.onResume(isAndroid: false);
      await reconciliationStarted.future;
      final duringReconciliation = coordinator.onResume(isAndroid: false);
      releaseReconciliation.complete(false);
      await stateReadStarted.future;

      final duringStateRead = coordinator.onResume(isAndroid: false);
      releaseStateRead.complete('Zone/A:3600');

      expect(await firstResume, isTrue);
      expect(await duringReconciliation, isTrue);
      expect(await duringStateRead, isTrue);
      expect(reconciliations, 2);
      expect(coordinator.isResumeInFlight, isFalse);
    });

    test(
      'resume during final sampling at pass limit queues one bounded drain',
      () async {
        final thirdPassStarted = Completer<void>();
        final stateReadStarted = Completer<void>();
        final releaseStateRead = Completer<String>();
        final queuedPassStarted = Completer<void>();
        var timeZoneReads = 0;
        var revision = 0;
        var reconciliations = 0;
        Future<bool>? resumeDuringThirdPass;
        late final LocationResumeCoordinator coordinator;
        coordinator = LocationResumeCoordinator(
          isFixedLocation: () async => true,
          locationRevision: () => revision,
          locationReconciliationKey: (value) async => 'location:$value',
          checkAutomaticLocation: () async =>
              fail('Fixed mode must not check GPS'),
          currentTimeZoneKey: () {
            timeZoneReads++;
            if (timeZoneReads == 10) {
              stateReadStarted.complete();
              return releaseStateRead.future;
            }
            return Future<String>.value('Zone/A:3600');
          },
          refreshPrayerTimesForTimeZone: () async => true,
          reconcilePrayerNotifications: (_) async {
            reconciliations++;
            if (reconciliations == 3) {
              thirdPassStarted.complete();
              resumeDuringThirdPass = coordinator.onResume(isAndroid: false);
            }
            if (reconciliations <= 3) {
              revision++;
              coordinator.markLocationReconciliationPending(revision);
              return reconciliations < 3;
            }
            queuedPassStarted.complete();
            return true;
          },
        );
        coordinator.markLocationReconciliationPending(0);

        final firstDrain = coordinator.onResume(isAndroid: false);
        await thirdPassStarted.future;
        await stateReadStarted.future;
        final resumeDuringRead = coordinator.onResume(isAndroid: false);
        releaseStateRead.complete('Zone/A:3600');

        expect(await firstDrain, isFalse);
        expect(await resumeDuringThirdPass!, isFalse);
        expect(await resumeDuringRead, isFalse);
        await queuedPassStarted.future;
        final waitForQueuedDrain = coordinator.onResume(isAndroid: false);
        expect(await waitForQueuedDrain, isTrue);
        expect(reconciliations, 4);
        expect(coordinator.isResumeInFlight, isFalse);
      },
    );

    test(
      'successful third pass reports incomplete until one bounded follow-up runs',
      () async {
        final stateReadStarted = Completer<void>();
        final releaseStateRead = Completer<String>();
        final queuedPassStarted = Completer<void>();
        final releaseQueuedPass = Completer<void>();
        var timeZoneReads = 0;
        var revision = 0;
        var reconciliations = 0;
        Future<bool>? concurrentResume;
        late final LocationResumeCoordinator coordinator;
        coordinator = LocationResumeCoordinator(
          isFixedLocation: () async => true,
          locationRevision: () => revision,
          locationReconciliationKey: (value) async => 'location:$value',
          checkAutomaticLocation: () async =>
              fail('Fixed mode must not check GPS'),
          currentTimeZoneKey: () {
            timeZoneReads++;
            if (timeZoneReads == 10) {
              stateReadStarted.complete();
              return releaseStateRead.future;
            }
            return Future<String>.value('Zone/A:3600');
          },
          refreshPrayerTimesForTimeZone: () async => true,
          reconcilePrayerNotifications: (_) async {
            reconciliations++;
            if (reconciliations == 3) {
              concurrentResume = coordinator.onResume(isAndroid: true);
            }
            if (reconciliations <= 2 || reconciliations == 5) {
              revision++;
              coordinator.markLocationReconciliationPending(revision);
              return true;
            }
            if (reconciliations == 4) {
              queuedPassStarted.complete();
              await releaseQueuedPass.future;
              revision++;
              coordinator.markLocationReconciliationPending(revision);
            }
            return true;
          },
        );
        coordinator.markLocationReconciliationPending(0);

        final currentDrain = coordinator.onResume(isAndroid: true);
        await stateReadStarted.future;
        final repeatedResumeOne = coordinator.onResume(isAndroid: true);
        final repeatedResumeTwo = coordinator.onResume(isAndroid: true);
        releaseStateRead.complete('Zone/A:3600');

        await queuedPassStarted.future;
        // The current drain is incomplete while the queued drain is still
        // blocked in its first pass.
        expect(await currentDrain, isFalse);
        expect(await concurrentResume!, isFalse);
        expect(await repeatedResumeOne, isFalse);
        expect(await repeatedResumeTwo, isFalse);
        expect(coordinator.isResumeInFlight, isTrue);

        // Join the queued drain without creating another one, then release it.
        final queuedDrain = coordinator.onResume(isAndroid: true);
        releaseQueuedPass.complete();
        expect(await queuedDrain, isTrue);
        expect(reconciliations, 6); // 3 original + 3 queued passes.
        expect(coordinator.isResumeInFlight, isFalse);
      },
    );

    test(
      'teardown-queued follow-up makes the shared Future incomplete',
      () async {
        final teardownStarted = Completer<void>();
        final releaseTeardown = Completer<void>();
        final followupStarted = Completer<void>();
        final releaseFollowup = Completer<bool>();
        var reconciliations = 0;
        final coordinator = LocationResumeCoordinator(
          isFixedLocation: () async => true,
          locationRevision: () => 0,
          locationReconciliationKey: (revision) async => 'location:$revision',
          checkAutomaticLocation: () async =>
              fail('Fixed mode must not check GPS'),
          currentTimeZoneKey: () async => 'Zone/A:3600',
          refreshPrayerTimesForTimeZone: () async => true,
          reconcilePrayerNotifications: (_) {
            reconciliations++;
            if (reconciliations == 2) {
              followupStarted.complete();
              return releaseFollowup.future;
            }
            return Future<bool>.value(true);
          },
          beforeDrainTeardownForTesting: () async {
            if (reconciliations == 1) {
              teardownStarted.complete();
              await releaseTeardown.future;
            }
          },
        );

        final currentDrain = coordinator.onResume(isAndroid: true);
        await teardownStarted.future;
        final concurrentOne = coordinator.onResume(isAndroid: true);
        final concurrentTwo = coordinator.onResume(isAndroid: true);
        releaseTeardown.complete();

        await followupStarted.future;
        expect(await currentDrain, isFalse);
        expect(await concurrentOne, isFalse);
        expect(await concurrentTwo, isFalse);
        expect(coordinator.isResumeInFlight, isTrue);

        final followupDrain = coordinator.onResume(isAndroid: true);
        releaseFollowup.complete(true);
        expect(await followupDrain, isTrue);
        expect(reconciliations, 2);
        expect(coordinator.isResumeInFlight, isFalse);
      },
    );

    test(
      'drain exception is preserved and clears the in-flight Future',
      () async {
        final expectedError = StateError('coordinator state read failed');
        var shouldThrow = true;
        final coordinator = LocationResumeCoordinator(
          isFixedLocation: () async => true,
          locationRevision: () {
            if (shouldThrow) throw expectedError;
            return 0;
          },
          locationReconciliationKey: (revision) async => 'location:$revision',
          checkAutomaticLocation: () async =>
              fail('Fixed mode must not check GPS'),
          currentTimeZoneKey: () async => 'Zone/A:3600',
          refreshPrayerTimesForTimeZone: () async => true,
          reconcilePrayerNotifications: (_) async => true,
        );

        await expectLater(
          coordinator.onResume(isAndroid: false),
          throwsA(same(expectedError)),
        );
        expect(coordinator.isResumeInFlight, isFalse);

        shouldThrow = false;
        expect(await coordinator.onResume(isAndroid: false), isTrue);
        expect(coordinator.isResumeInFlight, isFalse);
      },
    );

    test(
      'failed direct location reconciliation remains pending for resume',
      () async {
        var revision = 7;
        var directCalls = 0;
        var resumeCalls = 0;
        final coordinator = LocationResumeCoordinator(
          isFixedLocation: () async => true,
          locationRevision: () => revision,
          locationReconciliationKey: (value) async => 'location:$value',
          checkAutomaticLocation: () async =>
              fail('Fixed mode must not check GPS'),
          currentTimeZoneKey: () async => 'Zone/A:3600',
          refreshPrayerTimesForTimeZone: () async => true,
          reconcilePrayerNotifications: (_) async {
            resumeCalls++;
            return true;
          },
        );

        final directSucceeded = await coordinator.reconcileLocationRevision(
          revision,
          () async {
            directCalls++;
            return NotificationService.isPrayerReconciliationComplete(
              const PrayerReconciliationResult(
                success: true,
                cancellationFailures: [123],
              ),
            );
          },
        );
        expect(directSucceeded, isFalse);

        expect(await coordinator.onResume(isAndroid: false), isTrue);
        expect(directCalls, 1);
        expect(resumeCalls, 1);
        revision = 8;
        coordinator.markLocationReconciliationPending(revision);
        expect(
          await coordinator.reconcileLocationRevision(revision, () async {
            directCalls++;
            return NotificationService.isPrayerReconciliationComplete(
              const PrayerReconciliationResult(success: true),
            );
          }),
          isTrue,
        );
      },
    );

    test(
      'pending notification failure retries on unchanged iOS resume',
      () async {
        var pending = true;
        var reconciliations = 0;
        final coordinator = LocationResumeCoordinator(
          isFixedLocation: () async => true,
          locationRevision: () => 3,
          locationReconciliationKey: (revision) async => 'location:$revision',
          checkAutomaticLocation: () async =>
              fail('Fixed mode must not check GPS'),
          currentTimeZoneKey: () async => 'Zone/A:3600',
          refreshPrayerTimesForTimeZone: () async => true,
          hasPendingPrayerReconciliation: () => pending,
          reconcilePrayerNotifications: (_) async {
            reconciliations++;
            pending = false;
            return true;
          },
        );
        await coordinator.primeTimeZoneBaseline();

        expect(await coordinator.onResume(isAndroid: false), isTrue);
        expect(reconciliations, 1);
        expect(pending, isFalse);
      },
    );

    test(
      'timezone change during refresh remains pending for the latest zone',
      () async {
        var zone = 'Zone/A:3600';
        var refreshes = 0;
        var reconciliations = 0;
        final coordinator = LocationResumeCoordinator(
          isFixedLocation: () async => true,
          locationRevision: () => 1,
          locationReconciliationKey: (revision) async =>
              'location:$revision:$zone',
          checkAutomaticLocation: () async =>
              fail('Fixed mode must not check GPS'),
          currentTimeZoneKey: () async => zone,
          refreshPrayerTimesForTimeZone: () async {
            refreshes++;
            if (refreshes == 1) zone = 'Zone/C:3600';
            return true;
          },
          reconcilePrayerNotifications: (_) async {
            reconciliations++;
            return true;
          },
        );

        await coordinator.primeTimeZoneBaseline();
        zone = 'Zone/B:3600';
        expect(await coordinator.onResume(isAndroid: false), isTrue);
        expect(refreshes, 2);
        expect(reconciliations, 1);
      },
    );

    test('Android and iOS share the timezone-change decision path', () async {
      for (final isAndroid in [false, true]) {
        final keys = <String>[
          'Zone/A:3600',
          'Zone/B:3600',
          'Zone/B:3600',
          'Zone/B:3600',
        ];
        var reads = 0;
        var timezoneRefreshes = 0;
        final reconciliations = <String>[];
        final coordinator = LocationResumeCoordinator(
          isFixedLocation: () async => true,
          locationRevision: () => 8,
          locationReconciliationKey: (revision) async => 'location:$revision',
          checkAutomaticLocation: () async =>
              fail('Fixed mode must not check GPS'),
          reconcilePrayerNotifications: (key) async {
            reconciliations.add(key);
            return true;
          },
          refreshPrayerTimesForTimeZone: () async {
            timezoneRefreshes++;
            return true;
          },
          currentTimeZoneKey: () async => keys[reads++],
        );

        await coordinator.onResume(isAndroid: isAndroid);

        expect(timezoneRefreshes, 1);
        expect(reconciliations, ['location:8']);
      }
    });

    test(
      'automatic timezone resume reuses a fresh saved location without GPS',
      () async {
        SharedPreferences.setMockInitialValues({
          'saved_location_snapshot_v1': SavedLocationSnapshot(
            latitude: 40.7128,
            longitude: -74.006,
            city: 'New York',
            source: 'gps',
            mode: 'automatic',
            checkedAtMillis: DateTime.now().millisecondsSinceEpoch,
          ).encode(),
        });
        PrayerTimesService.resetLocationStateForTesting();
        DeviceTimeZoneService.resetForTesting();
        var zone = const NativeTimeZoneInfo(
          identifier: 'Zone/A',
          offsetSeconds: 3600,
        );
        DeviceTimeZoneService.nativeInfoOverride = () async => zone;
        var gpsAcquisitions = 0;
        PrayerTimesService.currentLocationOverride = () async {
          gpsAcquisitions++;
          return null;
        };
        var reconciliations = 0;
        NotificationService.reconciliationOverride = () async {
          reconciliations++;
          return const PrayerReconciliationResult(success: true);
        };
        final coordinator = LocationResumeCoordinator(
          isFixedLocation: PrayerTimesService.isManualLocation,
          locationRevision: () => PrayerTimesService.locationRevision.value,
          locationReconciliationKey: (revision) =>
              NotificationService.locationRevisionCoalescingKey(
                revision: revision,
                localDate: DateTime(2026, 12, 7),
              ),
          checkAutomaticLocation: () async {
            await PrayerTimesService.checkAndUpdateLocation();
          },
          reconcilePrayerNotifications: (key) async {
            final result =
                await NotificationService.reconcilePrayerNotifications(
                  coalescingKey: key,
                );
            return result.success &&
                result.scheduleFailures.isEmpty &&
                result.cancellationFailures.isEmpty;
          },
          refreshPrayerTimesForTimeZone:
              PrayerTimesService.notifyTimeZoneChanged,
          currentTimeZoneKey: () async =>
              (await DeviceTimeZoneService.current()).keySegment,
        );

        await coordinator.onResume(isAndroid: false);
        zone = const NativeTimeZoneInfo(
          identifier: 'Zone/A',
          offsetSeconds: 7200,
        );
        await coordinator.onResume(isAndroid: false);

        expect(gpsAcquisitions, 0);
        expect(PrayerTimesService.timeZoneRevision.value, 1);
        expect(reconciliations, 1);
      },
    );
  });
}
