// Delete all my data: everything the app keeps on the phone goes, nothing
// rebuilds it, the next start is at setup, and a failure is always shown.
// Synthetic data only.
import 'dart:io';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pesaclarity/src/data/database/app_database.dart';
import 'package:pesaclarity/src/data/database/connection.dart';
import 'package:pesaclarity/src/data/database/database_providers.dart';
import 'package:pesaclarity/src/data/repositories/onboarding_repository.dart';
import 'package:pesaclarity/src/data/repositories/sms_scan_marks_repository.dart';
import 'package:pesaclarity/src/domain/spaces/space.dart';
import 'package:pesaclarity/src/features/spaces/application/space_manager.dart';
import 'package:pesaclarity/src/features/spaces/data/space_files.dart';
import 'package:pesaclarity/src/features/spaces/presentation/manage_spaces_screens.dart';
import 'package:pesaclarity/src/theme/app_theme.dart';

import '../../helpers/fake_app_lock.dart';
import '../../helpers/test_app.dart';

const _pathChannel = MethodChannel('plugins.flutter.io/path_provider');

class _FailingFiles implements SpaceFiles {
  @override
  Future<void> deleteDatabase(String spaceId) async {}

  @override
  Future<void> eraseEverything() async =>
      throw const EraseIncomplete(['synthetic failure']);

  @override
  Future<Directory> keptDirectory() async =>
      Directory.systemTemp.createTemp('kept');
}

class _Restarter implements AppRestarter {
  var restarted = false;

  @override
  Future<void> restart() async => restarted = true;
}

class _NoStore implements ActiveSpaceStore {
  const _NoStore();

  @override
  Future<void> write(String spaceId) async {}

  @override
  Future<void> writeOpenChoice(String choice) async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  late Directory support;
  late Directory documents;
  late Directory cache;

  setUp(() {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    root = Directory.systemTemp.createTempSync('delete-all');
    support = Directory('${root.path}/support')..createSync();
    documents = Directory('${root.path}/documents')..createSync();
    cache = Directory('${root.path}/cache')..createSync();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          _pathChannel,
          (call) async => switch (call.method) {
            'getApplicationSupportDirectory' => support.path,
            'getApplicationDocumentsDirectory' => documents.path,
            'getTemporaryDirectory' => cache.path,
            _ => null,
          },
        );
    FlutterSecureStorage.setMockInitialValues({
      'database_key': 'synthetic-key',
      'look': 'dark',
    });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(_pathChannel, null);
      if (root.existsSync()) root.deleteSync(recursive: true);
    });
  });

  /// Personal's database in its real file, with a record, an SMS import
  /// cursor and onboarding done, plus the files beside it.
  Future<AppDatabase> seededPhone() async {
    final db = AppDatabase(NativeDatabase(await databaseFile()));
    await db.customStatement('SELECT 1');
    await DriftSmsScanMarksRepository(db)
        .markScanned('mpesa', DateTime.utc(2026, 11, 30));
    await DriftOnboardingRepository(db).markComplete();
    await writeActiveSpaceId('shop1');
    File('${cache.path}/receipt.png').writeAsBytesSync([1, 2, 3]);
    File('${documents.path}/export.csv').writeAsStringSync('a,b');
    return db;
  }

  ProviderContainer containerFor(AppDatabase db) {
    final c = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        personalDatabaseProvider.overrideWithValue(db),
        activeSpaceIdProvider.overrideWith(ActiveSpaceId.new),
        activeSpaceStoreProvider.overrideWithValue(const _NoStore()),
        spaceFilesProvider.overrideWithValue(const DeviceSpaceFiles()),
      ],
    );
    addTearDown(c.dispose);
    return c;
  }

  test('a wipe leaves no database, setting, secret, cached file or import '
      'cursor', () async {
    final db = await seededPhone();
    final c = containerFor(db);

    await c
        .read(spaceManagerProvider)
        .deleteEverything(deleteOnline: false, deleteSignIn: false);

    expect(support.listSync(), isEmpty);
    expect(documents.listSync(), isEmpty);
    expect(cache.listSync(), isEmpty);
    expect(await const FlutterSecureStorage().readAll(), isEmpty);
    expect(await readActiveSpaceId(), personalSpaceId);
    // Nothing may open a database again in this run: no SMS import or
    // catch-up can write the file back before the app starts again.
    expect(c.read(databaseFileLockProvider).hold, throwsStateError);

    // The next start opens a database that is empty: no records, no
    // cursor, so nothing is skipped or re-read silently, and setup again.
    final next = AppDatabase(NativeDatabase(await databaseFile()));
    addTearDown(next.close);
    expect(await next.select(next.transactions).get(), isEmpty);
    expect(await next.select(next.appSettings).get(), isEmpty);
    expect(
      await DriftSmsScanMarksRepository(next).scannedUntil('mpesa'),
      isNull,
    );
    expect(await DriftOnboardingRepository(next).isComplete(), isFalse);
  });

  test('a failed wipe throws and frees the database lock', () async {
    final db = openTestDatabase();
    final c = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        personalDatabaseProvider.overrideWithValue(db),
        spaceFilesProvider.overrideWithValue(_FailingFiles()),
      ],
    );
    addTearDown(c.dispose);

    await expectLater(
      c
          .read(spaceManagerProvider)
          .deleteEverything(deleteOnline: false, deleteSignIn: false),
      throwsA(isA<EraseIncomplete>()),
    );
    expect(c.read(databaseFileLockProvider).hold(), isA<Function>());
  });

  testAppWidgets('the next launch after a wipe shows onboarding', (
    tester,
  ) async {
    final next = await tester.runAsync(() async {
      final db = await seededPhone();
      await containerFor(db)
          .read(spaceManagerProvider)
          .deleteEverything(deleteOnline: false, deleteSignIn: false);
      return AppDatabase(NativeDatabase(await databaseFile()));
    });
    addTearDown(next!.close);

    await pumpApp(tester, db: next);
    expect(find.text('Know what you can spend today.'), findsOneWidget);
  });

  testAppWidgets('a failed wipe is shown, never swallowed', (tester) async {
    final db = openTestDatabase();
    final restarter = _Restarter();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ...appLockOverrides(),
          appDatabaseProvider.overrideWithValue(db),
          personalDatabaseProvider.overrideWithValue(db),
          spaceFilesProvider.overrideWithValue(_FailingFiles()),
          appRestarterProvider.overrideWithValue(restarter),
        ],
        child: MaterialApp(
          theme: AppTheme.light,
          home: const DeleteAllScreen(),
        ),
      ),
    );
    await settleFrames(tester);
    await tester.enterText(find.byKey(const Key('delete-all-check')), 'DELETE');
    await tester.pump();
    await tester.tap(find.byKey(const Key('delete-all-confirm')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.text(deleteAllFailedMessage), findsOneWidget);
    expect(tester.takeException(), isA<EraseIncomplete>());
    expect(restarter.restarted, isFalse);

    // Once read, the app starts again rather than stay half-closed.
    await tester.pump(const Duration(seconds: 10));
    await tester.pumpAndSettle();
    expect(restarter.restarted, isTrue);
  });
}
