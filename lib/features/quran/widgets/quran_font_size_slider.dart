// ignore_for_file: depend_on_referenced_packages

import 'package:flutter/material.dart';
import 'package:get/get.dart' hide Response;
import 'package:get_storage/get_storage.dart';
import 'package:quran_library/quran_library.dart';
import '../../../core/constants/app_colors.dart';

class QuranFontSizeSlider extends StatelessWidget {
  const QuranFontSizeSlider({
    super.key,
    this.min = 1.0,
    this.max = 2.0,
    this.activeColor,
    this.inactiveColor,
  });

  final double min;
  final double max;
  final Color? activeColor;
  final Color? inactiveColor;

  static const String _storageKey = 'quran_page_scale_factor';

  @override
  Widget build(BuildContext context) {
    final quranCtrl = QuranCtrl.instance;
    final box = GetStorage();

    final ac = activeColor ?? AppColors.secondaryColor;
    final ic = inactiveColor ?? Colors.grey.shade300;

    return Obx(
      () => SizedBox(
        width: 220,
        child: Row(
          children: [
            const Icon(Icons.text_decrease, size: 18),
            Expanded(
              child: SliderTheme(
                data: SliderThemeData(
                  activeTrackColor: ac,
                  thumbColor: ac,
                  inactiveTrackColor: ic,
                ),
                child: Slider(
                  value: quranCtrl.state.scaleFactor.value.clamp(min, max),
                  min: min,
                  max: max,
                  divisions: 20, // Adds predictable 5% scale steps so resizing is stable and smooth
                  onChanged: (value) {
                    quranCtrl.state.scaleFactor.value = value;
                    quranCtrl.update(['_pageViewBuild']);
                    box.write(_storageKey, value);
                  },
                ),
              ),
            ),
            const Icon(Icons.text_increase, size: 22),
          ],
        ),
      ),
    );
  }

  static void restoreSavedScale() {
    final saved = GetStorage().read(_storageKey);
    if (saved != null) {
      QuranCtrl.instance.state.scaleFactor.value = (saved as num).toDouble();
    }
  }
}

class QuranFontSizeButton extends StatelessWidget {
  const QuranFontSizeButton({super.key});

  @override
  Widget build(BuildContext context) {
    return PopupMenuButton<void>(
      position: PopupMenuPosition.under,
      iconSize: 34, // Set iconSize instead of size on Icon to fix vertical alignment
      icon: Icon(
        Icons.text_format_outlined,
        color: AppColors.secondaryColor,
      ),
      itemBuilder: (context) => [
        PopupMenuItem(
          enabled: false,
          padding: EdgeInsets.zero,
          child: const QuranFontSizeSlider(),
        ),
      ],
    );
  }
}
