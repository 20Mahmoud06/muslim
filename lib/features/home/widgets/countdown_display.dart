import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import '../../../shared/custom_text.dart';

class CountdownDisplay extends StatelessWidget {
  final String countdown;

  const CountdownDisplay({super.key, required this.countdown});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        SizedBox(width: 5.w),
        CustomText(
          text: countdown,
          textColor: Colors.white,
          fontSize: 28.sp,
          fontWeight: FontWeight.bold,
          letterSpacing: 5.sp,
        ),
      ],
    );
  }
}
