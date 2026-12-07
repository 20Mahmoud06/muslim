import 'package:awesome_notifications/awesome_notifications.dart';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../../core/services/device_time_zone_service.dart';
import '../../prayer_times/services/prayer_times_service.dart';
import 'package:prayer_reconciliation_lock/prayer_reconciliation_lock.dart';
import '../../prayer_times/models/prayer_occurrence.dart';
import '../constants/notification_constants.dart';
import 'prayer_notification_reconciler.dart';
import 'prayer_notification_scheduler.dart';
import 'prayer_notification_work.dart';

class NotificationService {
  static const String _prayerScheduleFingerprintKey =
      'prayer_schedule_fingerprint_v2';
  static const String _pendingPrayerScheduleKey =
      'prayer_schedule_reconciliation_pending_v1';
  static final Map<String, Future<PrayerReconciliationResult>>
  _keyedReconciliationFlights = {};
  static final Map<String, PrayerReconciliationResult>
  _successfulKeyedReconciliations = {};
  static bool _prayerReconciliationPending = false;
  static int _reconciliationAttemptSequence = 0;
  static int _latestReconciliationAttempt = 0;

  static bool get hasPendingPrayerReconciliation =>
      _prayerReconciliationPending;

  @visibleForTesting
  static Future<PrayerReconciliationResult> Function()? reconciliationOverride;

  static final PrayerNotificationReconciler _prayerReconciler =
      PrayerNotificationReconciler(
        platform: prayerNotificationPlatformFor(defaultTargetPlatform),
        loadSettings: _loadPrayerNotificationSettings,
        listScheduled: _listPrayerScheduleEntries,
        scheduleDateSpecific: (occurrences) =>
            PrayerNotificationScheduler().scheduleOccurrences(occurrences),
        scheduleRepeating: _scheduleRepeatingPrayer,
        cancelSchedule: (id) => AwesomeNotifications().cancelSchedule(id),
        readFingerprint: _readPrayerScheduleFingerprint,
        writeFingerprint: _writePrayerScheduleFingerprint,
        writePendingState: _writePendingPrayerScheduleState,
        clearPendingState: _clearPendingPrayerScheduleState,
        reconciliationLock: defaultTargetPlatform == TargetPlatform.android
            ? AndroidPrayerReconciliationLock()
            : const NoopPrayerReconciliationLock(),
      );

  /// تهيئة الإشعارات
  static Future<void> initialize() async {
    try {
      await AwesomeNotifications().initialize(null, _notificationChannels());
      await requestPermissions();
    } catch (e) {
      debugPrint('❌ خطأ أثناء تهيئة خدمة الإشعارات (AwesomeNotifications): $e');
    }
  }

  /// Initializes the plugin and channels in WorkManager's background engine.
  /// Permission requests remain exclusively in the foreground app flow.
  static Future<void> initializeForBackground() async {
    final initialized = await AwesomeNotifications().initialize(
      null,
      _notificationChannels(),
    );
    if (!initialized) {
      throw StateError(
        'Awesome Notifications background initialization failed.',
      );
    }
  }

  static List<NotificationChannel> _notificationChannels() => [
    // قناة إشعارات الصلاة
    NotificationChannel(
      channelKey: NotificationConstants.prayerChannelKey,
      channelName: 'مواقيت الصلاة',
      channelDescription: 'إشعارات أوقات الصلاة الخمسة',
      defaultColor: const Color(0xFF004437),
      ledColor: Colors.white,
      importance: NotificationImportance.High,
      playSound: true,
      enableVibration: true,
      vibrationPattern: lowVibrationPattern,
      enableLights: true,
      channelShowBadge: true,
      onlyAlertOnce: false,
      criticalAlerts: false,
      locked: false,
    ),
    // قناة التذكيرات اليومية
    NotificationChannel(
      channelKey: NotificationConstants.dailyChannelKey,
      channelName: 'التذكيرات اليومية',
      channelDescription: 'تذكيرات القرآن والأذكار اليومية',
      defaultColor: const Color(0xFF006754),
      ledColor: Colors.white,
      importance: NotificationImportance.High,
      playSound: true,
      enableVibration: true,
      vibrationPattern: lowVibrationPattern,
      enableLights: true,
      channelShowBadge: true,
    ),
  ];

