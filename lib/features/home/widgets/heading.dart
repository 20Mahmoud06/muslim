import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:skeletonizer/skeletonizer.dart';
import '../../hijri_calendar/model/hijri_date_result.dart';
import '../../prayer_times/models/prayer_times_model.dart';
import '../../prayer_times/services/prayer_times_service.dart';
import '../../prayer_times/widgets/location_mode_picker.dart';
import '../../hijri_calendar/services/hijri_date_service.dart';
import 'heading_background.dart';
import 'hijri_date_tile.dart';
import 'next_prayer_label.dart';
import 'countdown_display.dart';
import 'city_selector.dart';
import 'location_fallback.dart';

class Heading extends StatefulWidget {
  const Heading({super.key});

  @override
  State<Heading> createState() => _HeadingState();
}

class _HeadingState extends State<Heading> {
  PrayerTimesModel? _prayerTimes;
  String _countdown = '٠٠:٠٠:٠٠';
  Timer? _countdownTimer;
  HijriDateResult? _hijriDate;
  bool _isLoading = true;
  bool _locationFailed = false;
  bool _refreshFailed = false;
  bool _expiredPrayerRefreshAttempted = false;
  bool _locationReloadRequested = false;
  Future<void>? _loadInFlight;
  Object? _activeLocationRevisionOrigin;
  VoidCallback? _unregisterTimeZoneRefresh;
  String _cityName = 'جاري التحميل...';

