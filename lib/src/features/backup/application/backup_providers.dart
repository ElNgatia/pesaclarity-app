import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../../config/flavor.dart';
import '../../../core/backup/backup.dart';
import '../../../core/integrity/app_attest.dart';
import '../../../core/integrity/integrity_attestor.dart';
import '../../../core/network/pinned_http_client.dart';
import '../../../core/time/clock.dart';
import '../../auth/application/auth_controller.dart';
import '../../security/data/secure_store.dart';
import '../data/backup_location.dart';
import '../data/backup_settings_repository.dart';
import '../data/backup_sharing.dart';
import '../data/document_storage.dart';
import '../data/drive_client.dart';
import '../data/key_value_store.dart';
import '../data/local_database_backup.dart';
import '../data/vault_client.dart';
import 'backup_service.dart';

final backupKeyValueStoreProvider = Provider<KeyValueStore>(
  (ref) => SecureKeyValueStore(),
);

final backupSettingsRepositoryProvider = Provider<BackupSettingsRepository>(
  (ref) => BackupSettingsRepository(ref.watch(backupKeyValueStoreProvider)),
);

final documentStorageProvider = Provider<DocumentStorage>(
  (ref) => const MethodChannelDocumentStorage(),
);

final fileSharerProvider = Provider<FileSharer>(
  (ref) => const SharePlusFileSharer(),
);

final documentPrinterProvider = Provider<DocumentPrinter>(
  (ref) => const SystemDocumentPrinter(),
);

/// The vault's address; null while the vault is not deployed.
final vaultBaseUrlProvider = Provider<Uri?>((ref) => VaultConfig.uri);

/// A new HTTP client for the vault, pinned to our certificates.
final vaultHttpClientProvider = Provider<http.Client Function()>(
  (ref) =>
      () => IOClient(ref.read(httpClientFactoryProvider).create()),
);

/// The vault signs in with the account's access token.
final vaultTokenSourceProvider = Provider<VaultTokenSource>(
  (ref) => SessionVaultTokenSource(
    ({required asked}) =>
        ref.read(authControllerProvider.notifier).accessToken(asked: asked),
  ),
);

/// Apple App Attest on the iPhone.
final appAttestServiceProvider = Provider<AppAttestService>(
  (ref) => const PlatformAppAttestService(),
);

/// Proves vault uploads come from the genuine app: Play Integrity on Google
/// Play builds, App Attest on iPhone, nothing on F-Droid builds.
final vaultIntegrityProvider = Provider<IntegrityHeaderHook>((ref) {
  final url = ref.watch(vaultBaseUrlProvider);
  if (ref.watch(appFlavorProvider) != AppFlavor.appstore || url == null) {
    return ref.watch(integrityHeaderHookProvider);
  }
  final tokens = ref.watch(vaultTokenSourceProvider);
  final sessions = ref.watch(sessionStoreProvider);
  return IntegrityHeaderHook(
    AppAttestAttestor(
      service: ref.watch(appAttestServiceProvider),
      server: HttpAppAttestServer(
        baseUrl: url,
        // Asked for only in an upload, after the upload's own token: it is
        // in memory by then, so this never starts a renewal of its own.
        accessToken: tokens.accessToken,
        client: IOClient(ref.watch(httpClientFactoryProvider).create()),
      ),
      store: ref.watch(secureStoreProvider),
      accountId: () async => (await sessions.read())?.accountId,
    ),
  );
});

/// Google sign-in for Drive.
///
/// Only a Play build may ever return a working [DriveAuth]; none exists yet,
/// so every build reports Drive as unavailable.
final driveAuthProvider = Provider<DriveAuth>(
  (ref) => const UnavailableDriveAuth(),
);

/// Whether this build may show Google Drive at all.
final driveAllowedProvider = Provider<bool>(
  (ref) => ref.watch(appFlavorProvider).allowsGoogleServices,
);

final localDataStoreProvider = Provider<LocalDataStore>(
  SqlCipherLocalDataStore.new,
);

/// Encryption cost for new backups. Tests lower it.
final backupKdfParamsProvider = Provider<KdfParams>(
  (ref) => KdfParams.recommended,
);

