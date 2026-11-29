// The screen that says Pesa Clarity could not open its secure storage: Try
// again first, and only once it has failed, Restore from backup and Start
// again, each asked first. Made-up data only.
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pesaclarity/src/data/database/app_database.dart';
import 'package:pesaclarity/src/data/repositories/onboarding_repository.dart';
import 'package:pesaclarity/src/features/backup/application/backup_providers.dart';
import 'package:pesaclarity/src/features/backup/application/restore_after_setup.dart';
import 'package:pesaclarity/src/features/backup/data/key_value_store.dart';
import 'package:pesaclarity/src/features/backup/data/restore_after_setup_store.dart';
import 'package:pesaclarity/src/features/security/data/key_vault.dart';
import 'package:pesaclarity/src/features/security/domain/lock_settings.dart';
import 'package:pesaclarity/src/features/spaces/data/space_files.dart';

import '../helpers/fake_app_lock.dart';
import '../helpers/test_app.dart';

const _failed = 'Pesa Clarity could not open its secure storage.';
const _mayNotOpen =
    'It still did not open. If it keeps failing, the phone may have lost its '
    'key, and the records on this phone may not open again.';
const _home = 'Safe to spend today';
const _welcome = 'Know what you can spend today.';
const _pin = '246810';

/// What "erase everything" does on the phone: the files go, and the
/// storage is emptied and works again.
class _Files implements SpaceFiles {
  _Files(this.store);

  final LosableSecureStore store;
  int erased = 0;

  /// Set when the phone will not let the storage be reset either.
  bool fails = false;

  @override
  Future<void> deleteDatabase(String spaceId) async {}

  @override
  Future<void> eraseEverything() async {
    if (fails) throw PlatformException(code: 'Exception encountered');
    erased++;
    store
      ..lost = false
      ..values.clear();
  }

  @override
  Future<Directory> keptDirectory() async =>
      Directory.systemTemp.createTemp('kept');
}

class _Restarter implements AppRestarter {
  int restarts = 0;

  @override
  Future<void> restart() async => restarts++;
}

class _Marker implements RestoreAfterSetupStore {
  bool written = false;

  @override
  Future<bool> read() async => written;

  @override
  Future<void> write() async => written = true;

  @override
  Future<void> clear() async => written = false;
}

