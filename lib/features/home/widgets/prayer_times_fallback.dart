import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import '../../../core/constants/app_colors.dart';
import '../../../shared/custom_text.dart';

class PrayerTimesFallback extends StatelessWidget {
  final VoidCallback? onCityPick;

  const PrayerTimesFallback({super.key, this.onCityPick});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onCityPick,
      child: Container(
        padding: EdgeInsets.all(24.h),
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
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.location_on_outlined,
              color: AppColors.primaryColor,
              size: 40.sp,
            ),
            SizedBox(height: 12.h),
            CustomText(
              text: 'لم نتمكن من تحديد موقعك',
              fontSize: 16.sp,
              fontWeight: FontWeight.w600,
              textColor: Colors.black87,
            ),
            SizedBox(height: 8.h),
            CustomText(
              text: 'اضغط هنا لاختيار مدينتك يدوياً',
              fontSize: 14.sp,
              textColor: AppColors.grey,
            ),
            SizedBox(height: 16.h),
            Container(
              padding: EdgeInsets.symmetric(horizontal: 24.w, vertical: 10.h),
              decoration: BoxDecoration(
                color: AppColors.primaryColor,
                borderRadius: BorderRadius.circular(12.r),
              ),
              child: CustomText(
                text: 'اختر مدينتك',
                fontSize: 14.sp,
                fontWeight: FontWeight.bold,
                textColor: Colors.white,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
