import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pesaclarity/src/data/secure_storage.dart';
import 'package:pesaclarity/src/features/security/application/app_lock_controller.dart';
import 'package:pesaclarity/src/features/security/data/key_vault.dart';
import 'package:pesaclarity/src/features/security/data/secure_store.dart';

import '../helpers/fake_app_lock.dart';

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
  });
}
