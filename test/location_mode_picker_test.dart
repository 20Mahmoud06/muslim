import 'dart:ui' show Tristate;

import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:muslim/core/data/cities_data.dart';
import 'package:muslim/features/notifications/services/notification_service.dart';
import 'package:muslim/features/prayer_times/services/prayer_times_service.dart';
import 'package:muslim/features/prayer_times/widgets/location_mode_picker.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    PrayerTimesService.resetLocationStateForTesting();
    NotificationService.resetReconciliationCoalescingForTesting();
    LocationModePicker.fixedLocationSaveOverride = null;
  });

  tearDown(() {
    PrayerTimesService.resetLocationStateForTesting();
    NotificationService.resetReconciliationCoalescingForTesting();
    LocationModePicker.fixedLocationSaveOverride = null;
  });

  Future<void>? pickerOperation;
  Widget host() => ScreenUtilInit(
    designSize: const Size(360, 690),
    builder: (_, _) => MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () {
              pickerOperation = LocationModePicker.show(context);
            },
            child: const Text('Open location modes'),
          ),
        ),
      ),
    ),
  );

  testWidgets('automatic selected state is exposed to accessibility services', (
    tester,
  ) async {
    await tester.pumpWidget(host());
    await tester.tap(find.text('Open location modes'));
    await tester.pumpAndSettle();

    final selected = find.bySemanticsLabel('الموقع التلقائي، المحدد حاليًا');
    expect(selected, findsOneWidget);
    expect(
      tester.getSemantics(selected).flagsCollection.isSelected,
      Tristate.isTrue,
    );
    expect(find.bySemanticsLabel('موقع ثابت، المحدد حاليًا'), findsNothing);
  });

  testWidgets(
    'failed Fixed snapshot save shows an error and leaves mode unchanged',
    (tester) async {
      LocationModePicker.fixedLocationSaveOverride = (_) async {
        throw StateError('simulated persisted snapshot failure');
      };
      await tester.pumpWidget(host());
      await tester.tap(find.text('Open location modes'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('موقع ثابت'));
      await tester.pumpAndSettle();
      expect(find.text('اختر مدينتك'), findsOneWidget);
      final visibleCity = cities
          .map((city) => city.nameAr)
          .firstWhere((name) => find.text(name).evaluate().isNotEmpty);
      await tester.tap(find.text(visibleCity).first);
      await tester.pumpAndSettle();
      await pickerOperation;
      await tester.pump();

      expect(find.byType(SnackBar), findsOneWidget);
      expect(find.textContaining('تعذر حفظ الموقع الثابت'), findsOneWidget);
      expect(await PrayerTimesService.isManualLocation(), isFalse);
    },
  );
}
