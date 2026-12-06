import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prayer_reconciliation_lock/prayer_reconciliation_lock.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel(AndroidPrayerReconciliationLock.channelName);
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test(
    'acquires before the body and releases after successful completion',
    () async {
      final calls = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        if (call.method == 'acquire') {
          expect(call.arguments['timeoutMillis'], 30000);
          return 'lease-1';
        }
        expect(call.arguments['token'], 'lease-1');
        return null;
      });

      final value = await AndroidPrayerReconciliationLock(channel: channel)
          .protect(() async {
            calls.add('body');
            return 42;
          });

      expect(value, 42);
      expect(calls, ['acquire', 'body', 'release']);
    },
  );

  test('releases the native lease when the protected body throws', () async {
    final calls = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      if (call.method == 'acquire') return 'lease-2';
      return null;
    });

    await expectLater(
      AndroidPrayerReconciliationLock(channel: channel).protect<void>(() async {
        throw StateError('reconciliation failed');
      }),
      throwsA(isA<StateError>()),
    );
    expect(calls, ['acquire', 'release']);
  });

  test('does not invoke the body when native acquisition times out', () async {
    var bodyCalls = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      throw PlatformException(code: 'timeout', message: 'lock busy');
    });

    await expectLater(
      AndroidPrayerReconciliationLock(channel: channel).protect<void>(() async {
        bodyCalls++;
      }),
      throwsA(isA<PlatformException>()),
    );
    expect(bodyCalls, 0);
  });
}
