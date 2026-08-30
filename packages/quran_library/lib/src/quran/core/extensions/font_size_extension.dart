part of '/quran.dart';

/// A reusable font size slider styled with the app's green theme.
/// Used in both Tafsir and Quran reading screens.
class FontSizeSlider extends StatelessWidget {
  final double value;
  final ValueChanged<double> onChanged;
  final double min;
  final double max;
  final TafsirStyle? tafsirStyle;

  const FontSizeSlider({
    super.key,
    required this.value,
    required this.onChanged,
    this.min = 20,
    this.max = 50,
    this.tafsirStyle,
  });

  @override
  Widget build(BuildContext context) {
    const green = Color(0xFF006754);
    final thumbColor = tafsirStyle?.fontSizeThumbColor ?? green;
    final activeColor = tafsirStyle?.fontSizeActiveTrackColor ?? green;
    final inactiveColor =
        tafsirStyle?.fontSizeInactiveTrackColor ?? Colors.grey.shade300;

    return SliderTheme(
      data: SliderThemeData(
        thumbColor: thumbColor,
        activeTrackColor: activeColor,
        inactiveTrackColor: inactiveColor,
        overlayColor: thumbColor.withValues(alpha: 0.12),
        valueIndicatorColor: green,
        inactiveTickMarkColor: Colors.transparent,
        activeTickMarkColor: Colors.transparent,
      ),
      child: Slider(
        value: value,
        min: min,
        max: max,
        onChanged: onChanged,
      ),
    );
  }
}

extension FontSizeExtension on Widget {
  Widget fontSizeDropDown({
    double? height,
    Color? color,
    bool isDark = false,
    TafsirStyle? tafsirStyle,
    double? value,
    ValueChanged<double>? onChanged,
    double min = 20,
    double max = 50,
  }) {
    final box = GetStorage();
    final localValue = (value ?? TafsirCtrl.instance.fontSizeArabic.value).obs;
    final externalOnChanged = onChanged ?? (double val) {
      TafsirCtrl.instance.fontSizeArabic.value = val;
      box.write(_StorageConstants().fontSize, val);
      TafsirCtrl.instance.update(['change_font_size']);
    };

    const green = Color(0xFF006754);
    return PopupMenuButton(
      position: PopupMenuPosition.under,
      icon: tafsirStyle?.fontSizeIconWidget ??
          Semantics(
            button: true,
            enabled: true,
            label: 'Change Font Size',
            child: const Icon(
              Icons.text_format_outlined,
              size: 34,
              color: green,
            ),
          ),
      color: tafsirStyle?.fontSizeBackgroundColor,
      iconSize: tafsirStyle?.fontSizeIconSize,
      itemBuilder: (context) => [
        PopupMenuItem(
          height: 30,
          child: SizedBox(
            height: 30,
            width: MediaQuery.sizeOf(context).width,
            child: Obx(
              () => FontSizeSlider(
                value: localValue.value,
                min: min,
                max: max,
                tafsirStyle: tafsirStyle,
                onChanged: (val) {
                  localValue.value = val;
                  externalOnChanged(val);
                },
              ),
            ),
          ),
        ),
      ],
    );
  }
}
