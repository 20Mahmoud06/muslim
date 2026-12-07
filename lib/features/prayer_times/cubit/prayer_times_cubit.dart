import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../services/prayer_times_service.dart';
import '../../notifications/services/notification_service.dart';
import 'prayer_times_state.dart';

class PrayerTimesCubit extends Cubit<PrayerTimesState> {
  Future<void>? _loadInFlight;
  bool _reloadRequested = false;
  final Future<void> Function()? _beforeLoad;
  VoidCallback? _unregisterTimeZoneRefresh;

  PrayerTimesCubit({Future<void> Function()? beforeLoad})
    : _beforeLoad = beforeLoad,
      super(PrayerTimesInitial()) {
    PrayerTimesService.locationRevision.addListener(_onLocationChanged);
    _unregisterTimeZoneRefresh =
        PrayerTimesService.registerTimeZoneRefreshHandler(
          _refreshPrayerTimesForTimeZone,
        );
  }

  void _onLocationChanged() {
    if (isClosed) return;
    if (_loadInFlight != null) {
      _reloadRequested = true;
      return;
    }
    unawaited(loadPrayerTimes());
  }

  @override
  Future<void> close() {
    PrayerTimesService.locationRevision.removeListener(_onLocationChanged);
    _unregisterTimeZoneRefresh?.call();
    return super.close();
  }

  Future<void> loadPrayerTimes() {
    final inFlight = _loadInFlight;
    if (inFlight != null) {
      _reloadRequested = true;
      return inFlight;
    }
    final operation = _loadPrayerTimes();
    _loadInFlight = operation;
    return operation.whenComplete(() {
      if (identical(_loadInFlight, operation)) _loadInFlight = null;
      if (_reloadRequested && !isClosed) {
        _reloadRequested = false;
        unawaited(loadPrayerTimes());
      }
    });
  }

  Future<void> _loadPrayerTimes() async {
    _emitIfOpen(PrayerTimesLoading());

    try {
      await _beforeLoad?.call();
      if (isClosed) return;
      // تحميل إعدادات الإشعارات
      final notificationSettings = await _loadNotificationSettings();
      if (isClosed) return;

      // Reuse a saved location; route misses through the service's mode gate.
      Map<String, dynamic>? location =
          await PrayerTimesService.getSavedLocation();
      if (isClosed) return;
      if (!_hasValidCoordinates(location)) {
        // The service distinguishes a genuinely absent snapshot from an
        // invalid/quarantined one before it can request permission or GPS.
        location = await PrayerTimesService.checkAndUpdateLocation();
        if (isClosed) return;
      }

      if (location == null) {
        _emitIfOpen(const PrayerTimesError(message: 'فشل تحديد الموقع'));
        return;
      }

      // حساب مواقيت الصلاة
      final calculationLocationRevision =
          PrayerTimesService.locationRevision.value;
      final calculationTimeZoneRevision =
          PrayerTimesService.timeZoneRevision.value;
      final prayerTimes = await PrayerTimesService.calculatePrayerTimes(
        latitude: location['latitude'],
        longitude: location['longitude'],
        // The scheduler reads validated saved coordinates and does not need a
        // fresh location permission to maintain prayer notifications.
        scheduleNotifications: true,
      );
      if (isClosed) return;

      if (calculationLocationRevision !=
          PrayerTimesService.locationRevision.value) {
        _reloadRequested = true;
        return;
      }
      if (calculationTimeZoneRevision !=
          PrayerTimesService.timeZoneRevision.value) {
        return;
      }

      if (prayerTimes == null) {
        _emitIfOpen(const PrayerTimesError(message: 'خطأ في حساب المواقيت'));
        return;
      }

      _emitIfOpen(
        PrayerTimesLoaded(
          prayerTimes: prayerTimes,
          cityName: location['city'] ?? 'موقعك الحالي',
          notificationSettings: notificationSettings,
        ),
      );
    } catch (e) {
      _emitIfOpen(PrayerTimesError(message: 'خطأ في التحميل: ${e.toString()}'));
    }
  }

