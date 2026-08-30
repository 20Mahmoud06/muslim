// ignore_for_file: deprecated_member_use_from_same_package, unused_element_parameter

part of '/quran.dart';

class _DefaultFontsPage extends StatelessWidget {
  final BuildContext context;
  final int pageIndex;
  final List? bookmarkList;
  final BasmalaStyle? basmalaStyle;
  final int? surahNumber;
  final SurahNameStyle? surahNameStyle;
  final BannerStyle? bannerStyle;
  final Function(SurahNamesModel surah)? onSurahBannerPress;
  final Function(LongPressStartDetails details, AyahModel ayah)?
      onAyahLongPress;

  final Color? bookmarksColor;
  final Color? textColor;
  final Color ayahIconColor;
  final Color? ayahSelectedBackgroundColor;
  final bool isDark;
  final bool showAyahBookmarkedIcon;
  final Widget? circularProgressWidget;
  final bool? isFontsLocal;
  final String? fontsName;
  final List<int> ayahBookmarked;
  final Widget? anotherMenuChild;
  final void Function(AyahModel ayah)? anotherMenuChildOnTap;
  final Widget? secondMenuChild;
  final void Function(AyahModel ayah)? secondMenuChildOnTap;
  final List<String> newSurahs;
  final String? languageCode;
  final String? juzName;
  final String? sajdaName;
  final Widget? topTitleChild;
  final Size deviceSize;

  _DefaultFontsPage({
    required this.context,
    required this.pageIndex,
    this.surahNumber,
    this.bannerStyle,
    this.surahNameStyle,
    this.onSurahBannerPress,
    this.basmalaStyle,
    required this.deviceSize,
    this.onAyahLongPress,
    this.bookmarksColor,
    this.textColor,
    this.bookmarkList,
    this.ayahSelectedBackgroundColor,
    required this.newSurahs,
    this.languageCode,
    this.juzName,
    this.sajdaName,
    this.topTitleChild,
    required this.isDark,
    required this.ayahBookmarked,
    this.anotherMenuChild,
    this.anotherMenuChildOnTap,
    this.secondMenuChild,
    this.secondMenuChildOnTap,
    required this.ayahIconColor,
    required this.showAyahBookmarkedIcon,
    this.circularProgressWidget,
    this.isFontsLocal,
    this.fontsName,
  });

  final quranCtrl = QuranCtrl.instance;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: MediaQuery.sizeOf(context).height,
      padding: EdgeInsets.symmetric(
          horizontal: UiHelper.currentOrientation(16.0, 64.0, context)),
      child: pageIndex == 0 || pageIndex == 1
          ? TopAndBottomWidget(
              pageIndex: pageIndex,
              languageCode: languageCode,
              juzName: juzName,
              sajdaName: sajdaName,
              isRight: pageIndex.isEven ? true : false,
              topTitleChild: topTitleChild,
              child: DefaultFirstTwoSurahs(
                surahNumber: surahNumber,
                quranCtrl: quranCtrl,
                pageIndex: pageIndex,
                bannerStyle: bannerStyle,
                isDark: isDark,
                surahNameStyle: surahNameStyle,
                onSurahBannerPress: onSurahBannerPress,
                basmalaStyle: basmalaStyle,
                deviceSize: deviceSize,
                onAyahLongPress: onAyahLongPress,
                bookmarksColor: bookmarksColor,
                textColor: textColor,
                bookmarkList: bookmarkList,
                ayahSelectedBackgroundColor: ayahSelectedBackgroundColor,
                ayahBookmarked: ayahBookmarked,
                anotherMenuChild: anotherMenuChild,
                anotherMenuChildOnTap: anotherMenuChildOnTap,
                secondMenuChild: secondMenuChild,
                secondMenuChildOnTap: secondMenuChildOnTap,
                context: context,
                ayahIconColor: ayahIconColor,
                showAyahBookmarkedIcon: showAyahBookmarkedIcon,
              ),
            )
          : DefaultOtherSurahs(
              pageIndex: pageIndex,
              languageCode: languageCode,
              juzName: juzName,
              sajdaName: sajdaName,
              topTitleChild: topTitleChild,
              quranCtrl: quranCtrl,
              newSurahs: newSurahs,
              surahNumber: surahNumber,
              bannerStyle: bannerStyle,
              isDark: isDark,
              surahNameStyle: surahNameStyle,
              onSurahBannerPress: onSurahBannerPress,
              basmalaStyle: basmalaStyle,
              deviceSize: deviceSize,
              onAyahLongPress: onAyahLongPress,
              bookmarksColor: bookmarksColor,
              textColor: textColor,
              bookmarkList: bookmarkList,
              ayahSelectedBackgroundColor: ayahSelectedBackgroundColor,
              ayahBookmarked: ayahBookmarked,
              anotherMenuChild: anotherMenuChild,
              anotherMenuChildOnTap: anotherMenuChildOnTap,
              secondMenuChild: secondMenuChild,
              secondMenuChildOnTap: secondMenuChildOnTap,
              context: context,
              ayahIconColor: ayahIconColor,
              showAyahBookmarkedIcon: showAyahBookmarkedIcon,
            ),
    );
  }
}
