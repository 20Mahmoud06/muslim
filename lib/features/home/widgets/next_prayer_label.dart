import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';

class NextPrayerLabel extends StatelessWidget {
  final String? nextPrayerName;

  const NextPrayerLabel({super.key, this.nextPrayerName});

  @override
  Widget build(BuildContext context) {
    if (nextPrayerName == null) return const SizedBox.shrink();
    return Row(
      children: [
        SizedBox(width: 5.w),
        RichText(
          text: TextSpan(
            style: DefaultTextStyle.of(context).style,
            children: [
              TextSpan(
                text: 'الصلاة القادمة: ',
                style: TextStyle(
                  fontSize: 15.sp,
                  color: Colors.white,
                  fontFamily: 'cairo',
                ),
              ),
              TextSpan(
                text: nextPrayerName,
                style: TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.bold,
                  fontSize: 15.sp,
                  fontFamily: 'cairo',
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
