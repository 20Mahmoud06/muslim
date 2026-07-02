import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:intl/intl.dart';
import 'package:skeletonizer/skeletonizer.dart';
import '../../../core/constants/app_colors.dart';
import '../../../shared/custom_text.dart';
import '../../prayer_times/models/prayer_times_model.dart';

class PrayerTimesRow extends StatelessWidget {
  final PrayerTimesModel prayerTimes;
  final bool isLoading;
  final VoidCallback onTap;

  const PrayerTimesRow({
    super.key,
    required this.prayerTimes,
    this.isLoading = false,
    required this.onTap,
  });

  String _to12Hour(DateTime time) {
    final format = DateFormat('hh:mm', 'ar');
    final period = DateFormat('a', 'ar').format(time);
    return '${format.format(time)} $period';
  }

  @override
  Widget build(BuildContext context) {
    final List<String> prayers = [
      'العشاء', 'المغرب', 'العصر', 'الظهر', 'الشروق', 'الفجر',
    ];

    final List<DateTime> times = [
      prayerTimes.isha,
      prayerTimes.maghrib,
      prayerTimes.asr,
      prayerTimes.dhuhr,
      prayerTimes.sunrise,
      prayerTimes.fajr,
    ];

    final List<IconData> icons = [
      Icons.nightlight_round,
      Icons.wb_twilight,
      Icons.wb_sunny,
      Icons.wb_sunny_outlined,
      Icons.brightness_5,
      Icons.wb_twilight_outlined,
    ];

    final List<String> keys = [
      'isha', 'maghrib', 'asr', 'dhuhr', 'sunrise', 'fajr',
    ];

    String nextPrayerKey = prayerTimes.nextPrayer.toLowerCase();
    if (nextPrayerKey == 'fajrafter') nextPrayerKey = 'fajr';
    if (nextPrayerKey == 'dhuhrafter') nextPrayerKey = 'dhuhr';
    if (nextPrayerKey == 'asrafter') nextPrayerKey = 'asr';
    if (nextPrayerKey == 'maghribafter') nextPrayerKey = 'maghrib';
    if (nextPrayerKey == 'ishaafter') nextPrayerKey = 'isha';

    final int nextIndex = keys.indexOf(nextPrayerKey);

    return Skeletonizer(
      enabled: isLoading,
      effect: ShimmerEffect(
          baseColor: Colors.grey.shade200,
          highlightColor: Colors.grey.shade100),
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          margin: const EdgeInsets.symmetric(horizontal: 0),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(20.r),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.08),
                blurRadius: 12.r,
                offset: Offset(0, 6.h),
              ),
            ],
          ),
          child: Padding(
            padding: EdgeInsets.symmetric(vertical: 12.h),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: prayers.asMap().entries.map((entry) {
                    final idx = entry.key;
                    final name = entry.value;
                    final bool isNext = idx == nextIndex;
                    return Expanded(
                      child: CustomText(
                        text: name,
                        textAlign: TextAlign.center,
                        fontSize: 12.sp,
                        fontWeight: FontWeight.w600,
                        textColor: isNext
                            ? AppColors.secondaryColor
                            : Colors.black87,
                      ),
                    );
                  }).toList(),
                ),
                SizedBox(height: 10.h),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: icons.asMap().entries.map((entry) {
                    final idx = entry.key;
                    final icon = entry.value;
                    final bool isNext = idx == nextIndex;
                    return Expanded(
                      child: Icon(
                        icon,
                        size: 26.sp,
                        color: isNext
                            ? AppColors.secondaryColor
                            : Colors.grey.shade700,
                      ),
                    );
                  }).toList(),
                ),
                SizedBox(height: 10.h),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: times.asMap().entries.map((entry) {
                    final idx = entry.key;
                    final time = entry.value;
                    final bool isNext = idx == nextIndex;
                    return Expanded(
                      child: Container(
                        margin: EdgeInsets.symmetric(horizontal: 2.w),
                        padding: EdgeInsets.symmetric(vertical: 6.h),
                        decoration: isNext
                            ? BoxDecoration(
                                color: AppColors.secondaryColor,
                                borderRadius: BorderRadius.circular(12.r),
                              )
                            : null,
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: CustomText(
                            text: _to12Hour(time),
                            textAlign: TextAlign.center,
                            fontSize: 12.sp,
                            fontWeight: FontWeight.bold,
                            textColor:
                                isNext ? Colors.white : Colors.black87,
                          ),
                        ),
                      ),
                    );
                  }).toList(),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