  Future<bool> _refreshPrayerTimesForTimeZone() async {
    if (isClosed) return true;
    try {
      final location = await PrayerTimesService.getSavedLocation();
      if (isClosed) return true;
      if (!_hasValidCoordinates(location)) return false;
      final locationRevision = PrayerTimesService.locationRevision.value;
      final timeZoneRevision = PrayerTimesService.timeZoneRevision.value;
      final prayerTimes = await PrayerTimesService.calculatePrayerTimes(
        latitude: location!['latitude'],
        longitude: location['longitude'],
        scheduleNotifications: false,
      );
      if (isClosed) return true;
      if (prayerTimes == null ||
          locationRevision != PrayerTimesService.locationRevision.value ||
          timeZoneRevision != PrayerTimesService.timeZoneRevision.value) {
        return false;
      }
      final notificationSettings = state is PrayerTimesLoaded
          ? (state as PrayerTimesLoaded).notificationSettings
          : await _loadNotificationSettings();
      if (isClosed) return true;
      _emitIfOpen(
        PrayerTimesLoaded(
          prayerTimes: prayerTimes,
          cityName: location['city'] ?? 'موقعك الحالي',
          notificationSettings: notificationSettings,
        ),
      );
      return true;
    } catch (_) {
      return false;
    }
  }

  void _emitIfOpen(PrayerTimesState nextState) {
    if (!isClosed) emit(nextState);
  }

  Future<Map<String, bool>> _loadNotificationSettings() async {
    final prefs = await SharedPreferences.getInstance();
    return {
      'fajr': prefs.getBool('notify_fajr') ?? true,
      'dhuhr': prefs.getBool('notify_dhuhr') ?? true,
      'asr': prefs.getBool('notify_asr') ?? true,
      'maghrib': prefs.getBool('notify_maghrib') ?? true,
      'isha': prefs.getBool('notify_isha') ?? true,
    };
  }

  bool _hasValidCoordinates(Map<String, dynamic>? location) {
    final latitude = location?['latitude'];
    final longitude = location?['longitude'];
    return latitude is num &&
        longitude is num &&
        latitude.isFinite &&
        longitude.isFinite &&
        latitude >= -90 &&
        latitude <= 90 &&
        longitude >= -180 &&
        longitude <= 180;
  }

  Future<void> togglePrayerNotification(String prayerKey, bool enabled) async {
    if (state is! PrayerTimesLoaded) return;

    final currentState = state as PrayerTimesLoaded;
    final updatedSettings = Map<String, bool>.from(
      currentState.notificationSettings,
    );

    try {
      // حفظ الإعداد
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool('notify_$prayerKey', enabled);
      if (isClosed) return;

      // تحديث الإعدادات المحلية
      updatedSettings[prayerKey] = enabled;

      _emitIfOpen(currentState.copyWith(notificationSettings: updatedSettings));

      // إعادة جدولة الإشعارات
      final result = await NotificationService.reconcilePrayerNotifications();
      if (isClosed) return;
      if (!NotificationService.isPrayerReconciliationComplete(result)) {
        throw StateError(
          result.message ?? 'Prayer notification update failed.',
        );
      }

      // إظهار رسالة النجاح
      final prayerNames = {
        'fajr': 'الفجر',
        'dhuhr': 'الظهر',
        'asr': 'العصر',
        'maghrib': 'المغرب',
        'isha': 'العشاء',
      };
      final prayerName = prayerNames[prayerKey] ?? prayerKey;

      _emitIfOpen(
        PrayerTimesNotificationUpdated(
          enabled ? 'تم تفعيل إشعار $prayerName' : 'تم إيقاف إشعار $prayerName',
        ),
      );

      // العودة للحالة المحدّثة
      _emitIfOpen(currentState.copyWith(notificationSettings: updatedSettings));
    } catch (e) {
      _emitIfOpen(
        PrayerTimesError(message: 'فشل تحديث الإشعار: ${e.toString()}'),
      );
      _emitIfOpen(currentState.copyWith(notificationSettings: updatedSettings));
    }
  }

  Future<void> refreshPrayerTimes() async {
    await loadPrayerTimes();
  }
}
