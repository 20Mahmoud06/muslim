import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import '../../../shared/custom_text.dart';

class CitySelector extends StatelessWidget {
  final String cityName;
  final VoidCallback? onTap;

  const CitySelector({super.key, required this.cityName, this.onTap});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Semantics(
        button: true,
        label: 'اختيار نمط الموقع والموقع الحالي: $cityName',
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(8.r),
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: 6.w, vertical: 4.h),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.location_on, color: Colors.white, size: 16.sp),
                SizedBox(width: 4.w),
                CustomText(
                  text: cityName,
                  fontSize: 16.sp,
                  fontWeight: FontWeight.bold,
                  textColor: Colors.white,
                ),
                SizedBox(width: 4.w),
                Icon(
                  Icons.keyboard_arrow_down,
                  color: Colors.white,
                  size: 16.sp,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
