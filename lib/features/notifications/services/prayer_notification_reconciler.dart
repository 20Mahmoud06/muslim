import 'dart:async';

import 'package:awesome_notifications/awesome_notifications.dart';
import 'package:flutter/foundation.dart';
import 'package:prayer_reconciliation_lock/prayer_reconciliation_lock.dart';

import '../../prayer_times/models/prayer_occurrence.dart';
import '../../prayer_times/models/prayer_times_model.dart';
import '../../prayer_times/prayer_schedule_planner.dart';
import '../../prayer_times/prayer_times_calculator.dart';
import 'prayer_notification_id.dart';
import 'prayer_notification_scheduler.dart';

enum PrayerNotificationPlatform { android, ios, unsupported }

PrayerNotificationPlatform prayerNotificationPlatformFor(
  TargetPlatform platform,
) {
  return switch (platform) {
    TargetPlatform.android => PrayerNotificationPlatform.android,
    TargetPlatform.iOS => PrayerNotificationPlatform.ios,
    _ => PrayerNotificationPlatform.unsupported,
  };
}

class PrayerNotificationSettings {
  const PrayerNotificationSettings({
    required this.latitude,
    required this.longitude,
    required this.globalEnabled,
    required this.individualEnabled,
    required this.now,
    this.horizonDays = PrayerSchedulePlanner.defaultHorizonDays,
  });

  final double? latitude;
  final double? longitude;
  final bool globalEnabled;
  final Map<String, bool> individualEnabled;
  final DateTime now;
  final int horizonDays;

  Set<PrayerIdentity> get enabledPrayers {
    if (!globalEnabled) return const {};
    return {
      for (final prayer in PrayerIdentity.values)
        if (individualEnabled[prayer.stableKey] ?? true) prayer,
    };
  }

  bool get hasValidCoordinates {
    final lat = latitude;
    final lon = longitude;
    return lat != null &&
        lon != null &&
        lat.isFinite &&
        lon.isFinite &&
        lat >= -90 &&
        lat <= 90 &&
        lon >= -180 &&
        lon <= 180;
  }

  String fingerprint(PrayerNotificationPlatform platform) {
    final lat = latitude!.toStringAsPrecision(15);
    final lon = longitude!.toStringAsPrecision(15);
    final date =
        '${now.year.toString().padLeft(4, '0')}-'
        '${now.month.toString().padLeft(2, '0')}-'
        '${now.day.toString().padLeft(2, '0')}';
    final prayerBits = PrayerIdentity.values
        .map(
          (prayer) => individualEnabled[prayer.stableKey] ?? true ? '1' : '0',
        )
        .join();
    return '${platform.name}|$date|$lat|$lon|'
        '${globalEnabled ? 1 : 0}|$prayerBits|$horizonDays';
  }
}

class PrayerScheduledEntry {
  const PrayerScheduledEntry({
    required this.id,
    this.prayerKey,
    this.title,
    this.year,
    this.month,
    this.day,
    this.hour,
    this.minute,
    this.second,
    this.timeZone,
    this.repeats = false,
  });

  final int id;
  final String? prayerKey;
  final String? title;
  final int? year;
  final int? month;
  final int? day;
  final int? hour;
  final int? minute;
  final int? second;
  final String? timeZone;
  final bool repeats;

  bool matchesOccurrence(PrayerOccurrence occurrence) {
    final time = occurrence.localTime;
    return id == PrayerNotificationId.forOccurrence(occurrence) &&
        prayerKey == occurrence.prayer.stableKey &&
        title == PrayerNotificationScheduler.titleFor(occurrence.prayer) &&
        year == time.year &&
        month == time.month &&
        day == time.day &&
        hour == time.hour &&
        minute == time.minute &&
        second == time.second &&
        timeZone == AwesomeNotifications.localTimeZoneIdentifier &&
        !repeats;
  }

  bool matchesRepeatingPrayer(PrayerIdentity prayer, DateTime time) {
    return id == _legacyPrayerId(prayer) &&
        title == PrayerNotificationScheduler.titleFor(prayer) &&
        hour == time.hour &&
        minute == time.minute &&
        second == 0 &&
        timeZone == AwesomeNotifications.localTimeZoneIdentifier &&
        repeats;
  }
}

class PrayerReconciliationResult {
  const PrayerReconciliationResult({
    required this.success,
    this.message,
    this.scheduleFailures = const [],
    this.cancellationFailures = const [],
  });

  final bool success;
  final String? message;
  final List<PrayerNotificationFailure> scheduleFailures;
  final List<int> cancellationFailures;
}

