import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import '../../../shared/custom_text.dart';
import '../../hijri_calendar/model/hijri_date_result.dart';
import '../../hijri_calendar/services/hijri_date_service.dart';

class HijriDateTile extends StatelessWidget {
  final HijriDateResult? hijriDate;
  final VoidCallback? onTap;

  const HijriDateTile({super.key, this.hijriDate, this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Row(
        children: [
          Icon(Icons.calendar_month_outlined, color: Colors.white, size: 20.sp),
          SizedBox(width: 5.w),
          hijriDate != null
              ? CustomText(
                  text: HijriDateService.toArabicNumbers(
                    '${hijriDate!.hDay} '
                    '${HijriDateService.getArabicMonthName(hijriDate!.hMonth)} '
                    '${hijriDate!.hYear}هـ',
                  ),
                  textColor: Colors.white,
                  fontSize: 15.sp,
                )
              : CustomText(
                  text: 'جاري التحميل...',
                  textColor: Colors.white,
                  fontSize: 15.sp,
                ),
        ],
      ),
    );
  }
}
