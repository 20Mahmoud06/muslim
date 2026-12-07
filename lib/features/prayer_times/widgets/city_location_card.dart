import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import '../../../core/constants/app_colors.dart';
import '../../../shared/custom_text.dart';

class CityLocationCard extends StatelessWidget {
  final String cityName;
  final VoidCallback? onRefreshTap;

  const CityLocationCard({
    super.key,
    required this.cityName,
    this.onRefreshTap,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: 16.w),
      child: Container(
        padding: EdgeInsets.symmetric(horizontal: 20.w, vertical: 14.h),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            colors: [AppColors.primaryColor, AppColors.secondaryColor],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
          borderRadius: BorderRadius.circular(18.r),
          boxShadow: [
            BoxShadow(
              color: AppColors.primaryColor.withValues(alpha: 0.35),
              blurRadius: 15,
              offset: Offset(0, 8),
            ),
          ],
        ),
        child: Row(
          children: [
            SizedBox(width: 12.w),
            Container(
              padding: EdgeInsets.all(8.w),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.2),
                borderRadius: BorderRadius.circular(10.r),
              ),
              child: Icon(Icons.location_on, color: Colors.white, size: 22.sp),
            ),
            SizedBox(width: 12.w),
            Expanded(
              child: CustomText(
                text: cityName,
                fontSize: 18.sp,
                fontWeight: FontWeight.bold,
                textColor: Colors.white,
                textAlign: TextAlign.center,
              ),
            ),
            if (onRefreshTap != null)
              Semantics(
                button: true,
                label: 'تغيير نمط الموقع أو اختيار مدينة',
                child: InkWell(
                  onTap: onRefreshTap,
                  borderRadius: BorderRadius.circular(10.r),
                  child: Container(
                    padding: EdgeInsets.all(8.w),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.2),
                      borderRadius: BorderRadius.circular(10.r),
                    ),
                    child: Icon(
                      Icons.refresh,
                      color: Colors.white,
                      size: 20.sp,
                    ),
                  ),
                ),
              ),
            SizedBox(width: 12.w),
          ],
        ),
      ),
    );
  }
}
