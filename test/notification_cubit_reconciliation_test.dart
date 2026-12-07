import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:muslim/features/notifications/cubit/notifications_cubit.dart';
import 'package:muslim/features/notifications/cubit/notifications_state.dart';
import 'package:muslim/features/notifications/services/notification_service.dart';
import 'package:muslim/features/notifications/services/prayer_notification_reconciler.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    NotificationService.resetReconciliationCoalescingForTesting();
  });
  tearDown(NotificationService.resetReconciliationCoalescingForTesting);

  test('prayer toggle exposes partial reconciliation as an error', () async {
    final cubit = NotificationSettingsCubit();
    final emitted = <NotificationSettingsState>[];
    final subscription = cubit.stream.listen(emitted.add);
    await cubit.loadSettings();
    NotificationService.reconciliationOverride = () async =>
        const PrayerReconciliationResult(
          success: true,
          cancellationFailures: [123],
        );

    await cubit.togglePrayerNotifications(false);
    await pumpEventQueue();

    expect(emitted.whereType<NotificationSettingsError>(), hasLength(1));
    expect(emitted.whereType<NotificationSettingsSuccess>(), isEmpty);
    expect(
      (cubit.state as NotificationSettingsLoaded).prayerNotificationsEnabled,
      isFalse,
    );
    await subscription.cancel();
    await cubit.close();
  });

  test(
    'full reconciliation success retains the normal success state',
    () async {
      final cubit = NotificationSettingsCubit();
      final emitted = <NotificationSettingsState>[];
      final subscription = cubit.stream.listen(emitted.add);
      await cubit.loadSettings();
      NotificationService.reconciliationOverride = () async =>
          const PrayerReconciliationResult(success: true);

      await cubit.togglePrayerNotifications(false);
      await pumpEventQueue();

      expect(emitted.whereType<NotificationSettingsError>(), isEmpty);
      expect(emitted.whereType<NotificationSettingsSuccess>(), hasLength(1));
      expect(
        (cubit.state as NotificationSettingsLoaded).prayerNotificationsEnabled,
        isFalse,
      );
      await subscription.cancel();
      await cubit.close();
    },
  );
}
