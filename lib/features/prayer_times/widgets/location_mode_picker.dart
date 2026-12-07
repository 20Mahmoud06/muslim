import 'package:flutter/material.dart';

import '../../../core/data/cities_data.dart';
import '../services/prayer_times_service.dart';
import 'city_picker_sheet.dart';

/// A compact mode chooser attached to the existing location display.
class LocationModePicker {
  const LocationModePicker._();

  @visibleForTesting
  static Future<void> Function(CityData city)? fixedLocationSaveOverride;

  static Future<void> show(BuildContext context) async {
    final mode = await PrayerTimesService.getLocationModeState();
    if (!context.mounted) return;
    final fixed = mode == LocationSnapshotStateKind.fixed;
    final unavailable =
        mode == LocationSnapshotStateKind.invalid ||
        mode == LocationSnapshotStateKind.quarantined;
    final choice = await showModalBottomSheet<bool>(
      context: context,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (unavailable)
              const ListTile(
                leading: Icon(Icons.error_outline),
                title: Text('حالة الموقع المحفوظ غير متاحة'),
                subtitle: Text('اختر موقعًا ثابتًا صالحًا لإصلاحها'),
              ),
            Semantics(
              button: true,
              selected: !unavailable && !fixed,
              label: !unavailable && !fixed
                  ? 'الموقع التلقائي، المحدد حاليًا'
                  : 'الموقع التلقائي',
              child: ListTile(
                selected: !unavailable && !fixed,
                leading: const Icon(Icons.my_location),
                title: const Text('الموقع التلقائي'),
                subtitle: Text(
                  unavailable
                      ? 'يتحدث تلقائيًا حسب موقعك الحالي'
                      : !fixed
                      ? 'المحدد حاليًا · يتحدث تلقائيًا حسب موقعك'
                      : 'يتحدث تلقائيًا حسب موقعك الحالي',
                ),
                trailing: !unavailable && !fixed
                    ? const Icon(Icons.check)
                    : null,
                onTap: () => Navigator.pop(sheetContext, false),
              ),
            ),
            Semantics(
              button: true,
              selected: !unavailable && fixed,
              label: !unavailable && fixed
                  ? 'موقع ثابت، المحدد حاليًا'
                  : 'موقع ثابت',
              child: ListTile(
                selected: !unavailable && fixed,
                leading: const Icon(Icons.location_city),
                title: const Text('موقع ثابت'),
                subtitle: Text(
                  unavailable
                      ? 'اختر مدينة لحفظ سجل موقع صالح'
                      : fixed
                      ? 'المحدد حاليًا · اختر مدينة لتغيير الموقع'
                      : 'اختر مدينة لاستخدامها دائمًا',
                ),
                trailing: !unavailable && fixed
                    ? const Icon(Icons.check)
                    : null,
                onTap: () => Navigator.pop(sheetContext, true),
              ),
            ),
          ],
        ),
      ),
    );
    if (choice == null || !context.mounted) return;

    if (choice) {
      final city = await CityPickerSheet.show(context);
      if (city == null || !context.mounted) return;
      try {
        final override = fixedLocationSaveOverride;
        if (override == null) {
          await PrayerTimesService.setManualLocation(
            latitude: city.latitude,
            longitude: city.longitude,
            city: city.nameAr,
          );
        } else {
          await override(city);
        }
      } catch (_) {
        if (!context.mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('تعذر حفظ الموقع الثابت. لم يتغير الموقع الحالي.'),
          ),
        );
      }
      return;
    }

    try {
      final result = await PrayerTimesService.clearManualLocation();
      if (!context.mounted) return;
      final refreshed = result?['locationRefreshed'] == true;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            refreshed
                ? 'تم تفعيل الموقع التلقائي وتحديث موقعك'
                : 'تم تفعيل الموقع التلقائي؛ تعذر تحديث الموقع الآن، وسيظل الموقع المحفوظ مستخدمًا',
          ),
        ),
      );
    } catch (_) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('تعذر تفعيل الموقع التلقائي. تحقق من إذن الموقع.'),
        ),
      );
    }
  }
}