  static Future<bool> requestPermissions() async {
    try {
      bool isAllowed = await AwesomeNotifications().isNotificationAllowed();
      if (!isAllowed) {
        isAllowed = await AwesomeNotifications()
            .requestPermissionToSendNotifications();
      }
      return isAllowed;
    } catch (e) {
      debugPrint('❌ خطأ أثناء طلب أذونات الإشعارات: $e');
      return false;
    }
  }

  static Future<PrayerReconciliationResult> reconcilePrayerNotifications({
    String? coalescingKey,
  }) {
    if (coalescingKey == null) return _performPrayerReconciliation();
    final completed = _successfulKeyedReconciliations[coalescingKey];
    if (completed != null) return Future.value(completed);
    final inFlight = _keyedReconciliationFlights[coalescingKey];
    if (inFlight != null) return inFlight;

    final operation = _performPrayerReconciliation();
    _keyedReconciliationFlights[coalescingKey] = operation;
    return operation
        .then((result) {
          if (isPrayerReconciliationComplete(result)) {
            _successfulKeyedReconciliations[coalescingKey] = result;
            if (_successfulKeyedReconciliations.length > 32) {
              _successfulKeyedReconciliations.remove(
                _successfulKeyedReconciliations.keys.first,
              );
            }
          }
          return result;
        })
        .whenComplete(() {
          if (identical(
            _keyedReconciliationFlights[coalescingKey],
            operation,
          )) {
            _keyedReconciliationFlights.remove(coalescingKey);
          }
        });
  }

  static Future<String> locationRevisionCoalescingKey({
    required int revision,
    DateTime? localDate,
  }) async {
    final timezone = await DeviceTimeZoneService.current();
    final now = DateTime.now();
    final date = localDate ?? now;
    return 'location:$revision:${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}:${timezone.keySegment}:tz-transition-${PrayerTimesService.timeZoneRevision.value}';
  }

  static bool isPrayerReconciliationComplete(
    PrayerReconciliationResult result,
  ) =>
      result.success &&
      result.scheduleFailures.isEmpty &&
      result.cancellationFailures.isEmpty;

  static Future<PrayerReconciliationResult>
  _performPrayerReconciliation() async {
    final attempt = ++_reconciliationAttemptSequence;
    _latestReconciliationAttempt = attempt;
    final override = reconciliationOverride;
    late final PrayerReconciliationResult result;
    try {
      result = override == null
          ? await _prayerReconciler.reconcile()
          : await override();
    } catch (_) {
      if (_latestReconciliationAttempt == attempt) {
        _prayerReconciliationPending = true;
        _successfulKeyedReconciliations.clear();
      }
      rethrow;
    }
    final complete = isPrayerReconciliationComplete(result);
    if (_latestReconciliationAttempt == attempt) {
      _prayerReconciliationPending = !complete;
    }
    if (!complete && _latestReconciliationAttempt == attempt) {
      // A prior successful key must not suppress retry after a partial run.
      _successfulKeyedReconciliations.clear();
    }
    if (!complete &&
        result.message != PrayerNotificationReconciler.missingLocationMessage &&
        defaultTargetPlatform == TargetPlatform.android) {
      try {
        await PrayerNotificationWork.scheduleRepairIfAndroid();
      } catch (error) {
        debugPrint('Could not enqueue prayer schedule repair: $error');
      }
    }
    return result;
  }

  @visibleForTesting
  static void resetReconciliationCoalescingForTesting() {
    _keyedReconciliationFlights.clear();
    _successfulKeyedReconciliations.clear();
    _prayerReconciliationPending = false;
    _reconciliationAttemptSequence = 0;
    _latestReconciliationAttempt = 0;
    reconciliationOverride = null;
  }

