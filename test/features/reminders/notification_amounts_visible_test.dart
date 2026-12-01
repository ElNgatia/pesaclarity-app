import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pesaclarity/src/features/reminders/application/reminders_controller.dart';
import 'package:pesaclarity/src/features/security/application/app_lock_controller.dart';
import 'package:pesaclarity/src/features/security/domain/lock_settings.dart';

class _FixedLock extends AppLockController {
  _FixedLock(this.hide);

  final bool hide;

  @override
  AppLockState build() => AppLockState(
    status: LockStatus.unlocked,
    settings: LockSettings(hideBalancesOnOpen: hide),
  );
}

void main() {
  bool visible({required bool hide}) {
    final c = ProviderContainer(
      overrides: [
        appLockControllerProvider.overrideWith(() => _FixedLock(hide)),
      ],
    );
    addTearDown(c.dispose);
    return c.read(notificationAmountsVisibleProvider);
  }

  test('amounts show when balances are not hidden on open', () {
    expect(visible(hide: false), isTrue);
  });

  test('amounts are hidden when balances are hidden on open', () {
    expect(visible(hide: true), isFalse);
  });
}
