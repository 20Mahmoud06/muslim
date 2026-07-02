class CityData {
  final String name;
  final String nameAr;
  final double latitude;
  final double longitude;
  final String country;

  const CityData({
    required this.name,
    required this.nameAr,
    required this.latitude,
    required this.longitude,
    required this.country,
  });
}

const List<CityData> cities = [
  // ===== مصر =====
  CityData(name: 'Cairo', nameAr: 'القاهرة', latitude: 30.0444, longitude: 31.2357, country: 'مصر'),
  CityData(name: 'Alexandria', nameAr: 'الإسكندرية', latitude: 31.2001, longitude: 29.9187, country: 'مصر'),
  CityData(name: 'Giza', nameAr: 'الجيزة', latitude: 30.0131, longitude: 31.2089, country: 'مصر'),
  CityData(name: 'Tanta', nameAr: 'طنطا', latitude: 30.7865, longitude: 31.0004, country: 'مصر'),
  CityData(name: 'Mansoura', nameAr: 'المنصورة', latitude: 31.0409, longitude: 31.3785, country: 'مصر'),
  CityData(name: 'Port Said', nameAr: 'بورسعيد', latitude: 31.2565, longitude: 32.2841, country: 'مصر'),
  CityData(name: 'Suez', nameAr: 'السويس', latitude: 29.9669, longitude: 32.5498, country: 'مصر'),
  CityData(name: 'Ismailia', nameAr: 'الإسماعيلية', latitude: 30.6043, longitude: 32.2723, country: 'مصر'),
  CityData(name: 'Damietta', nameAr: 'دمياط', latitude: 31.4165, longitude: 31.8133, country: 'مصر'),
  CityData(name: 'Zagazig', nameAr: 'الزقازيق', latitude: 30.5834, longitude: 31.5022, country: 'مصر'),
  CityData(name: 'Benha', nameAr: 'بنها', latitude: 30.4608, longitude: 31.1832, country: 'مصر'),
  CityData(name: 'Shibin El Kom', nameAr: 'شبين الكوم', latitude: 30.5526, longitude: 31.0084, country: 'مصر'),
  CityData(name: 'Kafr El Sheikh', nameAr: 'كفر الشيخ', latitude: 31.1111, longitude: 30.9356, country: 'مصر'),
  CityData(name: 'Asyut', nameAr: 'أسيوط', latitude: 27.1810, longitude: 31.1837, country: 'مصر'),
  CityData(name: 'Sohag', nameAr: 'سوهاج', latitude: 26.5570, longitude: 31.6948, country: 'مصر'),
  CityData(name: 'Luxor', nameAr: 'الأقصر', latitude: 25.6872, longitude: 32.6396, country: 'مصر'),
  CityData(name: 'Aswan', nameAr: 'أسوان', latitude: 24.0889, longitude: 32.8998, country: 'مصر'),
  CityData(name: 'Qena', nameAr: 'قنا', latitude: 26.1550, longitude: 32.7153, country: 'مصر'),
  CityData(name: 'Minya', nameAr: 'المنيا', latitude: 28.1099, longitude: 30.7503, country: 'مصر'),
  CityData(name: 'Fayoum', nameAr: 'الفيوم', latitude: 29.3084, longitude: 30.8428, country: 'مصر'),
  CityData(name: 'Beni Suef', nameAr: 'بني سويف', latitude: 29.0713, longitude: 31.0970, country: 'مصر'),
  CityData(name: 'Hurghada', nameAr: 'الغردقة', latitude: 27.2574, longitude: 33.8116, country: 'مصر'),
  CityData(name: 'Sharm El Sheikh', nameAr: 'شرم الشيخ', latitude: 27.9158, longitude: 34.3299, country: 'مصر'),
  CityData(name: 'Arish', nameAr: 'العريش', latitude: 31.1320, longitude: 33.8035, country: 'مصر'),
  CityData(name: 'Marsa Matruh', nameAr: 'مرسى مطروح', latitude: 31.3525, longitude: 27.2372, country: 'مصر'),
  CityData(name: 'Damanhur', nameAr: 'دمنهور', latitude: 31.0409, longitude: 30.4680, country: 'مصر'),

  // ===== المملكة العربية السعودية =====
  CityData(name: 'Makkah', nameAr: 'مكة المكرمة', latitude: 21.3891, longitude: 39.8579, country: 'السعودية'),
  CityData(name: 'Madinah', nameAr: 'المدينة المنورة', latitude: 24.5247, longitude: 39.5692, country: 'السعودية'),
  CityData(name: 'Riyadh', nameAr: 'الرياض', latitude: 24.7136, longitude: 46.6753, country: 'السعودية'),
  CityData(name: 'Jeddah', nameAr: 'جدة', latitude: 21.2854, longitude: 39.2376, country: 'السعودية'),
  CityData(name: 'Dammam', nameAr: 'الدمام', latitude: 26.4207, longitude: 50.0888, country: 'السعودية'),
  CityData(name: 'Tabuk', nameAr: 'تبوك', latitude: 28.3835, longitude: 36.5662, country: 'السعودية'),

  // ===== الإمارات =====
  CityData(name: 'Abu Dhabi', nameAr: 'أبو ظبي', latitude: 24.4539, longitude: 54.3773, country: 'الإمارات'),
  CityData(name: 'Dubai', nameAr: 'دبي', latitude: 25.2048, longitude: 55.2708, country: 'الإمارات'),

  // ===== الكويت =====
  CityData(name: 'Kuwait City', nameAr: 'الكويت', latitude: 29.3697, longitude: 47.9783, country: 'الكويت'),

  // ===== قطر =====
  CityData(name: 'Doha', nameAr: 'الدوحة', latitude: 25.2854, longitude: 51.5310, country: 'قطر'),

  // ===== عمان =====
  CityData(name: 'Muscat', nameAr: 'مسقط', latitude: 23.5880, longitude: 58.3829, country: 'عمان'),

  // ===== البحرين =====
  CityData(name: 'Manama', nameAr: 'المنامة', latitude: 26.2285, longitude: 50.5860, country: 'البحرين'),

  // ===== الأردن =====
  CityData(name: 'Amman', nameAr: 'عمان', latitude: 31.9454, longitude: 35.9284, country: 'الأردن'),

  // ===== فلسطين =====
  CityData(name: 'Jerusalem', nameAr: 'القدس', latitude: 31.7683, longitude: 35.2137, country: 'فلسطين'),

  // ===== سوريا =====
  CityData(name: 'Damascus', nameAr: 'دمشق', latitude: 33.5138, longitude: 36.2765, country: 'سوريا'),
  CityData(name: 'Aleppo', nameAr: 'حلب', latitude: 36.2021, longitude: 37.1343, country: 'سوريا'),

  // ===== العراق =====
  CityData(name: 'Baghdad', nameAr: 'بغداد', latitude: 33.3152, longitude: 44.3661, country: 'العراق'),

  // ===== لبنان =====
  CityData(name: 'Beirut', nameAr: 'بيروت', latitude: 33.8938, longitude: 35.5018, country: 'لبنان'),

  // ===== ليبيا =====
  CityData(name: 'Tripoli', nameAr: 'طرابلس', latitude: 32.8872, longitude: 13.1913, country: 'ليبيا'),
  CityData(name: 'Benghazi', nameAr: 'بنغازي', latitude: 32.1168, longitude: 20.0686, country: 'ليبيا'),

  // ===== تونس =====
  CityData(name: 'Tunis', nameAr: 'تونس', latitude: 36.8065, longitude: 10.1815, country: 'تونس'),

  // ===== الجزائر =====
  CityData(name: 'Algiers', nameAr: 'الجزائر', latitude: 36.7538, longitude: 3.0588, country: 'الجزائر'),

  // ===== المغرب =====
  CityData(name: 'Rabat', nameAr: 'الرباط', latitude: 34.0209, longitude: -6.8416, country: 'المغرب'),
  CityData(name: 'Casablanca', nameAr: 'الدار البيضاء', latitude: 33.5731, longitude: -7.5898, country: 'المغرب'),

  // ===== السودان =====
  CityData(name: 'Khartoum', nameAr: 'الخرطوم', latitude: 15.5007, longitude: 32.5599, country: 'السودان'),

  // ===== تركيا =====
  CityData(name: 'Istanbul', nameAr: 'إسطنبول', latitude: 41.0082, longitude: 28.9784, country: 'تركيا'),
  CityData(name: 'Ankara', nameAr: 'أنقرة', latitude: 39.9334, longitude: 32.8597, country: 'تركيا'),
];
