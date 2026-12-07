import 'dart:async';

import 'package:flutter/material.dart';
import 'package:adhan_dart/adhan_dart.dart';
import 'package:geolocator/geolocator.dart';
import 'package:geocoding/geocoding.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../../core/models/saved_location_snapshot.dart';
import '../../../core/services/device_time_zone_service.dart';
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
  static const String _locationSnapshotKey = 'saved_location_snapshot_v1';
  static const double _locationUpdateThresholdKm = 5.0;
  static const Duration _geocodingAttemptTimeout = Duration(seconds: 5);

  static Future<bool>? _permissionRequestInFlight;
  static Future<Position?>? _currentLocationInFlight;
  static Future<Map<String, dynamic>?>? _locationCheckInFlight;
  static Future<Map<String, dynamic>?>? _forcedLocationCheckInFlight;
  static Future<void> _locationWriteTail = Future<void>.value();
  static final Map<String, Future<String?>> _cityNameLookups = {};
  static int _manualLocationGeneration = 0;
  static int _automaticRequestSequence = 0;
  static int _lastCommittedAutomaticRequest = 0;
  static String? _pendingLocationMode;
  static Object? _activeLocationCheckRevisionOrigin;
  static bool _snapshotCommitInProgress = false;
  static bool _snapshotQuarantined = false;
  static final Map<String, PrayerTimesModel> _prayerTimesCache = {};
  static final Map<String, Future<PrayerTimesModel?>>
  _prayerCalculationFlights = {};
  static final ValueNotifier<int> locationRevision = ValueNotifier<int>(0);
  static final ValueNotifier<LocationRevisionChange> locationRevisionChange =
      ValueNotifier<LocationRevisionChange>(
        const LocationRevisionChange(revision: 0),
      );
  static final ValueNotifier<int> timeZoneRevision = ValueNotifier<int>(0);
  static final Set<Future<bool> Function()> _timeZoneRefreshHandlers = {};

  /// Matches Android's five-minute monotonic freshness window. Native fixes
  /// must pass both this wall-clock check and Android's elapsed-realtime age.
  static const Duration nativeFixMaximumAge = Duration(minutes: 5);
  static final Expando<_NativeFixAge> _nativeFixAges = Expando<_NativeFixAge>(
    'native location fix age',
  );

  @visibleForTesting
  static Future<NativeLocationResult?> Function()? lastKnownLocationOverride;
  @visibleForTesting
  static Future<Position?> Function()? currentLocationOverride;
  @visibleForTesting
  static Future<NativeLocationResult?> Function()?
  nativeCurrentLocationOverride;
  @visibleForTesting
  static Future<Position?> Function()? locationFallbackOverride;
  @visibleForTesting
  static Future<bool> Function()? locationPermissionOverride;
  @visibleForTesting
  static Future<String?> Function(double latitude, double longitude)?
  cityNameOverride;
  @visibleForTesting
  static Future<bool> Function(String key, String value)?
  locationSnapshotWriteOverride;
  @visibleForTesting
  static Future<void> Function()? locationSnapshotReloadOverride;
  @visibleForTesting
  static Future<PrayerTimesModel?> Function({
    required double latitude,
    required double longitude,
    required DateTime localDate,
  })?
  prayerCalculationOverride;

  /// Starts an explicitly managed automatic lookup and returns its commit
  /// token. A later manual selection invalidates the token; a later successful
  /// automatic request supersedes it only after that request commits.
  static LocationUpdateToken beginAutomaticLocationUpdate() =>
      LocationUpdateToken._(
        ++_automaticRequestSequence,
        _manualLocationGeneration,
      );

  @visibleForTesting
  static void resetLocationStateForTesting() {
    _permissionRequestInFlight = null;
    _currentLocationInFlight = null;
    _locationCheckInFlight = null;
    _forcedLocationCheckInFlight = null;
    _locationWriteTail = Future<void>.value();
    _cityNameLookups.clear();
    _manualLocationGeneration = 0;
    _automaticRequestSequence = 0;
    _lastCommittedAutomaticRequest = 0;
    _pendingLocationMode = null;
    _activeLocationCheckRevisionOrigin = null;
    _snapshotCommitInProgress = false;
    _snapshotQuarantined = false;
    _prayerTimesCache.clear();
    _prayerCalculationFlights.clear();
    locationRevisionChange.value = LocationRevisionChange(
      revision: locationRevision.value,
    );
    timeZoneRevision.value = 0;
    _timeZoneRefreshHandlers.clear();
    _lastFailedGpsAttempt = null;
    lastKnownLocationOverride = null;
    currentLocationOverride = null;
    nativeCurrentLocationOverride = null;
    locationFallbackOverride = null;
    locationPermissionOverride = null;
    cityNameOverride = null;
    locationSnapshotWriteOverride = null;
    locationSnapshotReloadOverride = null;
    prayerCalculationOverride = null;
  }

  static Future<bool> isManualLocation() async {
    if (_pendingLocationMode != null) {
      return _pendingLocationMode == 'fixed';
    }
    final state = await readLocationSnapshotState();
    if (_pendingLocationMode != null) {
      return _pendingLocationMode == 'fixed';
    }
    return state.kind == LocationSnapshotStateKind.fixed ||
        state.kind == LocationSnapshotStateKind.invalid ||
        state.kind == LocationSnapshotStateKind.quarantined;
  }

  static Future<LocationSnapshotStateKind> getLocationModeState() async =>
      (await readLocationSnapshotState()).kind;

  static Future<LocationSnapshotRead> readLocationSnapshotState() async {
    if (_snapshotCommitInProgress) {
      return const LocationSnapshotRead.quarantined();
    }
    var prefs = await SharedPreferences.getInstance();
    if (_snapshotQuarantined) {
      try {
        await _reloadLocationPreferences(prefs);
        prefs = await SharedPreferences.getInstance();
        final durableSnapshot = _readValidAuthoritativeSnapshot(prefs);
        if (durableSnapshot == null) {
          return const LocationSnapshotRead.quarantined();
        }
        _snapshotQuarantined = false;
        return _stateForSnapshot(durableSnapshot);
      } catch (error) {
        debugPrint(
          'Saved location remains quarantined after reload failure: $error',
        );
        return const LocationSnapshotRead.quarantined();
      }
    }
    if (!prefs.containsKey(_locationSnapshotKey)) {
      return const LocationSnapshotRead.absent();
    }
    final rawSnapshot = prefs.get(_locationSnapshotKey);
    if (rawSnapshot is! String) {
      return const LocationSnapshotRead.invalid();
    }
    final snapshot = SavedLocationSnapshot.decode(rawSnapshot);
    if (snapshot == null || !_isValidSnapshot(snapshot)) {
      return const LocationSnapshotRead.invalid();
    }
    return _stateForSnapshot(snapshot);
  }

  static LocationSnapshotRead _stateForSnapshot(
    SavedLocationSnapshot snapshot,
  ) => snapshot.isManual
      ? LocationSnapshotRead.fixed(snapshot)
      : LocationSnapshotRead.automatic(snapshot);

  static SavedLocationSnapshot? _readValidAuthoritativeSnapshot(
    SharedPreferences prefs,
  ) {
    if (!prefs.containsKey(_locationSnapshotKey)) return null;
    final raw = prefs.get(_locationSnapshotKey);
    if (raw is! String) return null;
    final snapshot = SavedLocationSnapshot.decode(raw);
    if (snapshot == null || !_isValidSnapshot(snapshot)) return null;
    return snapshot;
  }

  static void _notifyLocationChanged({Object? revisionOrigin}) {
    _prayerTimesCache.clear();
    locationRevision.value++;
    locationRevisionChange.value = LocationRevisionChange(
      revision: locationRevision.value,
      origin: revisionOrigin,
    );
  }

  static VoidCallback registerTimeZoneRefreshHandler(
    Future<bool> Function() handler,
  ) {
    _timeZoneRefreshHandlers.add(handler);
    return () => _timeZoneRefreshHandlers.remove(handler);
  }

  static Future<bool> notifyTimeZoneChanged() async {
    _prayerTimesCache.clear();
    timeZoneRevision.value++;
    final handlers = List<Future<bool> Function()>.of(_timeZoneRefreshHandlers);
    if (handlers.isEmpty) return true;
    try {
      final results = await Future.wait(handlers.map((handler) => handler()));
      return results.every((succeeded) => succeeded);
    } catch (error) {
      debugPrint('Timezone prayer-time refresh failed: $error');
      return false;
    }
  }

  /// Opaque origin shared by every caller awaiting the current location check.
  static Object? get activeLocationCheckRevisionOrigin =>
      _activeLocationCheckRevisionOrigin;

  static Future<void> setManualLocation({
    required double latitude,
    required double longitude,
    required String city,
  }) async {
    // Increment synchronously so every older automatic lookup is invalidated
    // before this method's first asynchronous preference operation.
    final generation = ++_manualLocationGeneration;
    _pendingLocationMode = 'fixed';
    try {
      await _serializeLocationWrite(() async {
        if (generation != _manualLocationGeneration) return;
        final snapshot = SavedLocationSnapshot(
          latitude: latitude,
          longitude: longitude,
          city: city,
          source: 'manual',
          mode: 'fixed',
          checkedAtMillis: DateTime.now().millisecondsSinceEpoch,
        );
        if (!_isValidSnapshot(snapshot)) {
          throw ArgumentError('Invalid saved location snapshot.');
        }
        if (generation != _manualLocationGeneration ||
            !await _commitSnapshot(snapshot)) {
          throw StateError('Could not save the selected location.');
        }
        if (generation != _manualLocationGeneration) return;
        await _writeLegacyMirrors(snapshot);
        if (generation == _manualLocationGeneration) _notifyLocationChanged();
        debugPrint('✅ تم تعيين موقع يدوي: $city');
      });
    } finally {
      if (generation == _manualLocationGeneration) _pendingLocationMode = null;
    }
  }

  static Future<Map<String, dynamic>?> clearManualLocation() async {
    final generation = ++_manualLocationGeneration;
    _pendingLocationMode = 'automatic';
    try {
      final loadedState = await readLocationSnapshotState();
      if (loadedState.kind == LocationSnapshotStateKind.invalid ||
          loadedState.kind == LocationSnapshotStateKind.quarantined) {
        throw StateError('Saved location state is unavailable.');
      }
      var modeCommitted = false;
      await _serializeLocationWrite(() async {
        if (generation != _manualLocationGeneration) return;
        final prefs = await SharedPreferences.getInstance();
        final snapshot = _readStoredSnapshot(prefs);
        if (snapshot == null) {
          if (_snapshotQuarantined || prefs.containsKey(_locationSnapshotKey)) {
            throw StateError('Saved location is unavailable; try again later.');
          }
          modeCommitted = true;
          return;
        }
        final updated = snapshot.copyWith(mode: 'automatic');
        if (!await _commitSnapshot(updated)) {
          throw StateError('Could not switch to Automatic Location.');
        }
        modeCommitted = true;
        if (generation != _manualLocationGeneration) return;
        await _writeLegacyMirrors(updated);
      });

      if (!modeCommitted || generation != _manualLocationGeneration) {
        return getSavedLocation();
      }

      // Older operations are invalidated synchronously above. Let their shared
      // flight finish before starting one forced automatic check.
      final previousFlight = _locationCheckInFlight;
      if (previousFlight != null) await previousFlight;
      if (generation != _manualLocationGeneration) return getSavedLocation();
      return _forceLocationCheck();
    } finally {
      if (generation == _manualLocationGeneration) _pendingLocationMode = null;
    }
  }

  static Future<bool> requestLocationPermission() {
    final inFlight = _permissionRequestInFlight;
    if (inFlight != null) return inFlight;

    final completer = Completer<bool>();
    final shared = completer.future;
    _permissionRequestInFlight = shared;
    unawaited(() async {
      try {
        completer.complete(await _requestLocationPermission());
      } catch (error, stackTrace) {
        completer.completeError(error, stackTrace);
      } finally {
        if (identical(_permissionRequestInFlight, shared)) {
          _permissionRequestInFlight = null;
        }
      }
    }());
    return shared;
  }

  static Future<bool> _requestLocationPermission() async {
    final override = locationPermissionOverride;
    if (override != null) return override();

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
    }
  }

  static DateTime? _lastFailedGpsAttempt;
  static const Duration _gpsRetryCooldown = Duration(minutes: 3);

  static Future<Position?> getCurrentLocation() {
    final inFlight = _currentLocationInFlight;
    if (inFlight != null) return inFlight;

    final completer = Completer<Position?>();
    final shared = completer.future;
    _currentLocationInFlight = shared;
    final generation = _manualLocationGeneration;
    unawaited(() async {
      try {
        final state = await readLocationSnapshotState();
        if (_pendingLocationMode == 'fixed' ||
            (_pendingLocationMode != 'automatic' &&
                state.kind == LocationSnapshotStateKind.fixed) ||
            state.kind == LocationSnapshotStateKind.invalid ||
            state.kind == LocationSnapshotStateKind.quarantined) {
          completer.complete(null);
        } else {
          completer.complete(await _acquireCurrentLocation(generation));
        }
      } catch (error, stackTrace) {
        completer.completeError(error, stackTrace);
      } finally {
        if (identical(_currentLocationInFlight, shared)) {
          _currentLocationInFlight = null;
        }
      }
    }());
    return shared;
  }

  static Future<Position?> _acquireCurrentLocation(int generation) async {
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
      if (!await _automaticLookupPermitted(generation)) return null;

      // المحاولة 0: استخدام الكود الأصلي (LocationManager مباشرة بدون GMS)
      final nativeResult =
          await (nativeCurrentLocationOverride?.call() ??
              NativeLocationService.getCurrentLocation());
      if (nativeResult != null) {
        final position = _positionFromNativeResult(nativeResult);
        if (position != null) {
          if (!await _automaticLookupPermitted(generation)) return null;
          debugPrint(
            '✅ تم الحصول على الموقع عبر الكود الأصلي (Native LocationManager)',
          );
          return position;
        }
        debugPrint('⚠️ نتيجة Native Location قديمة أو غير صالحة، تجاهلها');
      }

      if (!await _automaticLookupPermitted(generation)) return null;

      final fallbackOverride = locationFallbackOverride;
      if (fallbackOverride != null) return await fallbackOverride();

      // المحاولة 1: استخدام آخر موقع معروف (سريع ولا يحتاج GPS)
      try {
        final position = await Geolocator.getLastKnownPosition(
          forceAndroidLocationManager: true,
        );
        if (position != null && _isPositionCurrent(position)) {
          debugPrint('✅ تم الحصول على آخر موقع معروف');
          return position;
        }
        if (position != null) debugPrint('⚠️ تم تجاهل آخر موقع معروف قديم');
      } catch (e) {
        debugPrint('⚠️ فشل الحصول على آخر موقع معروف: $e');
      }

      if (!await _automaticLookupPermitted(generation)) return null;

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

      if (!await _automaticLookupPermitted(generation)) return null;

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

      if (position != null && !_isPositionCurrent(position)) {
        debugPrint('⚠️ تم تجاهل موقع غير صالح أو أقدم من الحد المسموح');
        position = null;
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

  static Position? _positionFromNativeResult(NativeLocationResult result) {
    final timestamp = result.timestamp;
    final now = DateTime.now();
    final wallAge = timestamp == null ? null : now.difference(timestamp);
    if (!_areCoordinatesValid(result.latitude, result.longitude) ||
        timestamp == null ||
        timestamp.millisecondsSinceEpoch <= 0 ||
        wallAge == null ||
        wallAge.isNegative ||
        wallAge > nativeFixMaximumAge ||
        result.elapsedAgeMillis < 0 ||
        result.elapsedAgeMillis > nativeFixMaximumAge.inMilliseconds) {
      return null;
    }

    final position = Position(
      latitude: result.latitude,
      longitude: result.longitude,
      accuracy: result.accuracy,
      altitude: 0.0,
      altitudeAccuracy: 0.0,
      heading: 0.0,
      headingAccuracy: 0.0,
      speed: 0.0,
      speedAccuracy: 0.0,
      timestamp: timestamp,
    );
    _nativeFixAges[position] = _NativeFixAge(
      initialAgeMillis: result.elapsedAgeMillis,
      elapsed: Stopwatch()..start(),
    );
    return position;
  }

  static bool _isPositionCurrent(Position position) {
    if (!_areCoordinatesValid(position.latitude, position.longitude)) {
      return false;
    }
    final age = DateTime.now().difference(position.timestamp);
    if (age.isNegative || age > nativeFixMaximumAge) return false;

    final nativeAge = _nativeFixAges[position];
    if (nativeAge == null) return true;
    final elapsedAge =
        nativeAge.initialAgeMillis + nativeAge.elapsed.elapsedMilliseconds;
    return elapsedAge >= 0 && elapsedAge <= nativeFixMaximumAge.inMilliseconds;
  }

  static bool _areCoordinatesValid(double latitude, double longitude) =>
      latitude.isFinite &&
      latitude >= -90 &&
      latitude <= 90 &&
      longitude.isFinite &&
      longitude >= -180 &&
      longitude <= 180;

  static Future<String?> getCityName(
    double latitude,
    double longitude, {
    LocationUpdateToken? automaticUpdateToken,
  }) {
    final key = '$latitude,$longitude';
    final inFlight = _cityNameLookups[key];
    if (inFlight != null) return inFlight;

    final completer = Completer<String?>();
    final shared = completer.future;
    _cityNameLookups[key] = shared;
    unawaited(() async {
      try {
        completer.complete(
          await _lookupCityName(
            latitude,
            longitude,
            automaticUpdateToken: automaticUpdateToken,
          ),
        );
      } catch (error, stackTrace) {
        completer.completeError(error, stackTrace);
      } finally {
        if (identical(_cityNameLookups[key], shared)) {
          _cityNameLookups.remove(key);
        }
      }
    }());
    return shared;
  }

  static Future<String?> _lookupCityName(
    double latitude,
    double longitude, {
    LocationUpdateToken? automaticUpdateToken,
  }) async {
    if (automaticUpdateToken != null &&
        !await canContinueAutomaticLocationUpdate(automaticUpdateToken)) {
      return null;
    }
    final override = cityNameOverride;
    if (override != null) return override(latitude, longitude);

    try {
      List<Placemark> placemarks = await placemarkFromCoordinates(
        latitude,
        longitude,
      ).timeout(_geocodingAttemptTimeout);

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
      return await _getCityNameFallback(
        latitude,
        longitude,
        automaticUpdateToken: automaticUpdateToken,
      );
    } catch (e) {
      debugPrint('خطأ في الحصول على اسم المدينة: $e');
      return await _getCityNameFallback(
        latitude,
        longitude,
        automaticUpdateToken: automaticUpdateToken,
      );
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

  static Future<String?> _getCityNameFallback(
    double lat,
    double lon, {
    LocationUpdateToken? automaticUpdateToken,
  }) async {
    try {
      // انتظر شوية وجرب تاني
      await Future.delayed(const Duration(milliseconds: 500));
      if (automaticUpdateToken != null &&
          !await canContinueAutomaticLocationUpdate(automaticUpdateToken)) {
        return null;
      }

      List<Placemark> placemarks = await placemarkFromCoordinates(
        lat,
        lon,
      ).timeout(_geocodingAttemptTimeout);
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

  static Future<bool> saveLocation(
    Position position,
    String city, {
    required LocationUpdateToken expectedGeneration,
  }) async {
    return _saveAutomaticLocation(position, city, expectedGeneration);
  }

  static Future<bool> canContinueAutomaticLocationUpdate(
    LocationUpdateToken token,
  ) async {
    if (token._manualGeneration != _manualLocationGeneration) return false;
    return _automaticLookupPermitted(token._manualGeneration);
  }

  static Future<bool> _saveAutomaticLocation(
    Position position,
    String city,
    LocationUpdateToken token, {
    Object? revisionOrigin,
  }) async {
    try {
      if (!_isPositionCurrent(position)) return false;
      return await _serializeLocationWrite(() async {
        if (!_isAutomaticTokenCurrent(token) || !_isPositionCurrent(position)) {
          return false;
        }
        final prefs = await SharedPreferences.getInstance();
        final current = _readStoredSnapshot(prefs);
        if (_snapshotQuarantined ||
            _snapshotCommitInProgress ||
            (prefs.containsKey(_locationSnapshotKey) && current == null)) {
          return false;
        }
        // Recheck provenance immediately before the single authoritative write.
        if (!_isAutomaticTokenCurrent(token) ||
            current?.isManual == true ||
            !_isPositionCurrent(position)) {
          return false;
        }
        final snapshot = SavedLocationSnapshot(
          latitude: position.latitude,
          longitude: position.longitude,
          city: city,
          source: 'gps',
          mode: 'automatic',
          checkedAtMillis: DateTime.now().millisecondsSinceEpoch,
        );
        final meaningfulChange =
            current == null ||
            Geolocator.distanceBetween(
                  current.latitude,
                  current.longitude,
                  snapshot.latitude,
                  snapshot.longitude,
                ) >
                _locationUpdateThresholdKm * 1000;
        if (!_isValidSnapshot(snapshot) || !await _commitSnapshot(snapshot)) {
          return false;
        }
        if (!_isAutomaticTokenCurrent(token)) return false;
        await _writeLegacyMirrors(snapshot);
        if (!_isAutomaticTokenCurrent(token)) return false;
        _lastCommittedAutomaticRequest = token._requestId;
        if (meaningfulChange) {
          _notifyLocationChanged(revisionOrigin: revisionOrigin);
        }
        debugPrint('✅ تم حفظ الموقع: $city');
        return true;
      });
    } catch (e) {
      debugPrint('خطأ في حفظ الموقع: $e');
      return false;
    }
  }

  // مدة صلاحية الموقع المحفوظ = 5 دقائق
  static const int _locationCacheMinutes = 5;

  static Future<Map<String, dynamic>?> getSavedLocation() async {
    try {
      final snapshot = await _loadLocationSnapshot();
      if (snapshot == null) return null;
      final checkedAt = DateTime.fromMillisecondsSinceEpoch(
        snapshot.checkedAtMillis,
      );
      final age = DateTime.now().difference(checkedAt);
      debugPrint('⏱️ آخر تحقق من الموقع: منذ ${age.inMinutes} دقيقة');
      return {
        'latitude': snapshot.latitude,
        'longitude': snapshot.longitude,
        'city': snapshot.city,
        'source': snapshot.source,
        'mode': snapshot.mode,
        'isManual': snapshot.isManual,
        'isFresh': !age.isNegative && age.inMinutes < _locationCacheMinutes,
      };
    } catch (e) {
      debugPrint('خطأ في استرجاع الموقع المحفوظ: $e');
      return null;
    }
  }

  static Future<SavedLocationSnapshot?> _loadLocationSnapshot() async {
    final state = await readLocationSnapshotState();
    if (state.kind == LocationSnapshotStateKind.automatic ||
        state.kind == LocationSnapshotStateKind.fixed) {
      return state.snapshot;
    }
    // Legacy keys have no shared generation marker, so even a complete-looking
    // set may combine values from separate interrupted writes. Never migrate it.
    return null;
  }

  static SavedLocationSnapshot? _readStoredSnapshot(SharedPreferences prefs) {
    if (_snapshotCommitInProgress || _snapshotQuarantined) return null;
    return SavedLocationSnapshot.decode(prefs.getString(_locationSnapshotKey));
  }

  static bool _isValidSnapshot(SavedLocationSnapshot snapshot) =>
      snapshot.latitude.isFinite &&
      snapshot.latitude >= -90 &&
      snapshot.latitude <= 90 &&
      snapshot.longitude.isFinite &&
      snapshot.longitude >= -180 &&
      snapshot.longitude <= 180 &&
      snapshot.city.trim().isNotEmpty &&
      SavedLocationSnapshot.validSources.contains(snapshot.source) &&
      SavedLocationSnapshot.validModes.contains(snapshot.mode) &&
      snapshot.checkedAtMillis >= 0;

  static Future<bool> _commitSnapshot(SavedLocationSnapshot snapshot) async {
    if (!_isValidSnapshot(snapshot)) return false;
    final encoded = snapshot.encode();
    final override = locationSnapshotWriteOverride;
    _snapshotCommitInProgress = true;
    _snapshotQuarantined = true;
    var saved = false;
    try {
      final prefs = override == null
          ? await SharedPreferences.getInstance()
          : null;
      saved = override == null
          ? await prefs!.setString(_locationSnapshotKey, encoded)
          : await override(_locationSnapshotKey, encoded);
    } catch (error) {
      debugPrint('Could not commit saved location snapshot: $error');
    }
    if (saved) {
      _snapshotQuarantined = false;
      _snapshotCommitInProgress = false;
      return true;
    }

    // SharedPreferences updates its in-memory cache before awaiting the native
    // write. Keep reads quarantined unless a reload proves the cache is durable.
    try {
      final prefs = await SharedPreferences.getInstance();
      await _reloadLocationPreferences(prefs);
      final reloadedPrefs = await SharedPreferences.getInstance();
      _snapshotQuarantined =
          _readValidAuthoritativeSnapshot(reloadedPrefs) == null;
    } catch (error) {
      _snapshotQuarantined = true;
      debugPrint('Could not reload saved location after failed commit: $error');
    } finally {
      _snapshotCommitInProgress = false;
    }
    return false;
  }

  static Future<void> _reloadLocationPreferences(
    SharedPreferences prefs,
  ) async {
    final override = locationSnapshotReloadOverride;
    if (override == null) {
      await prefs.reload();
    } else {
      await override();
    }
  }

  static Future<void> _writeLegacyMirrors(
    SavedLocationSnapshot snapshot,
  ) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setDouble(_latKey, snapshot.latitude);
      await prefs.setDouble(_lonKey, snapshot.longitude);
      await prefs.setString(_cityKey, snapshot.city);
      await prefs.setBool(_manualLocationKey, snapshot.isManual);
      await prefs.setBool(_savedLocationIsUserKey, true);
      await prefs.setInt(_lastLocationCheckKey, snapshot.checkedAtMillis);
    } catch (error) {
      // Compatibility keys are mirrors only; the snapshot is authoritative.
      debugPrint('Could not update legacy location mirrors: $error');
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

  static Future<Map<String, dynamic>?> checkAndUpdateLocation() =>
      _startLocationCheck(forceRefresh: false);

  static Future<Map<String, dynamic>?> _forceLocationCheck() {
    final inFlight = _forcedLocationCheckInFlight;
    if (inFlight != null) return inFlight;

    final completer = Completer<Map<String, dynamic>?>();
    final shared = completer.future;
    _forcedLocationCheckInFlight = shared;
    unawaited(() async {
      try {
        while (_locationCheckInFlight != null) {
          await _locationCheckInFlight;
        }
        completer.complete(await _startLocationCheck(forceRefresh: true));
      } catch (error, stackTrace) {
        completer.completeError(error, stackTrace);
      } finally {
        if (identical(_forcedLocationCheckInFlight, shared)) {
          _forcedLocationCheckInFlight = null;
        }
      }
    }());
    return shared;
  }

  static Future<Map<String, dynamic>?> _startLocationCheck({
    required bool forceRefresh,
  }) {
    final inFlight = _locationCheckInFlight;
    if (inFlight != null) return inFlight;

    final manualGeneration = _manualLocationGeneration;
    final revisionOrigin = Object();
    _activeLocationCheckRevisionOrigin = revisionOrigin;
    final completer = Completer<Map<String, dynamic>?>();
    final shared = completer.future;
    _locationCheckInFlight = shared;
    unawaited(() async {
      try {
        completer.complete(
          await _checkAndUpdateLocation(
            manualGeneration,
            forceRefresh: forceRefresh,
            revisionOrigin: revisionOrigin,
          ),
        );
      } catch (error, stackTrace) {
        completer.completeError(error, stackTrace);
      } finally {
        if (identical(_locationCheckInFlight, shared)) {
          _locationCheckInFlight = null;
          if (identical(_activeLocationCheckRevisionOrigin, revisionOrigin)) {
            _activeLocationCheckRevisionOrigin = null;
          }
        }
      }
    }());
    return shared;
  }

  static Future<Map<String, dynamic>?> _checkAndUpdateLocation(
    int manualGeneration, {
    required bool forceRefresh,
    required Object revisionOrigin,
  }) async {
    try {
      final initialState = await readLocationSnapshotState();
      final modeOverride = _pendingLocationMode;
      if (modeOverride == 'fixed' ||
          (modeOverride == null &&
              initialState.kind == LocationSnapshotStateKind.fixed)) {
        debugPrint('✅ موقع يدوي، استخدام المحفوظ');
        final savedLocation = await getSavedLocation();
        if (savedLocation == null) return null;
        return _resultForGeneration({
          ...savedLocation,
          'locationRefreshed': false,
        }, manualGeneration);
      }
      if (initialState.kind == LocationSnapshotStateKind.invalid ||
          initialState.kind == LocationSnapshotStateKind.quarantined) {
        return null;
      }
      if (manualGeneration != _manualLocationGeneration) {
        return _latestLocationAfterInvalidation();
      }

      final savedLocation = initialState.snapshot == null
          ? null
          : await getSavedLocation();
      if (manualGeneration != _manualLocationGeneration) {
        return _latestLocationAfterInvalidation();
      }
      final bool savedIsFresh = savedLocation?['isFresh'] == true;
      final bool isFirstLaunch = savedLocation == null;

      if (savedIsFresh && !forceRefresh) {
        debugPrint('✅ الموقع المحفوظ حديث، لا حاجة للتحديث');
        return _resultForGeneration(savedLocation, manualGeneration);
      }

      if (!forceRefresh &&
          !isFirstLaunch &&
          _lastFailedGpsAttempt != null &&
          DateTime.now().difference(_lastFailedGpsAttempt!) <
              _gpsRetryCooldown) {
        debugPrint('⏳ GPS في فترة تهدئة، استخدام الموقع المحفوظ');
        return _resultForGeneration(savedLocation, manualGeneration);
      }

      debugPrint(
        '🔄 الموقع قديم أو غير موجود، جاري التحقق من الموقع الحالي...',
      );

      final token = beginAutomaticLocationUpdate();
      if (manualGeneration != _manualLocationGeneration) {
        return _latestLocationAfterInvalidation();
      }

      if (isFirstLaunch) {
        if (!await _automaticLookupPermitted(token._manualGeneration)) {
          return null;
        }
        final lastKnownResult =
            await (lastKnownLocationOverride?.call() ??
                NativeLocationService.getLastKnownLocation());
        final lastKnown = lastKnownResult == null
            ? null
            : _positionFromNativeResult(lastKnownResult);
        if (token._manualGeneration != _manualLocationGeneration) {
          return _latestLocationAfterInvalidation();
        }
        if (lastKnown != null) {
          debugPrint('✅ تم الحصول على آخر موقع معروف عبر Native Location');
          if (!await canContinueAutomaticLocationUpdate(token)) return null;
          final cityName = await getCityName(
            lastKnown.latitude,
            lastKnown.longitude,
            automaticUpdateToken: token,
          );
          if (token._manualGeneration != _manualLocationGeneration) {
            return _latestLocationAfterInvalidation();
          }
          final finalCity = cityName ?? 'موقعك الحالي';
          final saved = await _saveAutomaticLocation(
            lastKnown,
            finalCity,
            token,
            revisionOrigin: revisionOrigin,
          );
          if (!saved) return _latestLocationAfterInvalidation();
          return _resultForGeneration({
            'latitude': lastKnown.latitude,
            'longitude': lastKnown.longitude,
            'city': finalCity,
          }, token._manualGeneration);
        }
      }

      if (!await _automaticLookupPermitted(token._manualGeneration)) {
        return null;
      }
      final currentPosition = await getCurrentLocation();
      if (token._manualGeneration != _manualLocationGeneration) {
        return _latestLocationAfterInvalidation();
      }

      if (currentPosition == null) {
        debugPrint('⚠️ لا يمكن الحصول على الموقع الحالي');
        _lastFailedGpsAttempt = DateTime.now();
        if (isFirstLaunch) {
          debugPrint('📍 أول تشغيل، استخدام الموقع الافتراضي: $_defaultCity');
          return _resultForGeneration({
            ...locationAfterLookupFailure(),
            'locationRefreshed': false,
          }, token._manualGeneration);
        }
        return _resultForGeneration({
          ...locationAfterLookupFailure(savedLocation: savedLocation),
          'locationRefreshed': false,
        }, token._manualGeneration);
      }

      if (!await canContinueAutomaticLocationUpdate(token)) return null;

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
          await _writeLastLocationCheck(token._manualGeneration);
          if (token._manualGeneration != _manualLocationGeneration) {
            return _latestLocationAfterInvalidation();
          }

          if (savedLocation['city'] == 'موقعك الحالي') {
            if (!await canContinueAutomaticLocationUpdate(token)) return null;
            final cityName = await getCityName(
              currentPosition.latitude,
              currentPosition.longitude,
              automaticUpdateToken: token,
            );
            if (token._manualGeneration != _manualLocationGeneration) {
              return _latestLocationAfterInvalidation();
            }
            if (cityName != null && cityName.isNotEmpty) {
              final citySaved = await _writeCityIfCurrent(
                cityName,
                token._manualGeneration,
              );
              if (!citySaved) return _latestLocationAfterInvalidation();
              return _resultForGeneration({
                ...savedLocation,
                'city': cityName,
              }, token._manualGeneration);
            }
          }

          return _resultForGeneration({
            ...savedLocation,
            'locationRefreshed': true,
          }, token._manualGeneration);
        }
      }

      // موقع جديد أو تغيّر بشكل كبير
      debugPrint('🔄 الموقع تغيّر، جاري التحديث...');
      if (!await canContinueAutomaticLocationUpdate(token)) return null;
      final cityName = await getCityName(
        currentPosition.latitude,
        currentPosition.longitude,
        automaticUpdateToken: token,
      );
      if (token._manualGeneration != _manualLocationGeneration) {
        return _latestLocationAfterInvalidation();
      }

      var finalCity = cityName;
      if (finalCity == null) {
        if (!await canContinueAutomaticLocationUpdate(token)) return null;
        finalCity = await _getAdminAreaName(
          currentPosition.latitude,
          currentPosition.longitude,
        );
      }
      finalCity ??= 'موقعك الحالي';

      final saved = await _saveAutomaticLocation(
        currentPosition,
        finalCity,
        token,
        revisionOrigin: revisionOrigin,
      );
      if (!saved) return _latestLocationAfterInvalidation();

      return _resultForGeneration({
        'latitude': currentPosition.latitude,
        'longitude': currentPosition.longitude,
        'city': finalCity,
        'locationRefreshed': true,
      }, token._manualGeneration);
    } catch (e) {
      debugPrint('خطأ في checkAndUpdateLocation: $e');
      final saved = await getSavedLocation();
      return _resultForGeneration({
        ...locationAfterLookupFailure(savedLocation: saved),
        'locationRefreshed': false,
      }, manualGeneration);
    }
  }

  static Future<bool> _automaticLookupPermitted(int generation) async {
    if (generation != _manualLocationGeneration ||
        _pendingLocationMode == 'fixed') {
      return false;
    }
    final state = await readLocationSnapshotState();
    if (generation != _manualLocationGeneration ||
        _pendingLocationMode == 'fixed' ||
        state.kind == LocationSnapshotStateKind.invalid ||
        state.kind == LocationSnapshotStateKind.quarantined) {
      return false;
    }
    if (_pendingLocationMode == 'automatic') return true;
    return state.allowsAutomaticLookup;
  }

  static Future<T> _serializeLocationWrite<T>(Future<T> Function() write) {
    final previous = _locationWriteTail;
    final release = Completer<void>();
    _locationWriteTail = release.future;
    return () async {
      await previous;
      try {
        return await write();
      } finally {
        release.complete();
      }
    }();
  }

  static Future<Map<String, dynamic>?> _resultForGeneration(
    Map<String, dynamic>? result,
    int generation,
  ) async {
    if (generation == _manualLocationGeneration) return result;
    return _latestLocationAfterInvalidation();
  }

  static Future<Map<String, dynamic>?>
  _latestLocationAfterInvalidation() async {
    // Manual writes are queued synchronously when selected; wait for them so a
    // stale GPS caller returns the winning user selection rather than old data.
    while (true) {
      final generation = _manualLocationGeneration;
      final writes = _locationWriteTail;
      await writes;
      final state = await readLocationSnapshotState();
      if (state.kind == LocationSnapshotStateKind.invalid ||
          state.kind == LocationSnapshotStateKind.quarantined) {
        return null;
      }
      final saved = state.snapshot == null ? null : await getSavedLocation();
      if (generation == _manualLocationGeneration &&
          identical(writes, _locationWriteTail)) {
        return locationAfterLookupFailure(savedLocation: saved);
      }
    }
  }

  static Future<void> _writeLastLocationCheck(int generation) async {
    await _serializeLocationWrite(() async {
      if (generation != _manualLocationGeneration) return;
      final prefs = await SharedPreferences.getInstance();
      final snapshot = _readStoredSnapshot(prefs);
      if (generation != _manualLocationGeneration || snapshot == null) return;
      final updated = snapshot.copyWith(
        checkedAtMillis: DateTime.now().millisecondsSinceEpoch,
      );
      if (!await _commitSnapshot(updated)) {
        throw StateError('Could not update saved location timestamp.');
      }
      if (generation != _manualLocationGeneration) return;
      await _writeLegacyMirrors(updated);
    });
  }

  static Future<bool> _writeCityIfCurrent(String city, int generation) async {
    return _serializeLocationWrite(() async {
      if (generation != _manualLocationGeneration) return false;
      final prefs = await SharedPreferences.getInstance();
      final snapshot = _readStoredSnapshot(prefs);
      if (generation != _manualLocationGeneration || snapshot == null) {
        return false;
      }
      final updated = snapshot.copyWith(city: city);
      if (!await _commitSnapshot(updated)) return false;
      if (generation != _manualLocationGeneration) return false;
      await _writeLegacyMirrors(updated);
      if (generation != _manualLocationGeneration) return false;
      return true;
    });
  }

  static bool _isAutomaticTokenCurrent(LocationUpdateToken token) =>
      token._manualGeneration == _manualLocationGeneration &&
      token._requestId >= _lastCommittedAutomaticRequest;

  // جلب اسم المحافظة كـ fallback أخير
  static Future<String?> _getAdminAreaName(double lat, double lon) async {
    try {
      final placemarks = await placemarkFromCoordinates(
        lat,
        lon,
      ).timeout(_geocodingAttemptTimeout);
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
    final timezone = await DeviceTimeZoneService.current();
    final now = DateTime.now();
    final date = DateTime(now.year, now.month, now.day);
    final key = _prayerCalculationCacheKey(
      date: date,
      latitude: latitude,
      longitude: longitude,
      timezoneKeySegment: timezone.keySegment,
    );
    final cached = _prayerTimesCache[key];
    final Future<PrayerTimesModel?> modelFuture;
    if (cached != null &&
        cached.nextPrayerTime != null &&
        DateTime.now().isBefore(cached.nextPrayerTime!)) {
      modelFuture = Future.value(cached);
    } else {
      _prayerTimesCache.remove(key);
      final active = _prayerCalculationFlights[key];
      if (active != null) {
        modelFuture = active;
      } else {
        final operation = _calculatePrayerTimes(
          latitude: latitude,
          longitude: longitude,
          localDate: date,
          cacheKey: key,
        );
        _prayerCalculationFlights[key] = operation;
        modelFuture = operation.whenComplete(() {
          if (identical(_prayerCalculationFlights[key], operation)) {
            _prayerCalculationFlights.remove(key);
          }
        });
      }
    }

    if (!scheduleNotifications) return modelFuture;
    return modelFuture.then((model) async {
      if (model != null) {
        await _scheduleNotificationsIfNeeded(
          coalescingKey:
              await NotificationService.locationRevisionCoalescingKey(
                revision: locationRevision.value,
              ),
        );
      }
      return model;
    });
  }

  static Future<PrayerTimesModel?> _calculatePrayerTimes({
    required double latitude,
    required double longitude,
    required DateTime localDate,
    required String cacheKey,
  }) async {
    try {
      debugPrint('📅 التاريخ المستخدم: $localDate');
      debugPrint('🕐 الوقت الحالي: ${DateTime.now()}');

      final override = prayerCalculationOverride;
      final model = override == null
          ? PrayerTimesCalculator.calculate(
              latitude: latitude,
              longitude: longitude,
              localDate: localDate,
            )
          : await override(
              latitude: latitude,
              longitude: longitude,
              localDate: localDate,
            );
      if (model == null) return null;
      _prayerTimesCache[cacheKey] = model;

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
      return model;
    } catch (e) {
      debugPrint('خطأ في حساب مواقيت الصلاة: $e');
      return null;
    }
  }

  static String _prayerCalculationCacheKey({
    required DateTime date,
    required double latitude,
    required double longitude,
    required String timezoneKeySegment,
  }) =>
      '${date.year}-${date.month}-${date.day}:$latitude,$longitude:$timezoneKeySegment';

  static Future<void> _scheduleNotificationsIfNeeded({
    String? coalescingKey,
  }) async {
    try {
      final result = await NotificationService.reconcilePrayerNotifications(
        coalescingKey: coalescingKey,
      );
      if (!NotificationService.isPrayerReconciliationComplete(result)) {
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

@immutable
class LocationUpdateToken {
  const LocationUpdateToken._(this._requestId, this._manualGeneration);

  final int _requestId;
  final int _manualGeneration;
}

@immutable
class LocationRevisionChange {
  const LocationRevisionChange({required this.revision, this.origin});

  final int revision;
  final Object? origin;
}

class _NativeFixAge {
  const _NativeFixAge({required this.initialAgeMillis, required this.elapsed});

  final int initialAgeMillis;
  final Stopwatch elapsed;
}

enum LocationSnapshotStateKind {
  absent,
  automatic,
  fixed,
  invalid,
  quarantined,
}

class LocationSnapshotRead {
  const LocationSnapshotRead._(this.kind, [this.snapshot]);

  const LocationSnapshotRead.absent()
    : this._(LocationSnapshotStateKind.absent);
  const LocationSnapshotRead.automatic(SavedLocationSnapshot snapshot)
    : this._(LocationSnapshotStateKind.automatic, snapshot);
  const LocationSnapshotRead.fixed(SavedLocationSnapshot snapshot)
    : this._(LocationSnapshotStateKind.fixed, snapshot);
  const LocationSnapshotRead.invalid()
    : this._(LocationSnapshotStateKind.invalid);
  const LocationSnapshotRead.quarantined()
    : this._(LocationSnapshotStateKind.quarantined);

  final LocationSnapshotStateKind kind;
  final SavedLocationSnapshot? snapshot;

  bool get allowsAutomaticLookup =>
      kind == LocationSnapshotStateKind.absent ||
      kind == LocationSnapshotStateKind.automatic;
}
