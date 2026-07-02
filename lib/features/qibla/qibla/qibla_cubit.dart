import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_qiblah/flutter_qiblah.dart';
import 'package:geolocator/geolocator.dart';
import '../../prayer_times/services/prayer_times_service.dart';
import 'qibla_state.dart';

class QiblaCubit extends Cubit<QiblaState> {
  QiblaCubit() : super(QiblaInitial());

  Future<void> checkQiblaStatus() async {
    emit(QiblaLoading());

    try {
      // فحص دعم الجهاز للحساسات
      final deviceSupport = await FlutterQiblah.androidDeviceSensorSupport();
      final bool noSensor = deviceSupport != null && !deviceSupport;

      // فحص حالة خدمة الموقع
      bool serviceEnabled = true;
      try {
        serviceEnabled = await Geolocator.isLocationServiceEnabled();
      } catch (e) {
        // إذا فشل الفحص على الأجهزة بدون خدمات جوجل، نفترض أنها مفعلة ونترك عملية جلب الموقع تحدد ذلك
        serviceEnabled = true;
      }
      if (!serviceEnabled) {
        emit(const QiblaLocationServiceDisabled());
        return;
      }

      // فحص صلاحيات الموقع
      LocationPermission permission = await Geolocator.checkPermission();

      bool hasPermission = false;
      switch (permission) {
        case LocationPermission.denied:
          emit(const QiblaPermissionDenied());
          return;

        case LocationPermission.deniedForever:
          emit(const QiblaPermissionDeniedForever());
          return;

        case LocationPermission.whileInUse:
        case LocationPermission.always:
          hasPermission = true;
          break;

        default:
          emit(const QiblaError(message: 'خطأ في التحقق من الصلاحيات'));
          return;
      }

      if (hasPermission) {
        if (noSensor) {
          // جهاز بدون حساسات — نعرض اتجاه ثابت بدون بوصلة
          await _loadStaticDirection();
        } else {
          await _loadLocationInfo();
        }
      }
    } catch (e) {
      emit(QiblaError(message: 'خطأ: ${e.toString()}'));
    }
  }

  Future<void> _loadLocationInfo() async {
    try {
      // نجرب الموقع المحفوظ أولاً بدون GPS
      Map<String, dynamic>? location = await PrayerTimesService.getSavedLocation();
      location ??= await PrayerTimesService.checkAndUpdateLocation();
      final cityName = location?['city'] ?? 'موقعك الحالي';
      emit(QiblaReady(cityName: cityName));
    } catch (e) {
      emit(const QiblaReady(cityName: 'موقعك الحالي'));
    }
  }

  Future<void> _loadStaticDirection() async {
    try {
      // نجرب الموقع المحفوظ أولاً بدون GPS
      Map<String, dynamic>? location = await PrayerTimesService.getSavedLocation();
      // إذا مفيش موقع محفوظ، نشغل GPS
      location ??= await PrayerTimesService.checkAndUpdateLocation();
      if (location != null) {
        emit(QiblaStaticDirection(
          cityName: location['city'] ?? 'موقعك الحالي',
          latitude: location['latitude'],
          longitude: location['longitude'],
        ));
      } else {
        emit(const QiblaDeviceNotSupported(
          message: 'لا يمكن تحديد الموقع. تأكد من تفعيل GPS وحاول مرة أخرى.',
        ));
      }
    } catch (e) {
      emit(QiblaDeviceNotSupported(
        message: 'لا يمكن تحديد الموقع. تأكد من تفعيل GPS وحاول مرة أخرى.',
      ));
    }
  }

  Future<void> requestPermission() async {
    try {
      final permission = await Geolocator.requestPermission();

      if (permission == LocationPermission.deniedForever) {
        emit(const QiblaPermissionDeniedForever());
      } else if (permission == LocationPermission.denied) {
        emit(const QiblaPermissionDenied());
      } else {
        // إعادة فحص الحالة
        await checkQiblaStatus();
      }
    } catch (e) {
      emit(QiblaError(message: 'خطأ في طلب الإذن: ${e.toString()}'));
    }
  }

  Future<void> openLocationSettings() async {
    await Geolocator.openLocationSettings();
    await Future.delayed(const Duration(milliseconds: 500));
    await checkQiblaStatus();
  }

  Future<void> openAppSettings() async {
    await Geolocator.openAppSettings();
    await Future.delayed(const Duration(seconds: 1));
    await checkQiblaStatus();
  }

  Future<void> retry() async {
    await checkQiblaStatus();
  }
}