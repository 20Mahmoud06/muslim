import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import '../../../core/constants/app_colors.dart';
import 'home_pattern_painter.dart';

class HeadingBackground extends StatelessWidget {
  final Widget child;

  const HeadingBackground({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        Container(
          width: double.infinity,
          decoration: BoxDecoration(
            gradient: LinearGradient(
              colors: [
                AppColors.primaryColor,
                AppColors.primaryColor.withValues(alpha: 0.95),
                AppColors.secondaryColor,
              ],
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
            ),
          ),
          padding: EdgeInsets.only(top: 20.h, right: 20.w, left: 20.w, bottom: 80.h),
          child: Opacity(opacity: 0, child: child),
        ),
        Positioned.fill(
          child: CustomPaint(painter: HomePatternPainter()),
        ),
        Container(
          width: double.infinity,
          padding: EdgeInsets.only(top: 20.h, right: 20.w, left: 20.w, bottom: 80.h),
          child: child,
        ),
      ],
    );
  }
}
