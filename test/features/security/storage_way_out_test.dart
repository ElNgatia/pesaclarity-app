// The ways out when the phone has lost the key to Pesa Clarity's secure
// storage: Restore from backup and Start again. The app's own providers on
// real encrypted files, the real "erase everything" and the storage plugin
// answered in memory; made-up data only.
import 'dart:async';
import 'dart:io';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:pesaclarity/src/core/backup/backup.dart';
import 'package:pesaclarity/src/core/time/clock.dart';
import 'package:pesaclarity/src/data/database/app_database.dart';
import 'package:pesaclarity/src/data/database/connection.dart';
import 'package:pesaclarity/src/data/database/database_providers.dart';
import 'package:pesaclarity/src/data/repositories/accounts_repository.dart';
import 'package:pesaclarity/src/data/repositories/transactions_repository.dart';
import 'package:pesaclarity/src/features/backup/application/backup_providers.dart';
import 'package:pesaclarity/src/features/backup/application/restore_after_setup.dart';
import 'package:pesaclarity/src/features/backup/data/backup_settings_repository.dart';
import 'package:pesaclarity/src/features/backup/data/key_value_store.dart';
import 'package:pesaclarity/src/features/backup/data/restore_after_setup_store.dart';
import 'package:pesaclarity/src/features/security/application/app_lock_controller.dart';
import 'package:pesaclarity/src/features/security/application/storage_way_out.dart';
import 'package:pesaclarity/src/features/security/data/key_vault.dart';
import 'package:pesaclarity/src/features/spaces/data/space_files.dart';
import 'package:sqlite3/sqlite3.dart';

import '../../helpers/fake_app_lock.dart';

const _passphrase = 'made-up passphrase';
final _now = DateTime.utc(2026, 11, 20, 9);

class _Restarter implements AppRestarter {
  int restarts = 0;

  @override
  Future<void> restart() async => restarts++;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const paths = MethodChannel('plugins.flutter.io/path_provider');
  const storage = MethodChannel('plugins.it_nomads.com/flutter_secure_storage');

  late Directory app;
  late Directory sdCard;
  late LosableSecureStore store;
  late _Restarter restarter;
  late List<Map<Object?, Object?>> resets;

  setUp(() async {
    app = await Directory.systemTemp.createTemp('storage_way_out_app');
    sdCard = await Directory.systemTemp.createTemp('storage_way_out_sd');
    store = LosableSecureStore();
    restarter = _Restarter();
    resets = [];
    // Every folder the app keeps files in is [app].
    messenger.setMockMethodCallHandler(paths, (call) async => app.path);
    // What the plugin does on Android when told to delete all with
    // resetOnError: every value goes, and a lost key is made afresh.
    messenger.setMockMethodCallHandler(storage, (call) async {
      if (call.method != 'deleteAll') throw MissingPluginException();
      final options = (call.arguments as Map)['options'] as Map;
      resets.add(options);
      if (store.lost && options['resetOnError'] != 'true') {
        throw PlatformException(code: 'Exception encountered');
      }
      store
        ..lost = false
        ..values.clear();
      return null;
    });
    addTearDown(() async {
      messenger
        ..setMockMethodCallHandler(paths, null)
        ..setMockMethodCallHandler(storage, null);
      for (final dir in [app, sdCard]) {
        if (dir.existsSync()) await dir.delete(recursive: true);
      }
    });
  });

  /// Starts the app as the phone would, and waits until app lock settles.
  Future<ProviderContainer> start({bool restoreAfterSetup = false}) async {
    final container = ProviderContainer(
      overrides: [
        ...appLockOverrides(store: store),
        clockProvider.overrideWithValue(() => _now),
        appRestarterProvider.overrideWithValue(restarter),
        backupKeyValueStoreProvider.overrideWithValue(MemoryKeyValueStore()),
        backupKdfParamsProvider.overrideWithValue(
          const KdfParams(memoryKiB: 256, iterations: 1, parallelism: 1),
        ),
        restoreAfterSetupProvider.overrideWith(
          () => RestoreAfterSetup(restoreAfterSetup),
        ),
      ],
    );
    final settled = Completer<void>();
    container.listen(appLockControllerProvider, (_, next) {
      if (next.status != LockStatus.loading && !settled.isCompleted) {
        settled.complete();
      }
    }, fireImmediately: true);
    await settled.future;
    return container;
  }

  /// Closes the app; its databases close in the background.
  Future<void> close(ProviderContainer container) async {
    container.dispose();
    await Future<void>.delayed(const Duration(milliseconds: 300));
  }

  Future<List<String?>> names(ProviderContainer c) async {
    final db = c.read(appDatabaseProvider);
    return [
      for (final t in await db.select(db.transactions).get())
        t.counterpartyName,
    ];
  }