final backupServiceProvider = Provider<BackupService>(
  (ref) => BackupService(
    data: ref.watch(localDataStoreProvider),
    settings: ref.watch(backupSettingsRepositoryProvider),
    workDirectory: () async =>
        Directory(p.join((await getTemporaryDirectory()).path, 'backup')),
    clock: ref.watch(clockProvider),
    kdfParams: ref.watch(backupKdfParamsProvider),
  ),
);

/// Which locations this build and phone can offer, whether or not they are
/// switched on.
final class BackupAvailability {
  const BackupAvailability({
    required this.vault,
    required this.drive,
    this.signedIn = true,
  });

  /// Whether this build has a vault server.
  final bool vault;
  final bool drive;

  /// Whether an account is signed in, which the vault needs.
  final bool signedIn;

  /// Whether the vault can be used now.
  bool get vaultReady => vault && signedIn;
}

final backupAvailabilityProvider = Provider<BackupAvailability>(
  (ref) => BackupAvailability(
    vault: ref.watch(vaultBaseUrlProvider) != null,
    drive: ref.watch(driveAuthProvider).isAvailable,
    signedIn: ref.watch(authControllerProvider).value != null,
  ),
);

/// Backup settings for the screen, with the actions that change them.
final backupControllerProvider =
    AsyncNotifierProvider<BackupController, BackupSettings>(
      BackupController.new,
    );

class BackupController extends AsyncNotifier<BackupSettings> {
  BackupSettingsRepository get _repo =>
      ref.read(backupSettingsRepositoryProvider);

  @override
  Future<BackupSettings> build() =>
      ref.watch(backupSettingsRepositoryProvider).load();

  Future<void> _save(BackupSettings next) async {
    await _repo.save(next);
    state = AsyncData(next);
  }

  /// Stores the passphrase and recovery key for new backups.
  Future<void> completeSetup(BackupSecrets secrets) async {
    await _repo.writeSecrets(secrets);
    state = AsyncData(await _repo.load());
  }

  /// Switches [id] on or off. Switching the phone folder on asks for a
  /// folder first; returns false if the user backs out.
  Future<bool> setEnabled(BackupLocationId id, bool on) async {
    final current = await future;
    var next = current;
    if (on && id == BackupLocationId.deviceFolder) {
      final storage = ref.read(documentStorageProvider);
      final folder = current.folder;
      final usable = folder != null && await storage.canWrite(folder);
      if (!usable) {
        final picked = await storage.pickFolder();
        if (picked == null) return false;
        next = next.copyWith(folder: picked);
      }
    }
    if (on && id == BackupLocationId.drive) {
      final auth = ref.read(driveAuthProvider);
      if (await auth.currentAccount() == null && await auth.signIn() == null) {
        return false;
      }
    }
    await _save(
      next.copyWith(
        enabled: on ? {...next.enabled, id} : ({...next.enabled}..remove(id)),
      ),
    );
    return true;
  }

  /// Asks for a different folder for phone backups.
  Future<void> changeFolder() async {
    final picked = await ref.read(documentStorageProvider).pickFolder();
    if (picked == null) return;
    final current = await future;
    await _save(
      current.copyWith(
        folder: picked,
        enabled: {...current.enabled, BackupLocationId.deviceFolder},
      ),
    );
  }

  /// The location object for [id], or null if it cannot be used now.
  /// [asked] says the person started what it is for, rather than the app by
  /// itself ([VaultBackupLocation.asked]).
  BackupLocation? locationFor(
    BackupLocationId id,
    BackupSettings settings, {
    required bool asked,
  }) {
    switch (id) {
      case BackupLocationId.vault:
        final url = ref.read(vaultBaseUrlProvider);
        return url == null
            ? null
            : VaultBackupLocation(
                baseUrl: url,
                tokens: ref.read(vaultTokenSourceProvider),
                client: ref.read(vaultHttpClientProvider)(),
                integrity: ref.read(vaultIntegrityProvider),
                asked: asked,
              );
      case BackupLocationId.drive:
        final auth = ref.read(driveAuthProvider);
        return auth.isAvailable
            // Google's keys are not ours to pin; Drive uses system trust.
            ? DriveBackupLocation(
                auth,
                client: IOClient(
                  ref.read(httpClientFactoryProvider).createUnpinned(),
                ),
              )
            : null;
      case BackupLocationId.deviceFolder:
        final folder = settings.folder;
        return folder == null
            ? null
            : DeviceFolderLocation(ref.read(documentStorageProvider), folder);
    }
  }

