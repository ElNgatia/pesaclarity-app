// The screen that says Pesa Clarity could not open its secure storage, for
// the accessibility check (tool/accessibility.sh): once Try again has
// failed, with Restore from backup and Start again, and each confirmation,
// at every text size, in light and dark. Not marketing screenshots, so
// tool/screenshots.sh skips them.
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pesaclarity/src/features/security/presentation/lock_screen.dart';

import '../helpers/fake_app_lock.dart';
import 'harness.dart';

void main() {
  if (!checkAccessibility) return;
  screenshot('storage-failed', (tester) async {
    final store = LosableSecureStore()..lost = true;
    await tester.pumpWidget(
      ProviderScope(
        overrides: appLockOverrides(store: store),
        child: shotApp(const AppLockGate(child: SizedBox.shrink())),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    await snap(tester);

    for (final (option, variant) in [
      ('Restore from backup', 'storage-failed-restore'),
      ('Start again', 'storage-failed-start-again'),
    ]) {
      await tester.ensureVisible(find.text(option));
      await tester.pumpAndSettle();
      await tester.tap(find.text(option));
      await tester.pumpAndSettle();
      await snap(tester, variant: variant);
      await tester.tap(find.text('Keep'));
      await tester.pumpAndSettle();
    }
  });
}
