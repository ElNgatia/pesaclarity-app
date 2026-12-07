import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../../data/database/connection.dart';
import '../../../data/secure_storage.dart';

/// The files a space lives in on this phone.
abstract interface class SpaceFiles {
  /// Where locked copies kept for 30 days go.
  Future<Directory> keptDirectory();

  /// Removes [spaceId]'s database file and its sidecars.
  Future<void> deleteDatabase(String spaceId);

  /// Removes every file and secret the app keeps on this phone.
  Future<void> eraseEverything();
}

class DeviceSpaceFiles implements SpaceFiles {
  const DeviceSpaceFiles();

  @override
  Future<Directory> keptDirectory() async {
    final dir = Directory(
      p.join((await getApplicationSupportDirectory()).path, 'kept'),
    );
    return dir.create(recursive: true);
  }

  @override
  Future<void> deleteDatabase(String spaceId) async {
    final file = await databaseFile(spaceId);
    for (final suffix in const ['', '-journal', '-wal', '-shm']) {
      final f = File('${file.path}$suffix');
      if (f.existsSync()) await f.delete();
    }
  }

  @override
  Future<void> eraseEverything() async {
    // One file that cannot go must not leave the rest, nor the key; what
    // failed is thrown at the end so the person is told.
    final failures = <Object>[];
    for (final dir in [
      await getApplicationSupportDirectory(),
      await getApplicationDocumentsDirectory(),
      await getTemporaryDirectory(),
    ]) {
      if (!dir.existsSync()) continue;
      for (final entry in dir.listSync()) {
        try {
          await entry.delete(recursive: true);
        } on FileSystemException catch (e) {
          if (entry.existsSync()) failures.add(e);
        }
      }
    }
    // The database key goes too, so nothing left behind can be opened. Even
    // when the phone has lost the storage's own key, so the app can start
    // again.
    await eraseAppSecureStorage();
    if (failures.isNotEmpty) throw EraseIncomplete(failures);
  }
}

/// Some files could not be deleted by [SpaceFiles.eraseEverything].
final class EraseIncomplete implements Exception {
  const EraseIncomplete(this.failures);

  final List<Object> failures;

  @override
  String toString() => 'EraseIncomplete: $failures';
}

final spaceFilesProvider = Provider<SpaceFiles>(
  (ref) => const DeviceSpaceFiles(),
);

/// Starts the app again after everything is deleted; it opens at setup.
abstract interface class AppRestarter {
  Future<void> restart();
}

/// Closes the app. Not enough on its own: iOS never lets an app close
/// itself, and Android 12 and later only move the task to the back, so
/// the same run, with everything it holds in memory, comes back.
class ClosingAppRestarter implements AppRestarter {
  const ClosingAppRestarter();

  @override
  Future<void> restart() => SystemNavigator.pop();
}

/// Starts the app again in this run: [start] builds a new provider scope,
/// so no state, open database or listener of the old one is left. The same
/// on Android and iOS.
class RebuildingAppRestarter implements AppRestarter {
  const RebuildingAppRestarter(this.start);

  final Future<void> Function() start;

  @override
  Future<void> restart() => start();
}

final appRestarterProvider = Provider<AppRestarter>(
  (ref) => const ClosingAppRestarter(),
);
