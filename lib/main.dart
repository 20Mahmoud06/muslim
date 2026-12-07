// ignore_for_file: depend_on_referenced_packages

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:flutter/services.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:quran_library/quran_library.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'core/routes/app_router.dart';
import 'core/routes/route_names.dart';
import 'package:flutter_native_splash/flutter_native_splash.dart';
import 'package:timezone/data/latest_all.dart' as tz;
import 'package:muslim/features/notifications/services/notification_service.dart';
import 'package:muslim/features/notifications/services/prayer_notification_background_worker.dart';
import 'package:muslim/features/quran/widgets/quran_font_size_slider.dart';
import 'package:muslim/features/prayer_times/services/location_resume_coordinator.dart';
import 'package:muslim/features/prayer_times/services/prayer_times_service.dart';
import 'package:muslim/core/services/device_time_zone_service.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
  SystemChrome.setPreferredOrientations([
    DeviceOrientation.portraitUp,
    DeviceOrientation.portraitDown,
  ]);

  tz.initializeTimeZones();
  try {
    await NotificationService.initialize();
    debugPrint('✅ تم تهيئة خدمة الإشعارات');
  } catch (e) {
    debugPrint('❌ خطأ في تهيئة خدمة الإشعارات: $e');
  }

  if (defaultTargetPlatform == TargetPlatform.android) {
    try {
      await PrayerNotificationBackgroundWorker.registerIfAndroid();
    } catch (e) {
      debugPrint('Prayer notification background work registration failed: $e');
    }
  }

  // التحقق من حالة الـ onboarding
  final prefs = await SharedPreferences.getInstance();
  final onboardingDone = prefs.getBool('onboarding_done') ?? false;

  // إذا الـ onboarding تم، نجدول التذكيرات اليومية
  if (onboardingDone) {
    final notificationPermission =
        prefs.getBool('notification_permission') ?? false;
    if (notificationPermission) {
      await NotificationService.scheduleDailyReminders();
      debugPrint('✅ تم جدولة التذكيرات اليومية');
    }
  }

  await QuranLibrary.init(
    userBookmarks: {
      0: [
        BookmarkModel(id: 0, colorCode: Colors.green.toARGB32(), name: "أخضر"),
      ],
      1: [
        BookmarkModel(id: 1, colorCode: Colors.yellow.toARGB32(), name: "أصفر"),
      ],
      2: [BookmarkModel(id: 2, colorCode: Colors.red.toARGB32(), name: "أحمر")],
    },
  );

  QuranFontSizeSlider.restoreSavedScale();

  FlutterNativeSplash.remove();

  runApp(const MyApp());
}

class MyApp extends StatefulWidget {
  const MyApp({super.key});

  @override
  State<MyApp> createState() => _MyAppState();
}

class _MyAppState extends State<MyApp> with WidgetsBindingObserver {
  late final LocationResumeCoordinator _locationResumeCoordinator;

  @override
  void initState() {
    super.initState();
    _locationResumeCoordinator = LocationResumeCoordinator(
      isFixedLocation: PrayerTimesService.isManualLocation,
      locationRevision: () => PrayerTimesService.locationRevision.value,
      locationReconciliationKey: (revision) =>
          NotificationService.locationRevisionCoalescingKey(revision: revision),
      checkAutomaticLocation: () async {
        await PrayerTimesService.checkAndUpdateLocation();
      },
      currentTimeZoneKey: () async =>
          (await DeviceTimeZoneService.current()).keySegment,
      refreshPrayerTimesForTimeZone: PrayerTimesService.notifyTimeZoneChanged,
      hasPendingPrayerReconciliation: () =>
          NotificationService.hasPendingPrayerReconciliation,
      reconcilePrayerNotifications: (key) async {
        final result = await NotificationService.reconcilePrayerNotifications(
          coalescingKey: key,
        );
        return NotificationService.isPrayerReconciliationComplete(result);
      },
    );
    unawaited(_locationResumeCoordinator.primeTimeZoneBaseline());
    PrayerTimesService.locationRevision.addListener(_onLocationRevisionChanged);
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    PrayerTimesService.locationRevision.removeListener(
      _onLocationRevisionChanged,
    );
    super.dispose();
  }

  void _onLocationRevisionChanged() {
    final revision = PrayerTimesService.locationRevision.value;
    _locationResumeCoordinator.markLocationReconciliationPending(revision);
    // The active resume owns reconciliation for location changes discovered
    // by its automatic lookup. Its trailing-pass logic handles later changes.
    if (_locationResumeCoordinator.isResumeInFlight) return;
    unawaited(
      _reconcileLocationRevision(revision).catchError((Object error) {
        debugPrint('Prayer schedule reconciliation failed: $error');
      }),
    );
  }

  Future<void> _reconcileLocationRevision(int revision) async {
    final succeeded = await _locationResumeCoordinator
        .reconcileLocationRevision(revision, () async {
          final key = await NotificationService.locationRevisionCoalescingKey(
            revision: revision,
          );
          final result = await NotificationService.reconcilePrayerNotifications(
            coalescingKey: key,
          );
          return NotificationService.isPrayerReconciliationComplete(result);
        });
    if (!succeeded) {
      debugPrint('Prayer schedule reconciliation was incomplete.');
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) return;
    unawaited(
      _locationResumeCoordinator
          .onResume(isAndroid: defaultTargetPlatform == TargetPlatform.android)
          .catchError((Object error) {
            debugPrint(
              'Location/prayer schedule resume refresh failed: $error',
            );
            return false;
          }),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ScreenUtilInit(
      designSize: const Size(360, 690),
      minTextAdapt: true,
      splitScreenMode: true,
      builder: (_, child) {
        return GetMaterialApp(
          debugShowCheckedModeBanner: false,
          theme: ThemeData(fontFamily: 'cairo'),
          locale: const Locale('ar'),
          supportedLocales: const [Locale('ar')],
          localizationsDelegates: const [
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          onGenerateRoute: AppRouter.generateRoute,
          initialRoute: RouteNames.splash,
        );
      },
    );
  }
}