  @override
  void initState() {
    super.initState();
    HijriDateService.adjustmentNotifier.addListener(_onAdjustmentChanged);
    PrayerTimesService.locationRevisionChange.addListener(_onLocationChanged);
    _unregisterTimeZoneRefresh =
        PrayerTimesService.registerTimeZoneRefreshHandler(
          _refreshPrayerTimesForTimeZone,
        );
    _loadPrayerTimes();
    _startCountdownTimer();
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadHijriDate());
  }

  void _onAdjustmentChanged() => _loadHijriDate();

  @override
  void dispose() {
    _countdownTimer?.cancel();
    HijriDateService.adjustmentNotifier.removeListener(_onAdjustmentChanged);
    PrayerTimesService.locationRevisionChange.removeListener(
      _onLocationChanged,
    );
    _unregisterTimeZoneRefresh?.call();
    super.dispose();
  }

  Future<void> _loadHijriDate() async {
    final date = await HijriDateService.getCurrentHijriDate();
    if (mounted) setState(() => _hijriDate = date);
  }

  Future<void> _onHijriTap() async {
    await Navigator.pushNamed(context, '/hijri_calendar');
    HijriDateService.clearCache();
    _loadHijriDate();
  }

  String _getNextPrayerNameInArabic() {
    if (_prayerTimes == null) return '...';
    String prayerName = _prayerTimes!.nextPrayer.toLowerCase().replaceAll(
      'after',
      '',
    );
    switch (prayerName) {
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
        return prayerName;
    }
  }

  void _onLocationChanged() {
    if (!mounted) return;
    final change = PrayerTimesService.locationRevisionChange.value;
    if (_loadInFlight != null &&
        _activeLocationRevisionOrigin != null &&
        identical(change.origin, _activeLocationRevisionOrigin)) {
      return;
    }
    if (_isLoading) {
      _locationReloadRequested = true;
    } else {
      _loadPrayerTimes();
    }
  }

  void _drainLocationReload() {
    if (!_locationReloadRequested || !mounted) return;
    _locationReloadRequested = false;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !_isLoading) {
        unawaited(_loadPrayerTimes());
      }
    });
  }

  Future<bool> _refreshPrayerTimesForTimeZone() async {
    if (!mounted) return true;
    try {
      final location = await PrayerTimesService.getSavedLocation();
      if (!mounted) return true;
      if (location == null) return false;
      final locationRevision = PrayerTimesService.locationRevision.value;
      final timeZoneRevision = PrayerTimesService.timeZoneRevision.value;
      final prayerTimes = await PrayerTimesService.calculatePrayerTimes(
        latitude: location['latitude'],
        longitude: location['longitude'],
        scheduleNotifications: false,
      );
      if (!mounted) return true;
      if (prayerTimes == null ||
          locationRevision != PrayerTimesService.locationRevision.value ||
          timeZoneRevision != PrayerTimesService.timeZoneRevision.value) {
        return false;
      }
      setState(() {
        _prayerTimes = prayerTimes;
        _cityName = location['city'] ?? 'موقعك الحالي';
        _locationFailed = false;
        _refreshFailed = false;
        if (prayerTimes.nextPrayerTime?.isAfter(DateTime.now()) == true) {
          _expiredPrayerRefreshAttempted = false;
        }
      });
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> _showLocationModePicker() async {
    await LocationModePicker.show(context);
    if (mounted) await _loadPrayerTimes();
  }

  Future<void> _loadPrayerTimes() {
    final inFlight = _loadInFlight;
    if (inFlight != null) {
      _locationReloadRequested = true;
      return inFlight;
    }
    final operation = _performPrayerTimesLoad();
    _loadInFlight = operation;
    return operation.whenComplete(() {
      if (identical(_loadInFlight, operation)) {
        _loadInFlight = null;
        _activeLocationRevisionOrigin = null;
      }
      _drainLocationReload();
    });
  }

  Future<void> _performPrayerTimesLoad() async {
    setState(() {
      _isLoading = true;
      _locationFailed = false;
    });
    try {
      // The location service owns bounded provider/geocoding timeouts. Keep
      // this Future in-flight until the underlying work really completes;
      // Future.timeout would release the widget guard while that work ran on.
      final locationFuture = PrayerTimesService.checkAndUpdateLocation();
      _activeLocationRevisionOrigin =
          PrayerTimesService.activeLocationCheckRevisionOrigin;
      final location = await locationFuture;

      if (location != null && mounted) {
        final calculationRevision = PrayerTimesService.locationRevision.value;
        final calculationTimeZoneRevision =
            PrayerTimesService.timeZoneRevision.value;
        final prayerTimes = await PrayerTimesService.calculatePrayerTimes(
          latitude: location['latitude'],
          longitude: location['longitude'],
        );
        if (mounted) {
          if (calculationRevision !=
              PrayerTimesService.locationRevision.value) {
            _locationReloadRequested = true;
            setState(() => _isLoading = false);
            _drainLocationReload();
            return;
          }
          if (calculationTimeZoneRevision !=
              PrayerTimesService.timeZoneRevision.value) {
            setState(() => _isLoading = false);
            return;
          }
          if (prayerTimes == null) {
            setState(() {
              _isLoading = false;
              _locationFailed = _prayerTimes == null;
              _refreshFailed = true;
            });
            _drainLocationReload();
            return;
          }
          setState(() {
            _prayerTimes = prayerTimes;
            _cityName = location['city'] ?? 'موقعك الحالي';
            _isLoading = false;
            _locationFailed = false;
            _refreshFailed = false;
            if (prayerTimes.nextPrayerTime?.isAfter(DateTime.now()) == true) {
              _expiredPrayerRefreshAttempted = false;
            }
          });
          _drainLocationReload();
        }
      } else if (mounted) {
        setState(() {
          _isLoading = false;
          _locationFailed = _prayerTimes == null;
          _refreshFailed = true;
        });
        _drainLocationReload();
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _isLoading = false;
          _locationFailed = _prayerTimes == null;
          _refreshFailed = true;
        });
        _drainLocationReload();
      }
    }
  }

  void _startCountdownTimer() {
    _countdownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (_prayerTimes?.nextPrayerTime != null) {
        final difference = _prayerTimes!.nextPrayerTime!.difference(
          DateTime.now(),
        );
        if (difference.isNegative) {
          if (!_refreshFailed &&
              !_expiredPrayerRefreshAttempted &&
              _loadInFlight == null) {
            _expiredPrayerRefreshAttempted = true;
            unawaited(_loadPrayerTimes());
          }
        } else {
          final h = difference.inHours.toString().padLeft(2, '0');
          final m = (difference.inMinutes % 60).toString().padLeft(2, '0');
          final s = (difference.inSeconds % 60).toString().padLeft(2, '0');
          final arabicH = h
              .replaceAll('0', '٠')
              .replaceAll('1', '١')
              .replaceAll('2', '٢')
              .replaceAll('3', '٣')
              .replaceAll('4', '٤')
              .replaceAll('5', '٥')
              .replaceAll('6', '٦')
              .replaceAll('7', '٧')
              .replaceAll('8', '٨')
              .replaceAll('9', '٩');
          final arabicM = m
              .replaceAll('0', '٠')
              .replaceAll('1', '١')
              .replaceAll('2', '٢')
              .replaceAll('3', '٣')
              .replaceAll('4', '٤')
              .replaceAll('5', '٥')
              .replaceAll('6', '٦')
              .replaceAll('7', '٧')
              .replaceAll('8', '٨')
              .replaceAll('9', '٩');
          final arabicS = s
              .replaceAll('0', '٠')
              .replaceAll('1', '١')
              .replaceAll('2', '٢')
              .replaceAll('3', '٣')
              .replaceAll('4', '٤')
              .replaceAll('5', '٥')
              .replaceAll('6', '٦')
              .replaceAll('7', '٧')
              .replaceAll('8', '٨')
              .replaceAll('9', '٩');
          setState(() => _countdown = '$arabicH:$arabicM:$arabicS');
        }
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return HeadingBackground(
      child: Skeletonizer(
        enabled: _isLoading,
        effect: ShimmerEffect(
          baseColor: Colors.white.withValues(alpha: 0.1),
          highlightColor: Colors.white.withValues(alpha: 0.3),
        ),
        child: _locationFailed ? _buildFallbackContent() : _buildContent(),
      ),
    );
  }

  Widget _buildFallbackContent() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(height: 16.h),
        HijriDateTile(hijriDate: _hijriDate, onTap: _onHijriTap),
        SizedBox(height: 60.h),
        LocationFallback(onCityPick: _showLocationModePicker),
      ],
    );
  }

  Widget _buildContent() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                HijriDateTile(hijriDate: _hijriDate, onTap: _onHijriTap),
                SizedBox(height: 12.h),
                NextPrayerLabel(
                  nextPrayerName: _prayerTimes != null
                      ? _getNextPrayerNameInArabic()
                      : null,
                ),
                SizedBox(height: 10.h),
              ],
            ),
            Image.asset('assets/logo/quran-small.png', width: 70.w),
          ],
        ),
        SizedBox(height: 10.h),
        CountdownDisplay(countdown: _countdown),
        SizedBox(height: 15.h),
        CitySelector(cityName: _cityName, onTap: _showLocationModePicker),
      ],
    );
  }
}
