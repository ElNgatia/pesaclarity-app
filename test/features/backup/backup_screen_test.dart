import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pesaclarity/src/config/flavor.dart';
import 'package:pesaclarity/src/core/backup/backup.dart';
import 'package:pesaclarity/src/core/time/clock.dart';
import 'package:pesaclarity/src/features/auth/application/auth_controller.dart';
import 'package:pesaclarity/src/features/auth/data/session_store.dart';
import 'package:pesaclarity/src/features/auth/domain/auth_models.dart';
import 'package:pesaclarity/src/features/backup/application/backup_providers.dart';
import 'package:pesaclarity/src/features/backup/application/backup_service.dart';
import 'package:pesaclarity/src/features/backup/data/backup_settings_repository.dart';
import 'package:pesaclarity/src/features/backup/data/key_value_store.dart';
import 'package:pesaclarity/src/features/backup/data/vault_client.dart';
import 'package:pesaclarity/src/features/backup/presentation/backup_screen.dart';
import 'package:pesaclarity/src/features/backup/presentation/backup_setup_screen.dart';
import 'package:pesaclarity/src/features/profile/presentation/profile_screen.dart';
import 'package:pesaclarity/src/routing/app_routes.dart';
import 'package:pesaclarity/src/theme/app_theme.dart';

import '../../helpers/fake_auth.dart';
import 'backup_fakes.dart';

final _now = DateTime(2026, 10, 26, 18);

/// Before the vault's backup in the tests, which deleting it then covers.
final _deleteAskedAt = DateTime(2026, 10, 26, 18, 30);

Future<R> _inline<R>(FutureOr<R> Function() work) async => work();

class _Harness {
  _Harness() : store = MemoryKeyValueStore();

  final MemoryKeyValueStore store;
  final documents = FakeDocumentStorage();
  final sharer = FakeFileSharer();
  final printer = FakeDocumentPrinter();
  final data = FakeLocalDataStore(List.generate(2000, (i) => i % 100));
  late final Directory work = Directory.systemTemp.createTempSync('ui');

  /// The phone's clock.
  DateTime now = _now;

  BackupSettingsRepository get repo => BackupSettingsRepository(store);

  List<Override> overrides(AppFlavor flavor) => [
    appFlavorProvider.overrideWithValue(flavor),
    clockProvider.overrideWithValue(() => now),
    backupKeyValueStoreProvider.overrideWithValue(store),
    documentStorageProvider.overrideWithValue(documents),
    fileSharerProvider.overrideWithValue(sharer),
    documentPrinterProvider.overrideWithValue(printer),
    recoveryKeyScratchDirectoryProvider.overrideWithValue(Future.value(work)),
    backupServiceProvider.overrideWith(
      (ref) => BackupService(
        data: data,
        settings: ref.watch(backupSettingsRepositoryProvider),
        workDirectory: () async => work,
        clock: () => _now,
        kdfParams: const KdfParams(
          memoryKiB: 256,
          iterations: 1,
          parallelism: 1,
        ),
        runner: _inline,
      ),
    ),
  ];

