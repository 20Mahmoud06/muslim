import 'dart:async';

import 'package:flutter/material.dart';
import '../../../core/routes/route_names.dart';
import '../../prayer_times/models/prayer_times_model.dart';
import '../../prayer_times/services/prayer_times_service.dart';
import '../../prayer_times/widgets/location_mode_picker.dart';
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
  bool _locationReloadRequested = false;
  Future<void>? _loadInFlight;
  VoidCallback? _unregisterTimeZoneRefresh;

  @override
  void initState() {
    super.initState();
    PrayerTimesService.locationRevision.addListener(_onLocationChanged);
    _unregisterTimeZoneRefresh =
        PrayerTimesService.registerTimeZoneRefreshHandler(
          _refreshPrayerTimesForTimeZone,
        );
    _loadPrayerTimes();
  }

  @override
  void dispose() {
    PrayerTimesService.locationRevision.removeListener(_onLocationChanged);
    _unregisterTimeZoneRefresh?.call();
    super.dispose();
  }

  void _onLocationChanged() {
    if (!mounted) return;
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
        _locationFailed = false;
      });
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> _loadPrayerTimes() {
    final current = _loadInFlight;
    if (current != null) {
      _locationReloadRequested = true;
      return current;
    }
    final operation = _performPrayerTimesLoad();
    _loadInFlight = operation;
    return operation.whenComplete(() {
      if (identical(_loadInFlight, operation)) _loadInFlight = null;
      _drainLocationReload();
    });
  }

  Future<void> _performPrayerTimesLoad() async {
    final requestedRevision = PrayerTimesService.locationRevision.value;
    final requestedTimeZoneRevision = PrayerTimesService.timeZoneRevision.value;
    setState(() {
      _isLoading = true;
      _locationFailed = false;
    });
    try {
      final location = await PrayerTimesService.checkAndUpdateLocation()
          .timeout(
            const Duration(seconds: 8),
            onTimeout: () {
              debugPrint('⏰ انتهت مهلة تحميل الموقع');
              return null;
            },
          );

      if (location != null && mounted) {
        final calculationTimeZoneRevision =
            PrayerTimesService.timeZoneRevision.value;
        final prayerTimes = await PrayerTimesService.calculatePrayerTimes(
          latitude: location['latitude'],
          longitude: location['longitude'],
        );
        if (mounted) {
          if (requestedRevision != PrayerTimesService.locationRevision.value) {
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
          setState(() {
            _prayerTimes = prayerTimes;
            _isLoading = false;
            _locationFailed = false;
          });
          _drainLocationReload();
        }
      } else if (mounted) {
        if (requestedRevision != PrayerTimesService.locationRevision.value) {
          _locationReloadRequested = true;
          setState(() => _isLoading = false);
          _drainLocationReload();
          return;
        }
        setState(() {
          _isLoading = false;
          _locationFailed = true;
        });
        _drainLocationReload();
      }
    } catch (e) {
      debugPrint('خطأ في تحميل المواقيت: $e');
      if (mounted) {
        if (requestedRevision != PrayerTimesService.locationRevision.value) {
          _locationReloadRequested = true;
          setState(() => _isLoading = false);
          _drainLocationReload();
          return;
        }
        setState(() {
          _isLoading = false;
          _locationFailed = true;
        });
        _drainLocationReload();
      }
    }
  }

  Future<void> _showLocationModePicker() async {
    await LocationModePicker.show(context);
    if (mounted) await _loadPrayerTimes();
  }

  @override
  Widget build(BuildContext context) {
    if (_locationFailed || _prayerTimes == null) {
      return PrayerTimesFallback(onCityPick: _showLocationModePicker);
    }
    return PrayerTimesRow(
      prayerTimes: _prayerTimes!,
      isLoading: _isLoading,
      onTap: () => Navigator.pushNamed(context, RouteNames.prayerTimesDetail),
    );
  }
}
