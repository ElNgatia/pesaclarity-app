import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../data/database/database_providers.dart';
import '../../backup/application/restore_after_setup.dart';
import '../../spaces/application/space_manager.dart';
import '../../spaces/data/space_files.dart';

/// The ways out when Pesa Clarity cannot open its secure storage and Try
/// again has already failed. The records on the phone cannot be opened
/// without it, so both erase everything on the phone first, as Delete all
/// my data does, and close the app, which then opens at setup.
///
/// Online backups and the sign-in on the server stay: reaching them needs
/// the session and the backup settings, which are in the storage that
/// cannot be read.
class StorageWayOut {
  const StorageWayOut(this._ref);

  final Ref _ref;

  /// Erases everything and closes the app; it opens at setup.
  Future<void> startAgain() async {
    await _erase();
    await _ref.read(appRestarterProvider).restart();
  }

  /// Erases everything and closes the app; it opens at setup, then at
  /// Backup and restore, to restore as on a new phone.
  ///
  /// The next start writes a new database key into the emptied storage, and
  /// the restore puts the backup under that key.
  Future<void> restoreFromBackup() async {
    await _erase();
    await _ref.read(restoreAfterSetupProvider.notifier).ask();
    await _ref.read(appRestarterProvider).restart();
  }

  Future<void> _erase() async {
    if (_ref.read(releasedDatabaseKeyProvider).value == null) {
      // Nothing has opened the databases in this run; reading their
      // providers would.
      await _ref.read(spaceFilesProvider).eraseEverything();
      return;
    }
    // Opened before the app locked again: closed first.
    await _ref
        .read(spaceManagerProvider)
        .deleteEverything(deleteOnline: false, deleteSignIn: false);
  }
}

final storageWayOutProvider = Provider<StorageWayOut>(StorageWayOut.new);
