import 'package:flutter/material.dart';
import 'package:adhan_dart/adhan_dart.dart';
import 'package:geolocator/geolocator.dart';
import 'package:geocoding/geocoding.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../../core/services/native_location_service.dart';
import '../models/prayer_times_model.dart';
import '../prayer_times_calculator.dart';
import '../../notifications/services/notification_service.dart';

class PrayerTimesService {
  static const String _latKey = 'saved_latitude';
  static const String _lonKey = 'saved_longitude';
  static const String _cityKey = 'saved_city';
  static const String _lastLocationCheckKey = 'last_location_check';
  static const String _manualLocationKey = 'is_manual_location';
  static const String _savedLocationIsUserKey = 'saved_location_is_user';
  static const double _locationUpdateThresholdKm = 5.0;

  static bool _permissionRequestInProgress = false;
  @visibleForTesting
  static Future<NativeLocationResult?> Function()? lastKnownLocationOverride;
  @visibleForTesting
  static Future<Position?> Function()? currentLocationOverride;

  static Future<bool> isManualLocation() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_manualLocationKey) ?? false;
  }

  static Future<void> setManualLocation({
    required double latitude,
    required double longitude,
    required String city,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble(_latKey, latitude);
    await prefs.setDouble(_lonKey, longitude);
    await prefs.setString(_cityKey, city);
    await prefs.setBool(_manualLocationKey, true);
    await prefs.setBool(_savedLocationIsUserKey, true);
    await prefs.setInt(
      _lastLocationCheckKey,
      DateTime.now().millisecondsSinceEpoch,
    );
    debugPrint('✅ تم تعيين موقع يدوي: $city');
  }

  static Future<void> clearManualLocation() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_manualLocationKey, false);
  }

  static Future<bool> requestLocationPermission() async {
    // منع طلبات الصلاحية المتزامنة
    if (_permissionRequestInProgress) {
      debugPrint('⚠️ طلب صلاحية الموقع قيد التنفيذ بالفعل');
      return false;
    }
    _permissionRequestInProgress = true;

    try {
      LocationPermission permission = await Geolocator.checkPermission();

      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
        if (permission == LocationPermission.denied) {
          debugPrint('⚠️ تم رفض صلاحيات الموقع');
          return false;
        }
      }

      if (permission == LocationPermission.deniedForever) {
        debugPrint('⚠️ صلاحيات الموقع مرفوضة بشكل دائم');
        return false;
      }

      // التحقق من تفعيل خدمة الموقع (باستخدام الكود الأصلي أولاً، ثم جيولوكيتر)
      bool serviceEnabled = false;
      try {
        serviceEnabled = await NativeLocationService.isLocationEnabled();
      } catch (_) {}
      if (!serviceEnabled) {
        try {
          serviceEnabled = await Geolocator.isLocationServiceEnabled();
        } catch (e) {
          debugPrint('⚠️ فشل التحقق من حالة خدمات الموقع: $e');
        }
      }
      if (!serviceEnabled) {
        debugPrint('⚠️ خدمات الموقع غير مفعلة');
        return false;
      }

      debugPrint('✅ تم منح صلاحيات الموقع بنجاح');
      return true;
    } catch (e) {
      debugPrint('خطأ في طلب صلاحيات الموقع: $e');
      return false;
    } finally {
      _permissionRequestInProgress = false;
    }
  }

  static DateTime? _lastFailedGpsAttempt;
  static const Duration _gpsRetryCooldown = Duration(minutes: 3);

  static Future<Position?> getCurrentLocation() async {
    try {
      final override = currentLocationOverride;
      if (override != null) return await override();

      if (_lastFailedGpsAttempt != null &&
          DateTime.now().difference(_lastFailedGpsAttempt!) <
              _gpsRetryCooldown) {
        debugPrint('⏳ تم تجربة GPS مؤخراً وفشلت، انتظار فترة التهدئة');
        return null;
      }

      final hasPermission = await requestLocationPermission();
      if (!hasPermission) return null;

      // المحاولة 0: استخدام الكود الأصلي (LocationManager مباشرة بدون GMS)
      final nativeResult = await NativeLocationService.getCurrentLocation();
      if (nativeResult != null) {
        debugPrint(
          '✅ تم الحصول على الموقع عبر الكود الأصلي (Native LocationManager)',
        );
        return Position(
          latitude: nativeResult.latitude,
          longitude: nativeResult.longitude,
          accuracy: nativeResult.accuracy,
          altitude: 0.0,
          altitudeAccuracy: 0.0,
          heading: 0.0,
          headingAccuracy: 0.0,
          speed: 0.0,
          speedAccuracy: 0.0,
          timestamp: DateTime.now(),
        );
      }

      // المحاولة 1: استخدام آخر موقع معروف (سريع ولا يحتاج GPS)
      try {
        final position = await Geolocator.getLastKnownPosition(
          forceAndroidLocationManager: true,
        );
        if (position != null) {
          debugPrint('✅ تم الحصول على آخر موقع معروف');
          return position;
        }
      } catch (e) {
        debugPrint('⚠️ فشل الحصول على آخر موقع معروف: $e');
      }

      // المحاولة 2: استخدام Fused Location Provider (يعتمد على خدمات جوجل)
      Position? position;
      try {
        position = await Geolocator.getCurrentPosition(
          locationSettings: LocationSettings(
            accuracy: LocationAccuracy.medium,
            timeLimit: const Duration(seconds: 6),
          ),
        );
      } catch (e) {
        debugPrint(
          '⚠️ فشل الحصول على الموقع عبر خدمات جوجل، جاري المحاولة عبر مدير الموقع الأصلي: $e',
        );
      }

      // المحاولة 3: استخدام LocationManager الأصلي (يعمل على أجهزة هواوي/هونر بدون خدمات جوجل)
      if (position == null) {
        try {
          position = await Geolocator.getCurrentPosition(
            locationSettings: AndroidSettings(
              accuracy: LocationAccuracy.low,
              forceLocationManager: true,
              timeLimit: const Duration(seconds: 15),
            ),
          );
        } catch (e) {
          debugPrint(
            '⚠️ فشل الحصول على الموقع عبر مدير الموقع الأصلي أيضاً: $e',
          );
        }
      }

      if (position != null) {
        debugPrint(
          '✅ تم الحصول على الموقع: ${position.latitude}, ${position.longitude}',
        );
      } else {
        _lastFailedGpsAttempt = DateTime.now();
        debugPrint('❌ فشلت جميع محاولات الحصول على الموقع');
      }
      return position;
    } catch (e) {
      debugPrint('خطأ في الحصول على الموقع: $e');
      _lastFailedGpsAttempt = DateTime.now();
      return null;
    }
  }

  static Future<String?> getCityName(double latitude, double longitude) async {
    try {
      List<Placemark> placemarks = await placemarkFromCoordinates(
        latitude,
        longitude,
      );

      if (placemarks.isNotEmpty) {
        final placemark = placemarks.first;

        // Hierarchy: locality → subAdministrativeArea → administrativeArea → country
        String? cityName = _extractBestCityName(placemark);

        if (cityName != null && cityName.isNotEmpty) {
          cityName = cityName
              .replaceAll(' Governorate', '')
              .replaceAll('محافظة ', '')
              .replaceAll(' governorate', '')
              .trim();

          debugPrint('✅ اسم المدينة: $cityName');
          return cityName;
        }
      }

      // Fallback: جرب مرة تانية بـ locale مختلف
      return await _getCityNameFallback(latitude, longitude);
    } catch (e) {
      debugPrint('خطأ في الحصول على اسم المدينة: $e');
      return await _getCityNameFallback(latitude, longitude);
    }
  }

  static String? _extractBestCityName(Placemark placemark) {
    // جرب كل الحقول بالترتيب
    final candidates = [
      placemark.locality,
      placemark.subLocality,
      placemark.subAdministrativeArea,
      placemark.administrativeArea,
    ];

    for (final candidate in candidates) {
      if (candidate != null && candidate.trim().isNotEmpty) {
        return candidate.trim();
      }
    }
    return null;
  }

  static Future<String?> _getCityNameFallback(double lat, double lon) async {
    try {
      // انتظر شوية وجرب تاني
      await Future.delayed(const Duration(milliseconds: 500));

      List<Placemark> placemarks = await placemarkFromCoordinates(lat, lon);
      if (placemarks.isNotEmpty) {
        for (final placemark in placemarks) {
          final name = _extractBestCityName(placemark);
          if (name != null && name.isNotEmpty) {
            return name
                .replaceAll(' Governorate', '')
                .replaceAll('محافظة ', '')
                .trim();
          }
        }
      }
      return null;
    } catch (e) {
      debugPrint('فشل الـ fallback: $e');
      return null;
    }
  }

  static Future<void> saveLocation(Position position, String city) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setDouble(_latKey, position.latitude);
      await prefs.setDouble(_lonKey, position.longitude);
      await prefs.setString(_cityKey, city);
      await prefs.setBool(_savedLocationIsUserKey, true);
      await prefs.setInt(
        _lastLocationCheckKey,
        DateTime.now().millisecondsSinceEpoch,
      );
      debugPrint('✅ تم حفظ الموقع: $city');
    } catch (e) {
      debugPrint('خطأ في حفظ الموقع: $e');
    }
  }

  // مدة صلاحية الموقع المحفوظ = 5 دقائق
  static const int _locationCacheMinutes = 5;

  static Future<Map<String, dynamic>?> getSavedLocation() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final lat = prefs.getDouble(_latKey);
      final lon = prefs.getDouble(_lonKey);
      final city = prefs.getString(_cityKey);
      final lastCheck = prefs.getInt(_lastLocationCheckKey) ?? 0;

      if (lat != null && lon != null) {
        // Older versions persisted Cairo as a first-run fallback. Treat that
        // legacy sentinel as unknown unless the user explicitly chose it.
        final isLegacyFallback =
            lat == _cairoLatitude &&
            lon == _cairoLongitude &&
            city == _defaultCity &&
            !(prefs.getBool(_manualLocationKey) ?? false) &&
            !(prefs.getBool(_savedLocationIsUserKey) ?? false);
        if (isLegacyFallback) return null;

        final lastCheckTime = DateTime.fromMillisecondsSinceEpoch(lastCheck);
        final minutesSinceLastCheck = DateTime.now()
            .difference(lastCheckTime)
            .inMinutes;

        debugPrint('⏱️ آخر تحقق من الموقع: منذ $minutesSinceLastCheck دقيقة');

        // لو فات أكتر من 30 دقيقة، مش موثوق
        final bool isFresh = minutesSinceLastCheck < _locationCacheMinutes;

        return {
          'latitude': lat,
          'longitude': lon,
          'city': city ?? 'موقعك الحالي',
          'isFresh': isFresh,
        };
      }
      return null;
    } catch (e) {
      debugPrint('خطأ في استرجاع الموقع المحفوظ: $e');
      return null;
    }
  }

  static const double _cairoLatitude = 30.0444;
  static const double _cairoLongitude = 31.2357;
  static const String _defaultCity = 'القاهرة';

  /// Returns a usable saved location after a failed lookup, or an ephemeral
  /// Cairo fallback for display/calculation. The fallback is never persisted.
  static Map<String, dynamic> locationAfterLookupFailure({
    Map<String, dynamic>? savedLocation,
  }) {
    final latitude = savedLocation?['latitude'];
    final longitude = savedLocation?['longitude'];
    if (savedLocation?['isFallback'] != true &&
        latitude is num &&
        longitude is num &&
        latitude.isFinite &&
        longitude.isFinite &&
        latitude >= -90 &&
        latitude <= 90 &&
        longitude >= -180 &&
        longitude <= 180) {
      return Map<String, dynamic>.from(savedLocation!);
    }
    return {
      'latitude': _cairoLatitude,
      'longitude': _cairoLongitude,
      'city': _defaultCity,
      'isFallback': true,
    };
  }

  static Future<Map<String, dynamic>?> checkAndUpdateLocation() async {
    try {
      // لو الموقع يدوي (المستخدم اختار مدينته)، لا نطلب GPS
      if (await isManualLocation()) {
        debugPrint('✅ موقع يدوي، استخدام المحفوظ');
        return await getSavedLocation();
      }

      final savedLocation = await getSavedLocation();
      final bool savedIsFresh = savedLocation?['isFresh'] == true;
      final bool isFirstLaunch = savedLocation == null;

      if (savedIsFresh) {
        debugPrint('✅ الموقع المحفوظ حديث، لا حاجة للتحديث');
        return savedLocation;
      }

      if (!isFirstLaunch &&
          _lastFailedGpsAttempt != null &&
          DateTime.now().difference(_lastFailedGpsAttempt!) <
              _gpsRetryCooldown) {
        debugPrint('⏳ GPS في فترة تهدئة، استخدام الموقع المحفوظ');
        return savedLocation;
      }

      debugPrint(
        '🔄 الموقع قديم أو غير موجود، جاري التحقق من الموقع الحالي...',
      );

      if (isFirstLaunch) {
        final lastKnown =
            await (lastKnownLocationOverride?.call() ??
                NativeLocationService.getLastKnownLocation());
        if (lastKnown != null) {
          debugPrint('✅ تم الحصول على آخر موقع معروف عبر Native Location');
          final cityName = await getCityName(
            lastKnown.latitude,
            lastKnown.longitude,
          );
          final finalCity = cityName ?? _defaultCity;
          await saveLocation(
            Position(
              latitude: lastKnown.latitude,
              longitude: lastKnown.longitude,
              accuracy: lastKnown.accuracy,
              altitude: 0,
              altitudeAccuracy: 0,
              heading: 0,
              headingAccuracy: 0,
              speed: 0,
              speedAccuracy: 0,
              timestamp: DateTime.now(),
            ),
            finalCity,
          );
          return {
            'latitude': lastKnown.latitude,
            'longitude': lastKnown.longitude,
            'city': finalCity,
          };
        }
      }

      final currentPosition = await getCurrentLocation();

      if (currentPosition == null) {
        debugPrint('⚠️ لا يمكن الحصول على الموقع الحالي');
        if (isFirstLaunch) {
          debugPrint('📍 أول تشغيل، استخدام الموقع الافتراضي: $_defaultCity');
          return locationAfterLookupFailure();
        }
        final prefs = await SharedPreferences.getInstance();
        await prefs.setInt(
          _lastLocationCheckKey,
          DateTime.now().millisecondsSinceEpoch,
        );
        return locationAfterLookupFailure(savedLocation: savedLocation);
      }

      // لو في موقع محفوظ، قارن المسافة
      if (savedLocation != null) {
        final distance = Geolocator.distanceBetween(
          savedLocation['latitude'],
          savedLocation['longitude'],
          currentPosition.latitude,
          currentPosition.longitude,
        );

        final distanceKm = distance / 1000;
        debugPrint('📍 المسافة: ${distanceKm.toStringAsFixed(2)} كم');

        if (distanceKm <= _locationUpdateThresholdKm) {
          debugPrint('📍 نفس المنطقة، تحديث الوقت فقط');
          final prefs = await SharedPreferences.getInstance();
          await prefs.setInt(
            _lastLocationCheckKey,
            DateTime.now().millisecondsSinceEpoch,
          );

          if (savedLocation['city'] == 'موقعك الحالي') {
            final cityName = await getCityName(
              currentPosition.latitude,
              currentPosition.longitude,
            );
            if (cityName != null && cityName.isNotEmpty) {
              final prefs = await SharedPreferences.getInstance();
              await prefs.setString(_cityKey, cityName);
              return {...savedLocation, 'city': cityName};
            }
          }

          return savedLocation;
        }
      }

      // موقع جديد أو تغيّر بشكل كبير
      debugPrint('🔄 الموقع تغيّر، جاري التحديث...');
      final cityName = await getCityName(
        currentPosition.latitude,
        currentPosition.longitude,
      );

      final finalCity =
          cityName ??
          await _getAdminAreaName(
            currentPosition.latitude,
            currentPosition.longitude,
          ) ??
          (savedLocation?['city'] ?? _defaultCity);

      await saveLocation(currentPosition, finalCity);

      return {
        'latitude': currentPosition.latitude,
        'longitude': currentPosition.longitude,
        'city': finalCity,
      };
    } catch (e) {
      debugPrint('خطأ في checkAndUpdateLocation: $e');
      final saved = await getSavedLocation();
      return locationAfterLookupFailure(savedLocation: saved);
    }
  }

  // جلب اسم المحافظة كـ fallback أخير
  static Future<String?> _getAdminAreaName(double lat, double lon) async {
    try {
      final placemarks = await placemarkFromCoordinates(lat, lon);
      if (placemarks.isNotEmpty) {
        return placemarks.first.administrativeArea
            ?.replaceAll(' Governorate', '')
            .replaceAll('محافظة ', '')
            .trim();
      }
      return null;
    } catch (e) {
      return null;
    }
  }

  static Future<PrayerTimesModel?> calculatePrayerTimes({
    required double latitude,
    required double longitude,
    bool scheduleNotifications = true,
  }) async {
    try {
      final now = DateTime.now();
      final date = DateTime(now.year, now.month, now.day);

      debugPrint('📅 التاريخ المستخدم: $date');
      debugPrint('🕐 الوقت الحالي: $now');

      final model = PrayerTimesCalculator.calculate(
        latitude: latitude,
        longitude: longitude,
        localDate: date,
      );

      debugPrint('✅ تم حساب مواقيت الصلاة بنجاح');
      debugPrint(
        '   الفجر: ${model.fajr} (${model.fajr.hour}:${model.fajr.minute})',
      );
      debugPrint(
        '   الظهر: ${model.dhuhr} (${model.dhuhr.hour}:${model.dhuhr.minute})',
      );
      debugPrint(
        '   العصر: ${model.asr} (${model.asr.hour}:${model.asr.minute})',
      );
      debugPrint(
        '   المغرب: ${model.maghrib} (${model.maghrib.hour}:${model.maghrib.minute})',
      );
      debugPrint(
        '   العشاء: ${model.isha} (${model.isha.hour}:${model.isha.minute})',
      );

      if (scheduleNotifications) {
        await _scheduleNotificationsIfNeeded();
      }

      return model;
    } catch (e) {
      debugPrint('خطأ في حساب مواقيت الصلاة: $e');
      return null;
    }
  }

  static Future<void> _scheduleNotificationsIfNeeded() async {
    try {
      final result = await NotificationService.reconcilePrayerNotifications();
      if (!result.success) {
        debugPrint(
          'Prayer notification reconciliation failed: ${result.message}',
        );
      }
    } catch (e) {
      debugPrint('خطأ في جدولة الإشعارات: $e');
    }
  }

  static double calculateQiblaDirection(double latitude, double longitude) {
    try {
      final coordinates = Coordinates(latitude, longitude);
      final qibla = Qibla.qibla(coordinates);
      debugPrint('✅ اتجاه القبلة: $qibla درجة');
      return qibla;
    } catch (e) {
      debugPrint('خطأ في حساب اتجاه القبلة: $e');
      return 0.0;
    }
  }

  static String getPrayerNameInArabic(String englishName) {
    String cleanName = englishName.toLowerCase().replaceAll('after', '');

    switch (cleanName) {
      case 'fajr':
        return 'الفجر';
      case 'sunrise':
        return 'الشروق';
      case 'dhuhr':
        return 'الظهر';
      case 'asr':
        return 'العصر';
      case 'maghrib':
        return 'المغرب';
      case 'isha':
        return 'العشاء';
      default:
        return englishName;
    }
  }

  static IconData getPrayerIconData(String prayerName) {
    switch (prayerName.toLowerCase()) {
      case 'fajr':
        return Icons.wb_twilight_outlined;
      case 'sunrise':
        return Icons.brightness_5;
      case 'dhuhr':
        return Icons.wb_sunny_outlined;
      case 'asr':
        return Icons.wb_sunny;
      case 'maghrib':
        return Icons.wb_twilight;
      case 'isha':
        return Icons.nightlight_round;
      default:
        return Icons.mosque;
    }
  }

  static String getPrayerIcon(String prayerName) {
    switch (prayerName.toLowerCase()) {
      case 'fajr':
        return '🌅';
      case 'sunrise':
        return '☀️';
      case 'dhuhr':
        return '🌞';
      case 'asr':
        return '🌤️';
      case 'maghrib':
        return '🌇';
      case 'isha':
        return '🌙';
      default:
        return '🕌';
    }
  }
}
