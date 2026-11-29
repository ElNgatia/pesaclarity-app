import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Remembers, while the app closes and opens again, that Backup and restore
/// is to open once setup is done.
///
/// An empty file beside the databases, written after everything else on the
/// phone is erased, so it can be read before the secure storage is.
class RestoreAfterSetupStore {
  const RestoreAfterSetupStore();

  static const fileName = 'restore-after-setup';

  Future<File> _file() async =>
      File(p.join((await getApplicationSupportDirectory()).path, fileName));

  Future<bool> read() async {
    try {
      return await (await _file()).exists();
    } on Exception {
      return false;
    }
  }

  Future<void> write() async => (await _file()).writeAsString('');

  Future<void> clear() async {
    final file = await _file();
    if (await file.exists()) await file.delete();
  }
}

final restoreAfterSetupStoreProvider = Provider<RestoreAfterSetupStore>(
  (ref) => const RestoreAfterSetupStore(),
);