void main() {
  late LosableSecureStore store;
  late _Files files;
  late _Restarter restarter;
  late _Marker marker;
  late AppDatabase db;

  setUp(() {
    store = LosableSecureStore();
    files = _Files(store);
    restarter = _Restarter();
    marker = _Marker();
    db = openTestDatabase();
  });

  /// Opens the app, as `main` does: it reads whether Backup and restore is
  /// to open after setup.
  Future<void> launch(WidgetTester tester) async {
    final restore = await marker.read();
    await pumpApp(
      tester,
      db: db,
      secureStore: store,
      overrides: [
        spaceFilesProvider.overrideWithValue(files),
        appRestarterProvider.overrideWithValue(restarter),
        restoreAfterSetupStoreProvider.overrideWithValue(marker),
        restoreAfterSetupProvider.overrideWith(
          () => RestoreAfterSetup(restore),
        ),
        backupKeyValueStoreProvider.overrideWithValue(MemoryKeyValueStore()),
      ],
    );
  }

  /// A phone that finished setup, whose storage then loses its key.
  Future<String> keyLost() async {
    await DriftOnboardingRepository(db).markComplete();
    final key = await testKeyVault(store).readOrCreateOpenKey();
    store.lost = true;
    return key;
  }

  Future<void> tap(WidgetTester tester, String text) async {
    await tester.tap(find.text(text));
    await tester.pumpAndSettle();
  }

  Future<void> enterPin(WidgetTester tester, String pin) async {
    for (final digit in pin.split('')) {
      await tester.tap(find.widgetWithText(TextButton, digit));
      await tester.pump();
    }
    await tester.pumpAndSettle();
  }

  void expectWaysOut({required bool shown}) {
    final matcher = shown ? findsOneWidget : findsNothing;
    expect(find.text(_mayNotOpen), matcher);
    expect(find.text('Restore from backup'), matcher);
    expect(find.text('Start again'), matcher);
  }

  testAppWidgets('offers only Try again until Try again has failed', (
    tester,
  ) async {
    await keyLost();
    await launch(tester);

    expect(find.text(_failed), findsOneWidget);
    expect(find.text('Try again'), findsOneWidget);
    expectWaysOut(shown: false);

    await tap(tester, 'Try again');
    expect(find.text(_failed), findsOneWidget);
    expectWaysOut(shown: true);
    expect(files.erased, 0);
  });

  testAppWidgets('a Try again that works opens as usual, with the same key', (
    tester,
  ) async {
    final key = await keyLost();
    await launch(tester);
    await tap(tester, 'Try again');
    expectWaysOut(shown: true);

    // The phone answers again.
    store.lost = false;
    await tap(tester, 'Try again');

    expect(find.text(_home), findsOneWidget);
    expect(find.text(_failed), findsNothing);
    expect(store.values[KeyVault.plainKeyName], key);
  });

  testAppWidgets('Start again asks, and only then erases and restarts', (
    tester,
  ) async {
    final key = await keyLost();
    await launch(tester);
    await tap(tester, 'Try again');

    await tap(tester, 'Start again');
    expect(find.text('Start again?'), findsOneWidget);
    expect(
      find.text(
        'Everything on this phone is erased: every space, record and '
        'setting. Pesa Clarity then closes and opens at setup. Your online '
        'backups and your sign-in stay as they are.',
      ),
      findsOneWidget,
    );
    // Keep leaves everything as it was.
    await tap(tester, 'Keep');
    expect(find.text('Start again?'), findsNothing);
    expect(files.erased, 0);
    expect(restarter.restarts, 0);
    expect(store.values[KeyVault.plainKeyName], key);
    expectWaysOut(shown: true);

    await tap(tester, 'Start again');
    await tap(tester, 'Erase everything');

    expect(files.erased, 1);
    expect(store.values, isEmpty);
    expect(restarter.restarts, 1);
    expect(marker.written, isFalse);

    // The next start is a new phone's.
    db = openTestDatabase();
    await launch(tester);
    expect(find.text(_welcome), findsOneWidget);
  });

  testAppWidgets('Restore from backup asks, erases, then opens Backup and '
      'restore once setup is done', (tester) async {
    final oldKey = await keyLost();
    await launch(tester);
    await tap(tester, 'Try again');

    await tap(tester, 'Restore from backup');
    expect(find.text('Restore from a backup?'), findsOneWidget);
    expect(
      find.text(
        'The records on this phone cannot be opened, so they are erased and '
        'replaced by your backup. Pesa Clarity then closes: open it again, '
        'set it up, and Backup and restore opens. You need the backup\'s '
        'passphrase or recovery key, and for a vault backup, to sign in '
        'during setup.',
      ),
      findsOneWidget,
    );
    await tap(tester, 'Keep');
    expect(files.erased, 0);
    expect(marker.written, isFalse);
    expect(restarter.restarts, 0);

    await tap(tester, 'Restore from backup');
    await tap(tester, 'Erase and restore');
    expect(files.erased, 1);
    expect(marker.written, isTrue);
    expect(restarter.restarts, 1);

    // Opened again: setup, as on a new phone, under a new key.
    db = openTestDatabase();
    await launch(tester);
    expect(find.text(_welcome), findsOneWidget);
    final newKey = store.values[KeyVault.plainKeyName];
    expect(newKey, isNotNull);
    expect(newKey, isNot(oldKey));

    await finishOnboarding(tester);
    expect(find.widgetWithText(AppBar, 'Backup and restore'), findsOneWidget);
    expect(find.text('A file on this phone'), findsOneWidget);
    expect(marker.written, isFalse);

    // Only once: the next start opens on Home.
    await launch(tester);
    expect(find.text(_home), findsOneWidget);
  });

  testAppWidgets('says so when even erasing fails, and stays', (tester) async {
    await keyLost();
    files.fails = true;
    await launch(tester);
    await tap(tester, 'Try again');

    await tap(tester, 'Start again');
    await tap(tester, 'Erase everything');

    expect(
      find.text(
        'Pesa Clarity could not erase everything. Remove the app and '
        'install it again; your online backups stay as they are.',
      ),
      findsOneWidget,
    );
    expect(restarter.restarts, 0);
    expectWaysOut(shown: true);
    // The options can be tried again.
    files.fails = false;
    await tap(tester, 'Start again');
    await tap(tester, 'Erase everything');
    expect(files.erased, 1);
    expect(restarter.restarts, 1);
  });

  testAppWidgets('works the same when the storage fails while locked', (
    tester,
  ) async {
    await DriftOnboardingRepository(db).markComplete();
    final vault = testKeyVault(store);
    await vault.setPin(_pin, await vault.readOrCreateOpenKey());
    await vault.writeSettings(const LockSettings(pinSet: true));
    await launch(tester);
    expect(find.text('Enter your PIN'), findsOneWidget);

    store.lost = true;
    await enterPin(tester, _pin);
    expect(find.text(_failed), findsOneWidget);
    expectWaysOut(shown: false);

    await tap(tester, 'Try again');
    expectWaysOut(shown: true);
    await tap(tester, 'Start again');
    await tap(tester, 'Erase everything');
    expect(files.erased, 1);
    expect(restarter.restarts, 1);
  });
}
