import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../services/prayer_times_service.dart';
import '../../notifications/services/notification_service.dart';
import 'prayer_times_state.dart';

class PrayerTimesCubit extends Cubit<PrayerTimesState> {
  PrayerTimesCubit() : super(PrayerTimesInitial());

  Future<void> loadPrayerTimes() async {
    emit(PrayerTimesLoading());

    try {
      // تحميل إعدادات الإشعارات
      final notificationSettings = await _loadNotificationSettings();

      // Reuse a saved location without requiring a fresh permission prompt.
      Map<String, dynamic>? location =
          await PrayerTimesService.getSavedLocation();
      if (!_hasValidCoordinates(location)) {
        final hasPermission =
            await PrayerTimesService.requestLocationPermission();
        if (hasPermission) {
          location = await PrayerTimesService.checkAndUpdateLocation();
        }
      }

      if (location == null) {
        emit(const PrayerTimesError(message: 'فشل تحديد الموقع'));
        return;
      }

      // حساب مواقيت الصلاة
      final prayerTimes = await PrayerTimesService.calculatePrayerTimes(
        latitude: location['latitude'],
        longitude: location['longitude'],
        // The scheduler reads validated saved coordinates and does not need a
        // fresh location permission to maintain prayer notifications.
        scheduleNotifications: true,
      );

      if (prayerTimes == null) {
        emit(const PrayerTimesError(message: 'خطأ في حساب المواقيت'));
        return;
      }

      emit(
        PrayerTimesLoaded(
          prayerTimes: prayerTimes,
          cityName: location['city'] ?? 'موقعك الحالي',
          notificationSettings: notificationSettings,
        ),
      );
    } catch (e) {
      emit(PrayerTimesError(message: 'خطأ في التحميل: ${e.toString()}'));
    }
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

      // تحديث الإعدادات المحلية
      updatedSettings[prayerKey] = enabled;

      emit(currentState.copyWith(notificationSettings: updatedSettings));

      // إعادة جدولة الإشعارات
      final result = await NotificationService.reconcilePrayerNotifications();
      if (!result.success) {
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

      emit(
        PrayerTimesNotificationUpdated(
          enabled ? 'تم تفعيل إشعار $prayerName' : 'تم إيقاف إشعار $prayerName',
        ),
      );

      // العودة للحالة المحدّثة
      emit(currentState.copyWith(notificationSettings: updatedSettings));
    } catch (e) {
      emit(PrayerTimesError(message: 'فشل تحديث الإشعار: ${e.toString()}'));
      emit(currentState.copyWith(notificationSettings: updatedSettings));
    }
  }

  Future<void> refreshPrayerTimes() async {
    await loadPrayerTimes();
  }
}