  /// The switched-on locations that can be used now, for what the person
  /// started when [asked].
  List<BackupLocation> activeLocations(
    BackupSettings settings, {
    required bool asked,
  }) => [
    for (final id in BackupLocationId.values)
      if (settings.enabled.contains(id))
        ?locationFor(id, settings, asked: asked),
  ];

  /// Deletes the online copies (the vault and Google Drive) of [spaceId]'s
  /// backups, those made up to [madeBy] when given, for what the person
  /// started when [asked]. Returns the places that could not be reached or
  /// refused; it never throws for them.
  Future<Set<BackupLocationId>> deleteOnlineBackups(
    String spaceId, {
    required bool asked,
    DateTime? madeBy,
  }) async {
    final settings = await future;
    final failed = <BackupLocationId>{};
    for (final id in const [BackupLocationId.vault, BackupLocationId.drive]) {
      final location = locationFor(id, settings, asked: asked);
      if (location == null) continue;
      try {
        for (final entry in await location.list()) {
          if (entry.space != spaceId) continue;
          if (madeBy != null && entry.createdAt.isAfter(madeBy)) continue;
          await location.delete(entry);
        }
      } on Object {
        // Offline, signed out or refused: the other place is still tried.
        failed.add(id);
      }
    }
    return failed;
  }

  /// Deletes the online copies of [spaceId]'s backups now, or, when a place
  /// cannot be reached, remembers to once the phone is online (see
  /// [catchUp]). Returns whether they wait.
  Future<bool> deleteOnlineCopies(String spaceId) async {
    final askedAt = ref.read(clockProvider)();
    if ((await deleteOnlineBackups(
      spaceId,
      asked: true,
      madeBy: askedAt,
    )).isEmpty) {
      return false;
    }
    final current = await _repo.load();
    await _save(
      current.copyWith(
        pendingOnlineDeletes: {
          ...current.pendingOnlineDeletes,
          spaceId: current.pendingOnlineDeletes[spaceId] ?? askedAt,
        },
      ),
    );
    return true;
  }

  /// Does what had to wait for a connection, once the phone has one:
  /// deleting the online copies asked for offline, then the vault's copy
  /// of a backup made offline. Quiet, and cheap while still offline: one
  /// request finds that out before any backup is made.
  Future<void> catchUp() async {
    await _deleteWaitingOnlineCopies();
    final settings = await future;
    if (!settings.vaultPending ||
        !settings.enabled.contains(BackupLocationId.vault)) {
      return;
    }
    // The app's own: it waits after a renewal that failed.
    final vault = locationFor(BackupLocationId.vault, settings, asked: false);
    if (vault == null) return;
    try {
      await vault.list();
    } on BackupLocationException {
      return;
    }
    await ref.read(backupServiceProvider).backUp([vault]);
    state = AsyncData(await _repo.load());
  }

  Future<void> _deleteWaitingOnlineCopies() async {
    final waiting = (await future).pendingOnlineDeletes;
    if (waiting.isEmpty) return;
    final done = <String>{};
    // The app's own: they wait after a renewal that failed.
    for (final MapEntry(key: space, value: askedAt) in waiting.entries) {
      if ((await deleteOnlineBackups(
        space,
        asked: false,
        madeBy: askedAt,
      )).isEmpty) {
        done.add(space);
      } else {
        break; // Still offline: the rest wait too.
      }
    }
    if (done.isEmpty) return;
    final current = await _repo.load();
    await _save(
      current.copyWith(
        pendingOnlineDeletes: {
          for (final MapEntry(:key, :value)
              in current.pendingOnlineDeletes.entries)
            if (!done.contains(key)) key: value,
        },
      ),
    );
  }

  /// Backs up to every switched-on location.
  Future<BackupRunReport> backUpNow() async {
    final settings = await future;
    final report = await ref
        .read(backupServiceProvider)
        .backUp(activeLocations(settings, asked: true));
    state = AsyncData(await _repo.load());
    return report;
  }
}