  static Future<PrayerNotificationSettings?>
  _loadPrayerNotificationSettings() async {
    final prefs = await SharedPreferences.getInstance();
    final savedLocation = await PrayerTimesService.getSavedLocation();
    final latitude = savedLocation?['latitude'] as double?;
    final longitude = savedLocation?['longitude'] as double?;
    return PrayerNotificationSettings(
      latitude: latitude,
      longitude: longitude,
      globalEnabled:
          prefs.getBool(NotificationConstants.prayerNotificationsKey) ?? true,
      individualEnabled: {
        for (final prayer in PrayerIdentity.values)
          prayer.stableKey: prefs.getBool('notify_${prayer.stableKey}') ?? true,
      },
      now: DateTime.now(),
    );
  }

  @visibleForTesting
  static Future<PrayerNotificationSettings?>
  loadPrayerNotificationSettingsForTesting() =>
      _loadPrayerNotificationSettings();

  static Future<List<PrayerScheduledEntry>> _listPrayerScheduleEntries() async {
    final scheduled = await AwesomeNotifications().listScheduledNotifications();
    return [
      for (final notification in scheduled)
        if (notification.content?.id case final int id)
          PrayerScheduledEntry(
            id: id,
            prayerKey: notification.content?.payload?['prayer']?.toString(),
            title: notification.content?.title,
            year: (notification.schedule as NotificationCalendar?)?.year,
            month: (notification.schedule as NotificationCalendar?)?.month,
            day: (notification.schedule as NotificationCalendar?)?.day,
            hour: (notification.schedule as NotificationCalendar?)?.hour,
            minute: (notification.schedule as NotificationCalendar?)?.minute,
            second: (notification.schedule as NotificationCalendar?)?.second,
            timeZone: notification.schedule?.timeZone,
            repeats: notification.schedule?.repeats ?? false,
          ),
    ];
  }