  Future<void> pump(
    WidgetTester tester, {
    AppFlavor flavor = AppFlavor.foss,
    List<Override> extra = const [],
  }) async {
    addTearDown(() => work.deleteSync(recursive: true));
    final router = GoRouter(
      initialLocation: AppRoutes.backup,
      routes: [
        GoRoute(
          path: AppRoutes.backup,
          builder: (context, state) => const BackupScreen(),
          routes: [
            GoRoute(
              path: 'setup',
              builder: (context, state) => const BackupSetupScreen(),
            ),
          ],
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [...overrides(flavor), ...extra],
        child: MaterialApp.router(theme: AppTheme.light, routerConfig: router),
      ),
    );
    await tester.pumpAndSettle();
  }
}

Future<void> _setUpSecrets(_Harness h) => h.repo.writeSecrets(
  BackupSecrets(
    passphrase: 'John anapenda chai',
    recoveryKey: RecoveryKey.generate(),
  ),
);

/// Lets file and crypto work finish on the real event loop.
Future<void> _settleWork(WidgetTester tester) async {
  for (var i = 0; i < 300; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump();
    final busy =
        find.byType(LinearProgressIndicator).evaluate().isNotEmpty ||
        find.byType(CircularProgressIndicator).evaluate().isNotEmpty;
    if (!busy && i >= 5) break;
  }
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('shows the design sections before setup', (tester) async {
    final h = _Harness();
    await h.pump(tester);

    expect(find.text('Backup and restore'), findsOneWidget);
    expect(find.textContaining('Set up encrypted backups.'), findsOneWidget);
    expect(find.text('BACK UP TO'), findsOneWidget);
    expect(find.text('Pesa Clarity vault'), findsOneWidget);
    expect(find.text('Available when the vault service opens'), findsOneWidget);
    expect(find.text('Phone or SD card'), findsOneWidget);
    expect(find.text('Back up now'), findsOneWidget);
    expect(find.text('Share a copy'), findsOneWidget);
    expect(find.text('RESTORE FROM'), findsOneWidget);
    expect(find.text('A file on this phone'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.textContaining('Your current data stays until the restore'),
      200,
    );
    expect(
      find.textContaining('Your current data stays until the restore'),
      findsOneWidget,
    );
    // F-Droid build: no Google Drive at all.
    expect(find.text('My Google Drive'), findsNothing);
    expect(find.text('Google Drive'), findsNothing);

    // The vault stays off until a build names its server.
    final vault = tester.widget<SwitchListTile>(
      find.descendant(
        of: find.byKey(const Key('backup-vault')),
        matching: find.byType(SwitchListTile),
      ),
    );
    expect(vault.value, isFalse);
    expect(vault.onChanged, isNull);
  });

  testWidgets('the vault asks for sign-in first', (tester) async {
    SwitchListTile vaultTile() => tester.widget<SwitchListTile>(
      find.descendant(
        of: find.byKey(const Key('backup-vault')),
        matching: find.byType(SwitchListTile),
      ),
    );

    await _Harness().pump(
      tester,
      extra: [
        backupAvailabilityProvider.overrideWithValue(
          const BackupAvailability(vault: true, drive: false, signedIn: false),
        ),
      ],
    );
    expect(find.text('Sign in from Profile to use it'), findsOneWidget);
    expect(vaultTile().onChanged, isNull);

    await _Harness().pump(
      tester,
      extra: [
        backupAvailabilityProvider.overrideWithValue(
          const BackupAvailability(vault: true, drive: false),
        ),
      ],
    );
    expect(
      find.text('Encrypted copies on the Pesa Clarity server'),
      findsOneWidget,
    );
    expect(vaultTile().onChanged, isNotNull);
  });

  testWidgets('the Play build lists Google Drive', (tester) async {
    final h = _Harness();
    await h.pump(tester, flavor: AppFlavor.play);
    expect(find.text('My Google Drive'), findsOneWidget);
    expect(find.text('Google Drive'), findsOneWidget);
  });

  testWidgets('setup shows the recovery key once and needs confirmation', (
    tester,
  ) async {
    final h = _Harness();
    await h.pump(tester);

    await tester.tap(find.text('Set up'));
    await tester.pumpAndSettle();
    expect(find.text('Set up backups'), findsOneWidget);

    await tester.enterText(find.byType(TextFormField).at(0), 'short');
    await tester.enterText(find.byType(TextFormField).at(1), 'short');
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(find.text('Use at least 8 characters.'), findsOneWidget);

    await tester.enterText(find.byType(TextFormField).at(0), 'mvua ya jioni');
    await tester.enterText(find.byType(TextFormField).at(1), 'mvua ya asubuhi');
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(find.text('The two passphrases differ.'), findsOneWidget);

    await tester.enterText(find.byType(TextFormField).at(1), 'mvua ya jioni');
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();

    expect(find.text('Your recovery key'), findsOneWidget);
    final shown = tester
        .widget<SelectableText>(find.byKey(const Key('recovery-key-text')))
        .data!;
    expect(shown.replaceAll(RegExp(r'\s'), ''), hasLength(56));

    await tester.tap(find.text('Print'));
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();
    expect(h.printer.printed, 1);

    await tester.tap(find.text('Share as text'));
    await tester.pumpAndSettle();
    expect(h.sharer.shared.single, contains('Pesa Clarity recovery key'));

    final finish = find.widgetWithText(FilledButton, 'Finish');
    expect(tester.widget<FilledButton>(finish).onPressed, isNull);
    await tester.tap(find.text('I have saved my recovery key somewhere safe'));
    await tester.pumpAndSettle();
    await tester.tap(finish);
    await tester.pumpAndSettle();

    expect(find.textContaining('Ready to back up.'), findsOneWidget);
    final secrets = await h.repo.readSecrets();
    expect(secrets?.passphrase, 'mvua ya jioni');
    expect(
      RecoveryKey.parse(shown.replaceAll(RegExp(r'\s'), '')),
      secrets?.recoveryKey,
    );
  });

  testWidgets('backs up to a chosen folder and shows the time', (tester) async {
    final h = _Harness();
    await _setUpSecrets(h);
    await h.pump(tester);

    await tester.tap(find.text('Phone or SD card'));
    await tester.pumpAndSettle();
    expect(h.documents.folderPicks, 1);
    expect(find.textContaining('Pesa Clarity · offline'), findsOneWidget);

    await tester.tap(find.text('Back up now'));
    await _settleWork(tester);

    expect(h.documents.written.keys, ['pesaclarity-2026-10-26-1800.pcbackup']);
    expect(
      find.text(
        'Backed up today, 18:00. Encrypted with your passphrase before '
        'upload.',
      ),
      findsOneWidget,
    );
  });

  group('with the vault offline', () {
    // Signed in, but renewing the sign-in finds no network.
    final offlineVault = <Override>[
      vaultBaseUrlProvider.overrideWithValue(
        Uri.parse('https://vault.example.test/'),
      ),
      vaultTokenSourceProvider.overrideWithValue(
        SessionVaultTokenSource(
          ({required asked}) =>
              Future.error(const AuthFailure(AuthFailureKind.network)),
        ),
      ),
      vaultHttpClientProvider.overrideWithValue(
        () => MockClient((_) async => throw const SocketException('offline')),
      ),
      backupAvailabilityProvider.overrideWithValue(
        const BackupAvailability(vault: true, drive: false),
      ),
    ];

    Future<void> enable(_Harness h, Set<BackupLocationId> places) async {
      await _setUpSecrets(h);
      await h.repo.save(
        BackupSettings(
          enabled: places,
          folder: const DeviceFolder(uri: 'content://tree/sd', name: 'SD'),
        ),
      );
    }

    testWidgets('backs up to the SD card and says the vault waits', (
      tester,
    ) async {
      final h = _Harness();
      await enable(h, {BackupLocationId.vault, BackupLocationId.deviceFolder});
      await h.pump(tester, extra: offlineVault);

      await tester.tap(find.text('Back up now'));
      await _settleWork(tester);

      expect(h.documents.written, hasLength(1));
      expect(
        find.text(
          'Backed up to SD card. The vault needs a connection; it will back '
          'up when you are online.',
        ),
        findsOneWidget,
      );
      expect((await h.repo.load()).vaultPending, isTrue);
    });

    testWidgets('with only the vault on, says the rest works offline', (
      tester,
    ) async {
      final h = _Harness();
      await enable(h, {BackupLocationId.vault});
      await h.pump(tester, extra: offlineVault);

      await tester.tap(find.text('Back up now'));
      await _settleWork(tester);

      expect(
        find.text(
          'The vault needs a connection. Everything else works offline.',
        ),
        findsOneWidget,
      );
    });

    test('the vault gets its copy once the phone is online', () async {
      final h = _Harness();
      addTearDown(() => h.work.deleteSync(recursive: true));
      await enable(h, {BackupLocationId.vault, BackupLocationId.deviceFolder});
      var online = false;
      final uploads = <String>[];
      final container = ProviderContainer(
        overrides: [
          ...h.overrides(AppFlavor.play),
          vaultBaseUrlProvider.overrideWithValue(
            Uri.parse('https://vault.example.test/'),
          ),
          vaultTokenSourceProvider.overrideWithValue(
            SessionVaultTokenSource(
              ({required asked}) async => online
                  ? 'token'
                  : throw const AuthFailure(AuthFailureKind.network),
            ),
          ),
          vaultHttpClientProvider.overrideWithValue(
            () => MockClient((request) async {
              if (request.method == 'POST') {
                uploads.add(request.headers['X-Backup-Space']!);
                return http.Response('', 201);
              }
              return http.Response('[]', 200);
            }),
          ),
        ],
      );
      addTearDown(container.dispose);
      final backups = container.read(backupControllerProvider.notifier);

      await backups.backUpNow();
      expect(h.documents.written, hasLength(1));
      await backups.catchUp(); // still offline
      expect(uploads, isEmpty);
      expect(h.data.snapshotted, hasLength(1), reason: 'no work offline');

      online = true;
      await backups.catchUp();
      expect(uploads, ['personal']);
      expect((await h.repo.load()).vaultPending, isFalse);
      expect(h.documents.written, hasLength(1), reason: 'the SD card had it');

      await backups.catchUp();
      expect(uploads, hasLength(1), reason: 'nothing more is owed');
    });
  });

  // The vault takes its token from the sign-in, which on its own waits 15
  // minutes after a renewal that got no answer, so that lost answers in a
  // row do not use up the server's repeats. What the person starts asks
  // the server at once all the same; what the app does by itself waits.
  group('the vault soon after a renewal that got no answer', () {
    late _Harness h;
    late LossyAuthApi server;
    late List<String> requests;

    setUp(() {
      h = _Harness();
      server = LossyAuthApi(clock: () => h.now)
        ..knowSession('refresh-made-up-0001', 'device-test-1');
      requests = [];
    });

    List<Override> vault() => [
      authApiProvider.overrideWithValue(server),
      sessionStoreProvider.overrideWithValue(
        InMemorySessionStore(
          const StoredSession(
            refreshToken: 'refresh-made-up-0001',
            nextRefreshToken: 'next-made-up-token-0001-aaaaaaaaaaaaaaaaaaA',
            accountId: 'account-test-1',
            deviceId: 'device-test-1',
          ),
        ),
      ),
      deviceNameSourceProvider.overrideWithValue(const FakeDeviceNameSource()),
      vaultBaseUrlProvider.overrideWithValue(
        Uri.parse('https://vault.example.test/'),
      ),
      vaultHttpClientProvider.overrideWithValue(
        () => MockClient((request) async {
          if (request.headers['Authorization'] == null) {
            return http.Response('', 401);
          }
          requests.add('${request.method} ${request.url.path}');
          return switch (request.method) {
            'GET' => http.Response(
              jsonEncode([
                {
                  'id': 'v1',
                  'space': 'personal',
                  'created_at': _now.toUtc().toIso8601String(),
                },
              ]),
              200,
            ),
            'POST' => http.Response('', 201),
            _ => http.Response('', 204),
          };
        }),
      ),
    ];

    /// The sign-in's renewal at this start got no answer (the server
    /// rotated, the answer was lost); the server is reachable again.
    Future<void> renewalLost(ProviderContainer container) async {
      await container.read(authControllerProvider.future);
      server.losing = LostAnswer.timedOut;
      await container.read(authControllerProvider.notifier).revalidate();
      server.losing = null;
      server.calls.clear();
      h.now = h.now.add(const Duration(minutes: 2));
    }

    Future<ProviderContainer> start(BackupSettings settings) async {
      addTearDown(() => h.work.deleteSync(recursive: true));
      await _setUpSecrets(h);
      await h.repo.save(settings);
      final container = ProviderContainer(
        overrides: [...h.overrides(AppFlavor.play), ...vault()],
      );
      addTearDown(container.dispose);
      await renewalLost(container);
      return container;
    }

    void expectAskedAtOnce() {
      expect(server.calls, ['refresh']);
      expect(server.events, ['refresh_repeated']);
      expect(server.revoked, isEmpty);
    }

    test('Back up now asks at once', () async {
      final container = await start(
        const BackupSettings(enabled: {BackupLocationId.vault}),
      );

      final report = await container
          .read(backupControllerProvider.notifier)
          .backUpNow();

      expect(requests, ['POST /v1/vault/backups']);
      expect(report.failed, isEmpty);
      expect((await h.repo.load()).vaultPending, isFalse);
      expectAskedAtOnce();
    });

    test('deleting a space\'s online copies asks at once', () async {
      final container = await start(
        const BackupSettings(enabled: {BackupLocationId.vault}),
      );

      final waits = await container
          .read(backupControllerProvider.notifier)
          .deleteOnlineCopies('personal');

      expect(waits, isFalse);
      expect(requests, [
        'GET /v1/vault/backups',
        'DELETE /v1/vault/backups/v1',
      ]);
      expectAskedAtOnce();
    });

    testWidgets('restoring from the vault asks at once', (tester) async {
      await tester.runAsync(() => _setUpSecrets(h));
      await h.pump(tester, flavor: AppFlavor.play, extra: vault());
      final container = ProviderScope.containerOf(
        tester.element(find.byType(BackupScreen)),
      );
      await renewalLost(container);
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(find.text('Vault'), 200);
      await tester.tap(find.text('Vault'));
      await tester.pumpAndSettle();

      expect(
        find.text('Could not reach the vault. Check your connection.'),
        findsNothing,
      );
      expect(find.text('today, 18:00'), findsOneWidget);
      expect(requests, ['GET /v1/vault/backups']);
      expectAskedAtOnce();
    });

    test('the copy the app sends by itself waits until the wait is '
        'over', () async {
      final container = await start(
        BackupSettings(
          enabled: const {BackupLocationId.vault},
          vaultPending: true,
          pendingOnlineDeletes: {'personal': _deleteAskedAt},
        ),
      );
      final backups = container.read(backupControllerProvider.notifier);

      await backups.catchUp();
      expect(server.calls, isEmpty);
      expect(requests, isEmpty);
      final waiting = await h.repo.load();
      expect(waiting.vaultPending, isTrue);
      expect(waiting.pendingOnlineDeletes.keys, ['personal']);

      h.now = h.now.add(AuthController.retryAfterFailure);
      await backups.catchUp();
      expect(requests, [
        'GET /v1/vault/backups',
        'DELETE /v1/vault/backups/v1',
        'GET /v1/vault/backups',
        'POST /v1/vault/backups',
      ]);
      final done = await h.repo.load();
      expect(done.vaultPending, isFalse);
      expect(done.pendingOnlineDeletes, isEmpty);
      expectAskedAtOnce();
    });
  });

  testWidgets('restores from the folder only with the right passphrase', (
    tester,
  ) async {
    final h = _Harness();
    await _setUpSecrets(h);
    await h.pump(tester);
    await tester.tap(find.text('Phone or SD card'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Back up now'));
    await _settleWork(tester);
    final original = h.data.contents;
    h.data.contents = [9, 9, 9];

    await tester.tap(find.text('See backups'));
    await _settleWork(tester);
    expect(find.text('Backups in Pesa Clarity'), findsOneWidget);
    await tester.tap(find.text('today, 18:00'));
    await _settleWork(tester);
    expect(find.text('Restore this backup'), findsOneWidget);

    await tester.enterText(find.byKey(const Key('restore-secret')), 'chai');
    await tester.tap(find.text('Restore'));
    await _settleWork(tester);
    expect(
      find.text('That passphrase or recovery key does not open this backup.'),
      findsOneWidget,
    );
    expect(h.data.replacements, 0);
    expect(h.data.contents, [9, 9, 9]);

    await tester.enterText(
      find.byKey(const Key('restore-secret')),
      'John anapenda chai',
    );
    await tester.tap(find.text('Restore'));
    await _settleWork(tester);
    expect(h.data.replacements, 1);
    expect(h.data.contents, original);
    expect(
      find.text('Restored. Your data is from today, 18:00.'),
      findsOneWidget,
    );
  });

  testWidgets('Profile shows where and when the last backup went', (
    tester,
  ) async {
    final h = _Harness();
    await h.repo.save(
      BackupSettings(
        enabled: const {BackupLocationId.deviceFolder},
        lastSuccessAt: DateTime(2026, 10, 26, 6, 10),
        lastSuccessTo: const {BackupLocationId.deviceFolder},
      ),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: h.overrides(AppFlavor.foss),
        child: MaterialApp(theme: AppTheme.light, home: const ProfileScreen()),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('SD card · today'), findsOneWidget);
    // Unmount so the database's stream queries close inside the fake clock.
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(Duration.zero);
    h.work.deleteSync(recursive: true);
  });
}
