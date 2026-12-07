import 'package:flutter_test/flutter_test.dart';
import 'package:muslim/core/models/saved_location_snapshot.dart';

void main() {
  test('decodes pre-mode v1 snapshots using the previous source semantics', () {
    const prefix =
        '"version":1,"latitude":30.0444,"longitude":31.2357,'
        '"city":"Cairo","checkedAtMillis":1,';

    final fixed = SavedLocationSnapshot.decode('{$prefix"source":"manual"}');
    final automatic = SavedLocationSnapshot.decode('{$prefix"source":"gps"}');

    expect(fixed?.mode, 'fixed');
    expect(fixed?.isManual, isTrue);
    expect(automatic?.mode, 'automatic');
    expect(automatic?.isManual, isFalse);
  });

  test('v2 requires an explicit recognized mode and round-trips it', () {
    final missingMode = SavedLocationSnapshot.decode(
      '{"version":2,"latitude":30.0,"longitude":31.0,'
      '"city":"Cairo","source":"manual","checkedAtMillis":1}',
    );
    final unknownMode = SavedLocationSnapshot.decode(
      '{"version":2,"latitude":30.0,"longitude":31.0,'
      '"city":"Cairo","source":"manual","mode":"other",'
      '"checkedAtMillis":1}',
    );
    const fixed = SavedLocationSnapshot(
      latitude: 30.0444,
      longitude: 31.2357,
      city: 'Cairo',
      source: 'manual',
      mode: 'fixed',
      checkedAtMillis: 1,
    );

    expect(missingMode, isNull);
    expect(unknownMode, isNull);
    expect(SavedLocationSnapshot.decode(fixed.encode())?.mode, 'fixed');
  });
}