  static Future<String?> _readPrayerScheduleFingerprint() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_prayerScheduleFingerprintKey);
  }

  static Future<void> _writePrayerScheduleFingerprint(String value) async {
    final prefs = await SharedPreferences.getInstance();
    final saved = await prefs.setString(_prayerScheduleFingerprintKey, value);
    if (!saved) throw StateError('Could not save prayer schedule fingerprint.');
  }

  static Future<void> _writePendingPrayerScheduleState(
    String stage,
    String targetFingerprint,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    final saved = await prefs.setString(
      _pendingPrayerScheduleKey,
      '$stage|$targetFingerprint',
    );
    if (!saved) {
      throw StateError('Could not persist pending prayer schedule state.');
    }
  }

  static Future<void> _clearPendingPrayerScheduleState() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_pendingPrayerScheduleKey);
  }

  static Future<bool> _scheduleRepeatingPrayer(
    PrayerIdentity prayer,
    DateTime time,
  ) {
    final id = switch (prayer) {
      PrayerIdentity.fajr => NotificationConstants.fajrNotificationId,
      PrayerIdentity.dhuhr => NotificationConstants.dhuhrNotificationId,
      PrayerIdentity.asr => NotificationConstants.asrNotificationId,
      PrayerIdentity.maghrib => NotificationConstants.maghribNotificationId,
      PrayerIdentity.isha => NotificationConstants.ishaNotificationId,
    };

    return AwesomeNotifications().createNotification(
      content: NotificationContent(
        id: id,
        channelKey: NotificationConstants.prayerChannelKey,
        title: PrayerNotificationScheduler.titleFor(prayer),
        body: PrayerNotificationScheduler.bodyFor(prayer),
        notificationLayout: NotificationLayout.Default,
        wakeUpScreen: true,
        fullScreenIntent: false,
        category: NotificationCategory.Reminder,
        criticalAlert: false,
        autoDismissible: true,
        backgroundColor: const Color(0xFF004437),
        color: Colors.white,
        locked: false,
      ),
      schedule: NotificationCalendar(
        hour: time.hour,
        minute: time.minute,
        second: 0,
        millisecond: 0,
        repeats: true,
        allowWhileIdle: true,
        preciseAlarm: true,
      ),
    );
  }

  /// جدولة التذكيرات اليومية
  static Future<void> scheduleDailyReminders() async {
    await cancelDailyReminders();

    final prefs = await SharedPreferences.getInstance();

    final fridayKahfEnabled =
        prefs.getBool(NotificationConstants.fridayKahfKey) ?? true;
    if (fridayKahfEnabled) {
      try {
        await AwesomeNotifications().createNotification(
          content: NotificationContent(
            id: NotificationConstants.fridayKahfId,
            channelKey: NotificationConstants.dailyChannelKey,
            title: '📖 لا تنسَ قراءة سورة الكهف',
            body:
                'اللهم صل وسلم على نبينا محمد ﷺ\nمن قرأ سورة الكهف يوم الجمعة أضاء له من النور ما بين الجمعتين',
            notificationLayout: NotificationLayout.BigText,
            wakeUpScreen: true,
            category: NotificationCategory.Reminder,
            autoDismissible: true,
          ),
          schedule: NotificationCalendar(
            weekday: 5,
            hour: 10,
            minute: 0,
            second: 0,
            repeats: true,
            allowWhileIdle: true,
            preciseAlarm: true,
          ),
        );
        debugPrint('✅ تم جدولة تذكير سورة الكهف');
      } catch (e) {
        debugPrint('❌ خطأ في جدولة سورة الكهف: $e');
      }
    }

    final nightMulkEnabled =
        prefs.getBool(NotificationConstants.nightMulkKey) ?? true;
    if (nightMulkEnabled) {
      try {
        await AwesomeNotifications().createNotification(
          content: NotificationContent(
            id: NotificationConstants.nightMulkId,
            channelKey: NotificationConstants.dailyChannelKey,
            title: '🌙 لا تنسَ قراءة سورة الملك',
            body:
                'تبارك الذي بيده الملك وهو على كل شيء قدير\nسورة الملك تنجي من عذاب القبر',
            notificationLayout: NotificationLayout.BigText,
            wakeUpScreen: true,
            category: NotificationCategory.Reminder,
            autoDismissible: true,
          ),
          schedule: NotificationCalendar(
            hour: 23,
            minute: 0,
            second: 0,
            repeats: true,
            allowWhileIdle: true,
            preciseAlarm: true,
          ),
        );
        debugPrint('✅ تم جدولة تذكير سورة الملك');
      } catch (e) {
        debugPrint('❌ خطأ في جدولة سورة الملك: $e');
      }
    }

    final dailyWirdEnabled =
        prefs.getBool(NotificationConstants.dailyWirdKey) ?? true;
    if (dailyWirdEnabled) {
      try {
        await AwesomeNotifications().createNotification(
          content: NotificationContent(
            id: NotificationConstants.dailyWirdId,
            channelKey: NotificationConstants.dailyChannelKey,
            title: '📿 لا تنسَ الورد اليومي والأذكار',
            body:
                'واذكر ربك في نفسك تضرعاً وخيفة\nحافظ على أذكارك اليومية وأورادك',
            notificationLayout: NotificationLayout.BigText,
            wakeUpScreen: true,
            category: NotificationCategory.Reminder,
            autoDismissible: true,
          ),
          schedule: NotificationCalendar(
            hour: 13,
            minute: 0,
            second: 0,
            repeats: true,
            allowWhileIdle: true,
            preciseAlarm: true,
          ),
        );
        debugPrint('✅ تم جدولة تذكير الورد اليومي');
      } catch (e) {
        debugPrint('❌ خطأ في جدولة الورد اليومي: $e');
      }
    }

    debugPrint('✅ تم جدولة التذكيرات اليومية');
  }

  static Future<void> cancelDailyReminders() async {
    await AwesomeNotifications().cancel(NotificationConstants.fridayKahfId);
    await AwesomeNotifications().cancel(NotificationConstants.nightMulkId);
    await AwesomeNotifications().cancel(NotificationConstants.dailyWirdId);
    debugPrint('✅ تم إلغاء التذكيرات اليومية');
  }

  static Future<List<NotificationModel>> getScheduledNotifications() async {
    final notifications = await AwesomeNotifications()
        .listScheduledNotifications();
    debugPrint('📋 عدد الإشعارات المجدولة: ${notifications.length}');
    for (var notif in notifications) {
      debugPrint('   - ${notif.content?.title}');
    }
    return notifications;
  }
}
