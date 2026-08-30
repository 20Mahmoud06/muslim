import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:geolocator/geolocator.dart';
import '../../../core/constants/app_colors.dart';
import '../../../core/data/cities_data.dart';
import '../../../shared/custom_text.dart';
import '../services/prayer_times_service.dart';

class CityPickerSheet extends StatefulWidget {
  const CityPickerSheet({super.key});

  static Future<CityData?> show(BuildContext context) async {
    try {
      final position = await PrayerTimesService.getCurrentLocation();
      if (position != null) {
        final cityName = await PrayerTimesService.getCityName(
          position.latitude,
          position.longitude,
        );
        if (cityName != null) {
          final matched = _findNearestCity(position.latitude, position.longitude);
          if (matched != null) return matched;
        }
      }
    } catch (_) {}

    if (!context.mounted) return null;
    return showModalBottomSheet<CityData>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => const CityPickerSheet(),
    );
  }

  static CityData? _findNearestCity(double lat, double lon) {
    CityData? nearest;
    double minDistance = double.infinity;
    for (final city in cities) {
      final distance = Geolocator.distanceBetween(lat, lon, city.latitude, city.longitude);
      if (distance < minDistance) {
        minDistance = distance;
        nearest = city;
      }
    }
    if (nearest != null && minDistance <= 50000) return nearest;
    return null;
  }

  @override
  State<CityPickerSheet> createState() => _CityPickerSheetState();
}

class _CityPickerSheetState extends State<CityPickerSheet> {
  String _searchQuery = '';
  final _searchController = TextEditingController();

  List<CityData> get _filteredCities {
    if (_searchQuery.isEmpty) return cities;
    final query = _searchQuery.trim();
    return cities.where((c) {
      return c.nameAr.contains(query) ||
          c.name.contains(query) ||
          c.country.contains(query);
    }).toList();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final grouped = <String, List<CityData>>{};
    for (final city in _filteredCities) {
      grouped.putIfAbsent(city.country, () => []).add(city);
    }
    final countries = grouped.keys.toList()..sort((a, b) => a.compareTo(b));

    return Container(
      height: MediaQuery.of(context).size.height * 0.75,
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      child: Column(
        children: [
          SizedBox(height: 12.h),
          Container(
            width: 40.w,
            height: 4.h,
            decoration: BoxDecoration(
              color: Colors.grey.shade300,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          SizedBox(height: 16.h),
          Padding(
            padding: EdgeInsets.symmetric(horizontal: 20.w),
            child: CustomText(
              text: 'اختر مدينتك',
              fontSize: 20.sp,
              fontWeight: FontWeight.bold,
              textColor: AppColors.primaryColor,
            ),
          ),
          SizedBox(height: 12.h),
          Padding(
            padding: EdgeInsets.symmetric(horizontal: 20.w),
            child: TextField(
              controller: _searchController,
              textAlign: TextAlign.right,
              decoration: InputDecoration(
                hintText: 'ابحث عن مدينة...',
                prefixIcon: Icon(Icons.search, color: AppColors.primaryColor),
                suffixIcon: _searchQuery.isNotEmpty
                    ? IconButton(
                        icon: Icon(Icons.close, color: Colors.grey, size: 18.sp),
                        onPressed: () {
                          _searchController.clear();
                          setState(() => _searchQuery = '');
                        },
                      )
                    : null,
                filled: true,
                fillColor: AppColors.background,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12.r),
                  borderSide: BorderSide.none,
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12.r),
                  borderSide: BorderSide(
                    color: AppColors.primaryColor,
                    width: 1.5,
                  ),
                ),
                contentPadding: EdgeInsets.symmetric(vertical: 12.h),
              ),
              onChanged: (v) => setState(() => _searchQuery = v),
            ),
          ),
          SizedBox(height: 8.h),
          Expanded(
            child: _filteredCities.isEmpty
                ? Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.search_off,
                            size: 48.sp, color: Colors.grey.shade400),
                        SizedBox(height: 8.h),
                        CustomText(
                          text: 'لا توجد نتائج لـ "$_searchQuery"',
                          fontSize: 14.sp,
                          textColor: Colors.grey,
                        ),
                      ],
                    ),
                  )
                : ListView.builder(
                    padding: EdgeInsets.symmetric(horizontal: 16.w),
                    itemCount: countries.length,
                    itemBuilder: (_, i) {
                      final country = countries[i];
                      final citiesInCountry = grouped[country]!;
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Padding(
                            padding: EdgeInsets.only(
                              top: 12.h,
                              bottom: 4.h,
                              right: 8.w,
                            ),
                            child: Container(
                              padding: EdgeInsets.symmetric(
                                horizontal: 10.w,
                                vertical: 4.h,
                              ),
                              decoration: BoxDecoration(
                                color: AppColors.primaryColor
                                    .withValues(alpha: 0.1),
                                borderRadius: BorderRadius.circular(6.r),
                              ),
                              child: CustomText(
                                text: country,
                                fontSize: 13.sp,
                                fontWeight: FontWeight.w600,
                                textColor: AppColors.primaryColor,
                              ),
                            ),
                          ),
                          ...citiesInCountry.map((city) => _CityTile(
                                city: city,
                                onTap: () => Navigator.pop(context, city),
                              )),
                          if (i < countries.length - 1)
                            Padding(
                              padding: EdgeInsets.symmetric(horizontal: 8.w),
                              child: Divider(
                                height: 1.h,
                                color: Colors.grey.shade200,
                              ),
                            ),
                        ],
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

class _CityTile extends StatelessWidget {
  final CityData city;
  final VoidCallback onTap;

  const _CityTile({required this.city, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(12.r),
        onTap: onTap,
        child: Container(
          padding: EdgeInsets.symmetric(vertical: 10.h, horizontal: 8.w),
          child: Row(
            children: [
              Container(
                padding: EdgeInsets.all(6.w),
                decoration: BoxDecoration(
                  color: AppColors.primaryColor.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(8.r),
                ),
                child: Icon(
                  Icons.location_on_outlined,
                  color: AppColors.primaryColor,
                  size: 16.sp,
                ),
              ),
              SizedBox(width: 12.w),
              Expanded(
                child: CustomText(
                  text: city.nameAr,
                  fontSize: 16.sp,
                  fontWeight: FontWeight.w500,
                  textColor: Colors.black87,
                  textAlign: TextAlign.right,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