  /// A phone in use: a payment in Personal, backed up to the SD card. The
  /// database key, saved in the secure storage.
  Future<(File, String)> phoneInUse() async {
    final c = await start();
    final cash = await c
        .read(accountsRepositoryProvider)
        .cashAccount(name: 'Cash', openingDate: _now);
    await c
        .read(transactionsRepositoryProvider)
        .add(
          TransactionsCompanion.insert(
            accountId: cash,
            occurredAt: _now,
            amountMinor: 50000,
            direction: TransactionDirection.inflow,
            source: TransactionSource.manual,
            counterpartyName: const Value('PERSONAL TEST PAYER'),
          ),
        );
    await c
        .read(backupSettingsRepositoryProvider)
        .writeSecrets(
          BackupSecrets(
            passphrase: _passphrase,
            recoveryKey: RecoveryKey.generate(),
          ),
        );
    final backup = await c.read(backupServiceProvider).createBackupFile(sdCard);
    await close(c);
    return (backup, store.values[KeyVault.plainKeyName]!);
  }

  /// The phone loses the key to the storage; the app opens and fails, and
  /// so does Try again.
  Future<ProviderContainer> keyLost() async {
    store.lost = true;
    final c = await start();
    expect(c.read(appLockControllerProvider).status, LockStatus.failed);
    await c.read(appLockControllerProvider.notifier).retry();
    expect(c.read(appLockControllerProvider).failedRetries, 1);
    return c;
  }

  List<String> appFiles() => [
    for (final f in app.listSync(recursive: true))
      p.relative(f.path, from: app.path),
  ];

  test('Restore from backup erases the phone; the next start makes a new '
      'key, and the backup opens under it', () async {
    final (backup, oldKey) = await phoneInUse();
    final failed = await keyLost();

    await failed.read(storageWayOutProvider).restoreFromBackup();

    // Everything on the phone is gone, the storage works again, and the
    // app closes, to open at setup and then Backup and restore.
    expect(appFiles(), [RestoreAfterSetupStore.fileName]);
    expect(resets.single['resetOnError'], 'true');
    expect(store.lost, isFalse);
    expect(store.values, isEmpty);
    expect(restarter.restarts, 1);
    await close(failed);

    final c = await start(
      restoreAfterSetup: await const RestoreAfterSetupStore().read(),
    );
    expect(c.read(appLockControllerProvider).status, LockStatus.unlocked);
    expect(c.read(restoreAfterSetupProvider), isTrue);
    final newKey = store.values[KeyVault.plainKeyName];
    expect(newKey, isNotNull);
    expect(newKey, isNot(oldKey));
    expect(await names(c), isEmpty);

    await c
        .read(backupServiceProvider)
        .restoreFromFile(backup, const PassphraseCredential(_passphrase));

    expect(await names(c), ['PERSONAL TEST PAYER']);
    // On the phone, the restored file opens with the new key, not the old.
    final path = (await databaseFile()).path;
    final withNew = sqlite3.open(path);
    addTearDown(withNew.close);
    applyCipherKey(withNew, newKey!);
    expect(
      withNew
          .select('SELECT counterparty_name FROM transactions')
          .map((row) => row.values.single),
      ['PERSONAL TEST PAYER'],
    );
    final withOld = sqlite3.open(path);
    addTearDown(withOld.close);
    applyCipherKey(withOld, oldKey);
    expect(
      () => withOld.select('SELECT * FROM transactions'),
      throwsA(anything),
    );
    expect(store.values[KeyVault.plainKeyName], newKey);
    await close(c);
  });

  test('Start again erases the phone and opens at setup', () async {
    await phoneInUse();
    final failed = await keyLost();

    await failed.read(storageWayOutProvider).startAgain();

    expect(appFiles(), isEmpty);
    expect(store.values, isEmpty);
    expect(restarter.restarts, 1);
    await close(failed);

    final c = await start(
      restoreAfterSetup: await const RestoreAfterSetupStore().read(),
    );
    expect(c.read(appLockControllerProvider).status, LockStatus.unlocked);
    expect(c.read(restoreAfterSetupProvider), isFalse);
    expect(await names(c), isEmpty);
    await close(c);
  });

  test('a phone locked again after it was open closes its databases '
      'before they are erased', () async {
    final c = await start();
    expect(await names(c), isEmpty);
    // Open now, with its journal posted; then the storage fails while
    // locked.
    await Future<void>.delayed(const Duration(milliseconds: 300));
    store.lost = true;

    await c.read(storageWayOutProvider).startAgain();

    expect(appFiles(), isEmpty);
    expect(restarter.restarts, 1);
    await close(c);
  });
}
