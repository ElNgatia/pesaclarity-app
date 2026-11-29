import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/restore_after_setup_store.dart';

/// Whether Backup and restore opens once setup is done, as when the person
/// chose Restore from backup because Pesa Clarity could not open its secure
/// storage. A new phone restores the same way: setup first, then Backup and
/// restore. `main` reads it before the first frame.
class RestoreAfterSetup extends Notifier<bool> {
  RestoreAfterSetup([this._initial = false]);

  final bool _initial;

  @override
  bool build() => _initial;

  /// Asks for it, once everything on the phone is erased.
  Future<void> ask() async {
    await ref.read(restoreAfterSetupStoreProvider).write();
    state = true;
  }

  /// Backup and restore has opened; the next start opens as usual.
  Future<void> done() async {
    state = false;
    await ref.read(restoreAfterSetupStoreProvider).clear();
  }
}

final restoreAfterSetupProvider = NotifierProvider<RestoreAfterSetup, bool>(
  RestoreAfterSetup.new,
);