typedef PrayerSettingsLoader = Future<PrayerNotificationSettings?> Function();
typedef PrayerScheduleLister = Future<List<PrayerScheduledEntry>> Function();
typedef PrayerLegacyScheduler =
    Future<bool> Function(PrayerIdentity prayer, DateTime time);
typedef PrayerScheduleCanceller = Future<void> Function(int id);
typedef PrayerFingerprintReader = Future<String?> Function();
typedef PrayerFingerprintWriter = Future<void> Function(String value);
typedef PrayerPendingStateWriter =
    Future<void> Function(String stage, String targetFingerprint);
typedef PrayerPendingStateClearer = Future<void> Function();

/// Serializes prayer-only notification reconciliation and preserves the
/// repeating Android alarms until every desired replacement has been verified.
class PrayerNotificationReconciler {
  static const int androidScheduledNotificationLimit = 500;
  static const String missingLocationMessage =
      'A valid saved location is required; existing schedules kept.';

  PrayerNotificationReconciler({
    required this.platform,
    required this.loadSettings,
    required this.listScheduled,
    required this.scheduleDateSpecific,
    required this.scheduleRepeating,
    required this.cancelSchedule,
    required this.readFingerprint,
    required this.writeFingerprint,
    required this.writePendingState,
    required this.clearPendingState,
    required PrayerReconciliationLock reconciliationLock,
    PrayerSchedulePlanner planner = const PrayerSchedulePlanner(),
  }) : _planner = planner,
       _reconciliationLock = reconciliationLock;

  final PrayerNotificationPlatform platform;
  final PrayerSettingsLoader loadSettings;
  final PrayerScheduleLister listScheduled;
  final Future<PrayerNotificationScheduleResult> Function(
    Iterable<PrayerOccurrence> occurrences,
  )
  scheduleDateSpecific;
  final PrayerLegacyScheduler scheduleRepeating;
  final PrayerScheduleCanceller cancelSchedule;
  final PrayerFingerprintReader readFingerprint;
  final PrayerFingerprintWriter writeFingerprint;
  final PrayerPendingStateWriter writePendingState;
  final PrayerPendingStateClearer clearPendingState;
  final PrayerSchedulePlanner _planner;
  final PrayerReconciliationLock _reconciliationLock;

  Future<void> _tail = Future<void>.value();

  Future<PrayerReconciliationResult> reconcile() {
    final completer = Completer<PrayerReconciliationResult>();
    final previous = _tail;
    _tail = completer.future.then<void>((_) {});
    unawaited(() async {
      await previous;
      try {
        completer.complete(await _reconciliationLock.protect(_reconcile));
      } catch (error) {
        completer.complete(
          PrayerReconciliationResult(
            success: false,
            message: 'Prayer notification reconciliation failed: $error',
          ),
        );
      }
    }());
    return completer.future;
  }

  Future<PrayerReconciliationResult> _reconcile() async {
    if (platform == PrayerNotificationPlatform.unsupported) {
      return const PrayerReconciliationResult(
        success: false,
        message: 'Prayer notifications are supported only on Android and iOS.',
      );
    }

    final settings = await loadSettings();
    if (settings == null) {
      return const PrayerReconciliationResult(
        success: false,
        message: missingLocationMessage,
      );
    }
    if (settings.now.isUtc || settings.horizonDays <= 0) {
      return const PrayerReconciliationResult(
        success: false,
        message: 'Invalid local schedule date or planning horizon.',
      );
    }

    final enabled = settings.enabledPrayers;
    if (enabled.isEmpty && !settings.hasValidCoordinates) {
      return _cancelPrayerSchedulesWithoutLocation();
    }
    if (!settings.hasValidCoordinates) {
      return const PrayerReconciliationResult(
        success: false,
        message: missingLocationMessage,
      );
    }

    final records = await listScheduled();
    final fingerprint = settings.fingerprint(platform);
    final previousFingerprint = await readFingerprint();
    final legacyIds = _legacyIds.toSet();
    if (platform == PrayerNotificationPlatform.android) {
      return _reconcileAndroid(
        settings,
        enabled,
        fingerprint,
        previousFingerprint,
        records,
        legacyIds,
      );
    }

    return _reconcileIos(
      settings,
      enabled,
      fingerprint,
      previousFingerprint,
      records,
      legacyIds,
    );
  }

