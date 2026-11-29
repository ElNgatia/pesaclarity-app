import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:pesaclarity/src/data/secure_storage.dart';
import 'package:pesaclarity/src/features/security/application/app_lock_controller.dart';
import 'package:pesaclarity/src/features/security/data/key_vault.dart';
import 'package:pesaclarity/src/features/security/data/secure_store.dart';
import 'package:pesaclarity/src/features/security/domain/lock_settings.dart';

import '../helpers/fake_app_lock.dart';
import '../helpers/spaces_harness.dart';

/// A [MemorySecureStore] whose next [failReads] reads fail, as the Android
/// Keystore does now and then while the phone is busy or still starting.
class FlakySecureStore extends MemorySecureStore {
  int failReads = 0;
  final written = <String>[];

  @override
  Future<String?> read(String key) async {
    if (failReads > 0) {
      failReads--;
      throw Exception('The Keystore could not decrypt this just now.');
    }
    return super.read(key);
  }

  @override
  Future<void> write(String key, String value) {
    written.add(key);
    return super.write(key, value);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('on Android, a value that cannot be read is an error, not deleted', () {
    expect(appSecureStorage.aOptions.toMap()['resetOnError'], 'false');
  });

  test('erasing everything lets the phone reset that storage', () async {
    const channel = MethodChannel(
      'plugins.it_nomads.com/flutter_secure_storage',
    );
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    await eraseAppSecureStorage();

    // The same storage, with only resetOnError turned on, so a lost
    // Keystore key is replaced instead of failing the delete too.
    expect(calls.single.method, 'deleteAll');
    expect((calls.single.arguments as Map)['options'], {
      ...appSecureStorage.aOptions.toMap(),
      'resetOnError': 'true',
    });
  });

  test('only erasing everything resets it', () {
    final users = [
      for (final f in Directory('lib').listSync(recursive: true))
        if (f is File &&
            f.path.endsWith('.dart') &&
            !f.path.endsWith('secure_storage.dart') &&
            f.readAsStringSync().contains(
              RegExp(r'eraseAppSecureStorage\(|resetOnError: true'),
            ))
          f.path,
    ];
    expect(users, [
      p.join('lib', 'src', 'features', 'spaces', 'data', 'space_files.dart'),
    ]);
  });

  test('the app keeps its secrets in that one storage only', () {
    final others = [
      for (final f in Directory('lib').listSync(recursive: true))
        if (f is File &&
            f.path.endsWith('.dart') &&
            !f.path.endsWith('secure_storage.dart') &&
            f.readAsStringSync().contains('FlutterSecureStorage('))
          f.path,
    ];
    expect(others, isEmpty, reason: 'use appSecureStorage');
  });

  group('a database key that cannot be read', () {
    late FlakySecureStore store;
    late String key;

    setUp(() async {
      store = FlakySecureStore();
      key = await testKeyVault(store).readOrCreateOpenKey();
      store.written.clear();
    });

    Future<ProviderContainer> start() async {
      final container = ProviderContainer(
        overrides: appLockOverrides(store: store),
      );
      addTearDown(container.dispose);
      final settled = Completer<void>();
      container.listen(appLockControllerProvider, (_, next) {
        if (next.status != LockStatus.loading && !settled.isCompleted) {
          settled.complete();
        }
      }, fireImmediately: true);
      await settled.future;
      return container;
    }

    test('is never replaced by a new one', () async {
      // Every read fails while the app starts: the settings, the PIN record
      // and the key itself.
      store.failReads = 10;
      final container = await start();

      expect(
        container.read(appLockControllerProvider).status,
        LockStatus.failed,
      );
      expect(store.written, isNot(contains(KeyVault.plainKeyName)));
      expect(store.values[KeyVault.plainKeyName], key);
    });

    test('opens with the same key once the phone can read it again', () async {
      store.failReads = 10;
      final container = await start();
      expect(
        container.read(appLockControllerProvider).status,
        LockStatus.failed,
      );

      store.failReads = 0;
      await container.read(appLockControllerProvider.notifier).retry();

      expect(
        container.read(appLockControllerProvider).status,
        LockStatus.unlocked,
      );
      expect(store.values[KeyVault.plainKeyName], key);
      expect(store.written, isNot(contains(KeyVault.plainKeyName)));
    });

    test('counts a Try again that fails, and forgets it once the storage '
        'opens', () async {
      store.failReads = 1000;
      final container = await start();
      final lock = container.read(appLockControllerProvider.notifier);
      AppLockState state() => container.read(appLockControllerProvider);
      // The first failure offers only Try again.
      expect(state().failedRetries, 0);

      await lock.retry();
      expect(state().status, LockStatus.failed);
      expect(state().failedRetries, 1);
      await lock.retry();
      expect(state().failedRetries, 2);

      // Try again works after the ways out were offered: the same key, as if
      // nothing had failed.
      store.failReads = 0;
      await lock.retry();
      expect(state().status, LockStatus.unlocked);
      expect(state().failedRetries, 0);
      expect(store.values[KeyVault.plainKeyName], key);
      expect(store.written, isNot(contains(KeyVault.plainKeyName)));
    });
  });

  group('while locked, a PIN record that cannot be read', () {
    const pin = '246810';
    late FlakySecureStore store;

    setUp(() async {
      store = FlakySecureStore();
      final vault = testKeyVault(store);
      await vault.setPin(pin, await vault.readOrCreateOpenKey());
      await vault.writeSettings(const LockSettings(pinSet: true));
    });

    test('fails app lock as at start, and Try again locks it again', () async {
      final container = ProviderContainer(
        overrides: appLockOverrides(store: store),
      );
      addTearDown(container.dispose);
      final lock = container.read(appLockControllerProvider.notifier);
      await until(
        () async =>
            container.read(appLockControllerProvider).status ==
            LockStatus.locked,
      );

      store.failReads = 1;
      expect(await lock.enterPin(pin), PinCheck.wrong);
      expect(
        container.read(appLockControllerProvider).status,
        LockStatus.failed,
      );
      expect(container.read(appLockControllerProvider).failedRetries, 0);
      // Not counted as a wrong PIN.
      expect(store.values[KeyVault.attemptsName], isNull);

      await lock.retry();
      expect(
        container.read(appLockControllerProvider).status,
        LockStatus.locked,
      );
      expect(await lock.enterPin(pin), PinCheck.correct);
      expect(
        container.read(appLockControllerProvider).status,
        LockStatus.unlocked,
      );
    });
  });
}
