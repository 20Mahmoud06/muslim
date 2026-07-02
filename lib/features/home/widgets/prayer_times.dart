import 'package:flutter/material.dart';
import '../../../core/routes/route_names.dart';
import '../../prayer_times/models/prayer_times_model.dart';
import '../../prayer_times/services/prayer_times_service.dart';
import '../../prayer_times/widgets/city_picker_sheet.dart';
import 'prayer_times_fallback.dart';
import 'prayer_times_row.dart';

class PrayerTimesWidget extends StatefulWidget {
  const PrayerTimesWidget({super.key});

  @override
  State<PrayerTimesWidget> createState() => _PrayerTimesWidgetState();
}

class _PrayerTimesWidgetState extends State<PrayerTimesWidget> {
  PrayerTimesModel? _prayerTimes;
  bool _isLoading = true;
  bool _locationFailed = false;

  @override
  void initState() {
    super.initState();
    _loadPrayerTimes();
  }

  Future<void> _loadPrayerTimes() async {
    setState(() {
      _isLoading = true;
      _locationFailed = false;
    });
    try {
      final location = await PrayerTimesService.checkAndUpdateLocation()
          .timeout(const Duration(seconds: 8), onTimeout: () {
        debugPrint('⏰ انتهت مهلة تحميل الموقع');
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
    } catch (e) {
      debugPrint('خطأ في تحميل المواقيت: $e');
      if (mounted) {
        setState(() {
          _isLoading = false;
          _locationFailed = true;
        });
      }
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

  @override
  Widget build(BuildContext context) {
    if (_locationFailed || _prayerTimes == null) {
      return PrayerTimesFallback(onCityPick: _showCityPicker);
    }
    return PrayerTimesRow(
      prayerTimes: _prayerTimes!,
      isLoading: _isLoading,
      onTap: () => Navigator.pushNamed(context, RouteNames.prayerTimesDetail),
    );
  }
}