  Future<PrayerReconciliationResult> _reconcileAndroid(
    PrayerNotificationSettings settings,
    Set<PrayerIdentity> enabled,
    String fingerprint,
    String? previousFingerprint,
    List<PrayerScheduledEntry> records,
    Set<int> legacyIds,
  ) async {
    final now = settings.now;
    final startDate = DateTime(now.year, now.month, now.day);
    final occurrences = _planner.plan(
      latitude: settings.latitude!,
      longitude: settings.longitude!,
      startLocalDate: startDate,
      evaluationTime: now,
      enabledPrayers: enabled,
    );
    final desiredById = {
      for (final occurrence in occurrences)
        PrayerNotificationId.forOccurrence(occurrence): occurrence,
    };

    final additionalScheduleCount = desiredById.keys
        .where((id) => !records.any((entry) => entry.id == id))
        .length;
    if (records.length + additionalScheduleCount >
        androidScheduledNotificationLimit) {
      return const PrayerReconciliationResult(
        success: false,
        message:
            'Android scheduled-notification capacity would be exceeded; existing schedules kept.',
      );
    }

    final needsRepair = <PrayerOccurrence>[];
    for (final occurrence in occurrences) {
      final id = PrayerNotificationId.forOccurrence(occurrence);
      if (!records.any((entry) => entry.matchesOccurrence(occurrence))) {
        needsRepair.add(occurrence);
      }
      assert(desiredById.containsKey(id));
    }

    var pendingStateWritten = false;
    if (needsRepair.isNotEmpty) {
      await writePendingState('replacing', fingerprint);
      pendingStateWritten = true;
      final result = await scheduleDateSpecific(needsRepair);
      if (!result.isSuccess) {
        return PrayerReconciliationResult(
          success: false,
          message: 'Some date-specific prayer schedules were not created.',
          scheduleFailures: result.failures,
        );
      }
    }

    final afterScheduling = await listScheduled();
    final missing = occurrences.where(
      (occurrence) =>
          !afterScheduling.any((entry) => entry.matchesOccurrence(occurrence)),
    );
    if (missing.isNotEmpty) {
      return const PrayerReconciliationResult(
        success: false,
        message:
            'Scheduled prayer list did not contain every requested occurrence; legacy alarms kept.',
      );
    }

    final desiredIds = desiredById.keys.toSet();
    final obsoleteIds = <int>{
      for (final entry in afterScheduling)
        if ((PrayerNotificationId.isPrayerNotificationId(entry.id) &&
                !desiredIds.contains(entry.id)) ||
            legacyIds.contains(entry.id))
          entry.id,
    };
    if (obsoleteIds.isNotEmpty) {
      await writePendingState('cleanup_pending', fingerprint);
      pendingStateWritten = true;
    }
    final cancellationFailures = await _cancelAndVerify(obsoleteIds);
    if (cancellationFailures.isNotEmpty) {
      return PrayerReconciliationResult(
        success: false,
        message: 'Some legacy or stale prayer schedules remain.',
        cancellationFailures: cancellationFailures,
      );
    }

    final finalRecords = await listScheduled();
    if (finalRecords.any(
      (entry) =>
          legacyIds.contains(entry.id) ||
          (PrayerNotificationId.isPrayerNotificationId(entry.id) &&
              !desiredIds.contains(entry.id)),
    )) {
      return const PrayerReconciliationResult(
        success: false,
        message: 'Prayer schedule cleanup verification failed.',
      );
    }
    for (final occurrence in occurrences) {
      if (!finalRecords.any((entry) => entry.matchesOccurrence(occurrence))) {
        return const PrayerReconciliationResult(
          success: false,
          message: 'A desired prayer occurrence disappeared during cleanup.',
        );
      }
    }

    if (previousFingerprint != fingerprint) {
      await writeFingerprint(fingerprint);
    }
    // Reconciliation always inspects actual schedules, so this also safely
    // clears a journal left by a process interrupted during an earlier pass.
    if (pendingStateWritten || obsoleteIds.isEmpty) {
      await clearPendingState();
    }
    return const PrayerReconciliationResult(success: true);
  }

  Future<PrayerReconciliationResult>
  _cancelPrayerSchedulesWithoutLocation() async {
    final records = await listScheduled();
    final ownedIds = <int>{
      for (final entry in records)
        if (_legacyIds.contains(entry.id) ||
            PrayerNotificationId.isPrayerNotificationId(entry.id))
          entry.id,
    };
    if (ownedIds.isNotEmpty) {
      await writePendingState('cleanup_pending', 'disabled_without_location');
    }
    final failures = await _cancelAndVerify(ownedIds);
    if (failures.isNotEmpty) {
      return PrayerReconciliationResult(
        success: false,
        message: 'Some disabled prayer schedules could not be removed.',
        cancellationFailures: failures,
      );
    }
    await clearPendingState();
    return const PrayerReconciliationResult(success: true);
  }

