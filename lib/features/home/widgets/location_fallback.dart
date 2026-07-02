import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import '../../../core/constants/app_colors.dart';
import '../../../shared/custom_text.dart';

class LocationFallback extends StatelessWidget {
  final VoidCallback? onCityPick;

  const LocationFallback({super.key, this.onCityPick});

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Center(
          child: GestureDetector(
            onTap: onCityPick,
            child: Container(
              padding: EdgeInsets.symmetric(horizontal: 28.w, vertical: 14.h),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(16.r),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.1),
                    blurRadius: 8,
                    offset: Offset(0, 2),
                  ),
                ],
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  CustomText(
                    text: 'اختر مدينتك',
                    fontSize: 16.sp,
                    fontWeight: FontWeight.bold,
                    textColor: AppColors.primaryColor,
                  ),
                  SizedBox(width: 8.w),
                  Icon(Icons.location_on, color: AppColors.primaryColor, size: 20.sp),
                ],
              ),
            ),
          ),
        ),
        SizedBox(height: 12.h),
        Center(
          child: CustomText(
            text: 'لم نتمكن من تحديد موقعك تلقائياً',
            fontSize: 13.sp,
            textColor: Colors.white70,
          ),
        ),
      ],
    );
  }
}
