import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'dart:async';
import 'package:skeletonizer/skeletonizer.dart';
import '../../../shared/custom_text.dart';
import '../../hijri_calendar/model/hijri_date_result.dart';
import '../../prayer_times/models/prayer_times_model.dart';
import '../../prayer_times/services/prayer_times_service.dart';
import '../../prayer_times/widgets/city_picker_sheet.dart';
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
  String _cityName = 'جاري التحميل...';

  @override
  void initState() {
    super.initState();
    HijriDateService.adjustmentNotifier.addListener(_onAdjustmentChanged);
    _loadPrayerTimes();
    _startCountdownTimer();
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadHijriDate());
  }

  void _onAdjustmentChanged() => _loadHijriDate();

  @override
  void dispose() {
    _countdownTimer?.cancel();
    HijriDateService.adjustmentNotifier.removeListener(_onAdjustmentChanged);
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
    String prayerName =
    _prayerTimes!.nextPrayer.toLowerCase().replaceAll('after', '');
    switch (prayerName) {
      case 'fajr':    return 'الفجر';
      case 'sunrise': return 'الشروق';
      case 'dhuhr':   return 'الظهر';
      case 'asr':     return 'العصر';
      case 'maghrib': return 'المغرب';
      case 'isha':    return 'العشاء';
      default:        return prayerName;
    }
  }

  Future<void> _showCityPicker() async {
    final city = await CityPickerSheet.show(context);
    if (city != null && mounted) {
      await PrayerTimesService.setManualLocation(
        latitude: city.latitude,
        longitude: city.longitude,
        city: city.nameAr,
      );
      await _loadPrayerTimes();
    }
  }

  Future<void> _loadPrayerTimes() async {
    setState(() {
      _isLoading = true;
      _locationFailed = false;
    });
    try {
      final location = await PrayerTimesService.checkAndUpdateLocation()
          .timeout(const Duration(seconds: 8), onTimeout: () {
        debugPrint('⏰ انتهت مهلة تحميل الموقع في الـ Heading');
        return null;
      });

      if (location != null && mounted) {
        final prayerTimes = await PrayerTimesService.calculatePrayerTimes(
          latitude: location['latitude'],
          longitude: location['longitude'],
        );
        if (mounted) {
          setState(() {
            _prayerTimes = prayerTimes;
            _cityName = location['city'] ?? 'موقعك الحالي';
            _isLoading = false;
            _locationFailed = false;
          });
        }
      } else if (mounted) {
        setState(() {
          _isLoading = false;
          _locationFailed = true;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _isLoading = false;
          _locationFailed = true;
        });
      }
    }
  }

  void _startCountdownTimer() {
    _countdownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (_prayerTimes?.nextPrayerTime != null) {
        final difference = _prayerTimes!.nextPrayerTime!.difference(DateTime.now());
        if (difference.isNegative) {
          _loadPrayerTimes();
        } else {
          final h = difference.inHours.toString().padLeft(2, '0');
          final m = (difference.inMinutes % 60).toString().padLeft(2, '0');
          final s = (difference.inSeconds % 60).toString().padLeft(2, '0');
          final arabicH = h.replaceAll('0', '٠').replaceAll('1', '١')
              .replaceAll('2', '٢').replaceAll('3', '٣').replaceAll('4', '٤')
              .replaceAll('5', '٥').replaceAll('6', '٦').replaceAll('7', '٧')
              .replaceAll('8', '٨').replaceAll('9', '٩');
          final arabicM = m.replaceAll('0', '٠').replaceAll('1', '١')
              .replaceAll('2', '٢').replaceAll('3', '٣').replaceAll('4', '٤')
              .replaceAll('5', '٥').replaceAll('6', '٦').replaceAll('7', '٧')
              .replaceAll('8', '٨').replaceAll('9', '٩');
          final arabicS = s.replaceAll('0', '٠').replaceAll('1', '١')
              .replaceAll('2', '٢').replaceAll('3', '٣').replaceAll('4', '٤')
              .replaceAll('5', '٥').replaceAll('6', '٦').replaceAll('7', '٧')
              .replaceAll('8', '٨').replaceAll('9', '٩');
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
            highlightColor: Colors.white.withValues(alpha: 0.3)),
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
        LocationFallback(onCityPick: _showCityPicker),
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
                  nextPrayerName: _prayerTimes != null ? _getNextPrayerNameInArabic() : null,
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
        CitySelector(cityName: _cityName, onTap: _showCityPicker),
      ],
    );
  }
}