  Future<PrayerReconciliationResult> _reconcileIos(
    PrayerNotificationSettings settings,
    Set<PrayerIdentity> enabled,
    String fingerprint,
    String? previousFingerprint,
    List<PrayerScheduledEntry> records,
    Set<int> legacyIds,
  ) async {
    final now = settings.now;
    final times = PrayerTimesCalculator.calculate(
      latitude: settings.latitude!,
      longitude: settings.longitude!,
      localDate: DateTime(now.year, now.month, now.day),
      evaluationTime: now,
    );

    for (final prayer in PrayerIdentity.values) {
      final time = _timeFor(prayer, times);
      final id = _legacyPrayerId(prayer);
      if (enabled.contains(prayer) &&
          !records.any((entry) => entry.matchesRepeatingPrayer(prayer, time))) {
        try {
          final created = await scheduleRepeating(prayer, time);
          if (!created) {
            return PrayerReconciliationResult(
              success: false,
              message:
                  'Could not refresh the existing iOS repeating prayer schedule for ${prayer.stableKey}.',
            );
          }
        } catch (error) {
          return PrayerReconciliationResult(
            success: false,
            message:
                'Could not refresh the existing iOS repeating prayer schedule: $error',
          );
        }
      }
      if (enabled.contains(prayer)) assert(legacyIds.contains(id));
    }

    final afterScheduling = await listScheduled();
    for (final prayer in enabled) {
      if (!afterScheduling.any(
        (entry) =>
            entry.matchesRepeatingPrayer(prayer, _timeFor(prayer, times)),
      )) {
        return const PrayerReconciliationResult(
          success: false,
          message: 'iOS repeating prayer schedule verification failed.',
        );
      }
    }

    final enabledLegacyIds = enabled.map(_legacyPrayerId).toSet();
    final obsoleteIds = <int>{
      for (final entry in afterScheduling)
        if (PrayerNotificationId.isPrayerNotificationId(entry.id) ||
            (legacyIds.contains(entry.id) &&
                !enabledLegacyIds.contains(entry.id)))
          entry.id,
    };
    final cancellationFailures = await _cancelAndVerify(obsoleteIds);
    if (cancellationFailures.isNotEmpty) {
      return PrayerReconciliationResult(
        success: false,
        message: 'Some obsolete prayer schedules remain on iOS.',
        cancellationFailures: cancellationFailures,
      );
    }

    final finalRecords = await listScheduled();
    final obsoleteLegacyIds = legacyIds.difference(enabledLegacyIds);
    if (finalRecords.any((entry) => obsoleteLegacyIds.contains(entry.id)) ||
        finalRecords.any(
          (entry) => PrayerNotificationId.isPrayerNotificationId(entry.id),
        )) {
      return const PrayerReconciliationResult(
        success: false,
        message: 'Obsolete prayer schedule cleanup verification failed on iOS.',
      );
    }
    for (final prayer in enabled) {
      if (!finalRecords.any(
        (entry) =>
            entry.matchesRepeatingPrayer(prayer, _timeFor(prayer, times)),
      )) {
        return const PrayerReconciliationResult(
          success: false,
          message: 'An enabled iOS repeating prayer schedule is missing.',
        );
      }
    }

    // Reading the fingerprint intentionally forces no reschedule when both it
    // and the actual pending notification list already match the current state.
    if (previousFingerprint != fingerprint || enabled.isEmpty) {
      await writeFingerprint(fingerprint);
    }
    return const PrayerReconciliationResult(success: true);
  }

  Future<List<int>> _cancelAndVerify(Set<int> ids) async {
    final failures = <int>[];
    for (final id in ids) {
      try {
        await cancelSchedule(id);
      } catch (_) {
        failures.add(id);
      }
    }
    final remaining = await listScheduled();
    for (final id in ids) {
      if (remaining.any((entry) => entry.id == id) && !failures.contains(id)) {
        failures.add(id);
      }
    }
    return failures;
  }
}

const Set<int> _legacyIds = {
  1,
  2,
  3,
  4,
  5,
  201,
  202,
  203,
  204,
  205,
  301,
  302,
  303,
  304,
  305,
};

int _legacyPrayerId(PrayerIdentity prayer) {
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

DateTime _timeFor(PrayerIdentity prayer, PrayerTimesModel times) {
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
