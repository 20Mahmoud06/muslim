import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:muslim/features/prayer_times/services/prayer_times_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('failed location lookup fallback', () {
    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      PrayerTimesService.lastKnownLocationOverride = null;
      PrayerTimesService.currentLocationOverride = null;
    });

    tearDown(() {
      PrayerTimesService.lastKnownLocationOverride = null;
      PrayerTimesService.currentLocationOverride = null;
    });

    test(
      'failed first-run lookup returns but does not persist fallback',
      () async {
        PrayerTimesService.lastKnownLocationOverride = () async => null;
        PrayerTimesService.currentLocationOverride = () async => null;

        final fallback = await PrayerTimesService.checkAndUpdateLocation();
        final prefs = await SharedPreferences.getInstance();

        expect(fallback?['latitude'], 30.0444);
        expect(fallback?['longitude'], 31.2357);
        expect(fallback?['isFallback'], isTrue);
        expect(prefs.getDouble('saved_latitude'), isNull);
        expect(prefs.getDouble('saved_longitude'), isNull);
        expect(prefs.getBool('saved_location_is_user'), isNull);
      },
    );

    test(
      'a later lookup failure preserves existing saved coordinates',
      () async {
        await PrayerTimesService.saveLocation(
          _position(40.7128, -74.006),
          'New York',
        );
        final prefs = await SharedPreferences.getInstance();
        await prefs.setInt('last_location_check', 0);
        PrayerTimesService.currentLocationOverride = () async => null;

        final result = await PrayerTimesService.checkAndUpdateLocation();

        expect(result?['latitude'], 40.7128);
        expect(result?['longitude'], -74.006);
        expect(result?['isFallback'], isNull);
        expect(prefs.getDouble('saved_latitude'), 40.7128);
        expect(prefs.getDouble('saved_longitude'), -74.006);
      },
    );

    test(
      'GPS-saved and manually selected Cairo locations remain valid',
      () async {
        await PrayerTimesService.saveLocation(
          _position(30.0444, 31.2357),
          'القاهرة',
        );
        expect(await PrayerTimesService.getSavedLocation(), isNotNull);

        await PrayerTimesService.setManualLocation(
          latitude: 30.0444,
          longitude: 31.2357,
          city: 'القاهرة',
        );
        final manual = await PrayerTimesService.getSavedLocation();
        expect(manual?['latitude'], 30.0444);
        expect(manual?['longitude'], 31.2357);
      },
    );

    test(
      'legacy persisted Cairo fallback is not returned as saved location',
      () async {
        SharedPreferences.setMockInitialValues({
          'saved_latitude': 30.0444,
          'saved_longitude': 31.2357,
          'saved_city': 'القاهرة',
        });

        expect(await PrayerTimesService.getSavedLocation(), isNull);
      },
    );
  });
}

Position _position(double latitude, double longitude) => Position(
  latitude: latitude,
  longitude: longitude,
  accuracy: 1,
  altitude: 0,
  altitudeAccuracy: 0,
  heading: 0,
  headingAccuracy: 0,
  speed: 0,
  speedAccuracy: 0,
  timestamp: DateTime.now(),
);
