import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// The secure storage every part of the app uses: the database key and the
/// app lock, the signed-in session, the backup's passphrase and recovery key,
/// and a few small settings.
///
/// On Android, `flutter_secure_storage` by default (`resetOnError: true`)
/// deletes a value it cannot decrypt, and every value and its Keystore key
/// when the key itself cannot be used, and then answers as if nothing had
/// been saved. For the database key that is the worst answer: the app takes
/// it for a first start and makes a new key, and every record already on the
/// phone can no longer be opened, though the database file is still there.
/// The session, the backup's recovery key and the PIN would go the same way,
/// for good, after one bad read.
///
/// With it off, a value that cannot be read is an error and nothing is
/// deleted. The app shows that it could not open its secure storage and lets
/// the person try again, which is enough when the Keystore was busy or the
/// phone was still starting; signing in keeps the session it could not read
/// (see `AuthController`). When the Keystore key is really gone, the values
/// were lost with it either way; the difference is that the app says so
/// instead of starting again on top of them, and once Try again has failed
/// it offers to restore from a backup or start again, both of which erase
/// everything first ([eraseAppSecureStorage]).
const appSecureStorage = FlutterSecureStorage(
  aOptions: AndroidOptions(resetOnError: false),
);

/// Deletes every value in [appSecureStorage], and on Android its key too
/// when the phone can no longer use it. Only for erasing everything, once
/// the person has asked for it.
///
/// When the Keystore key is lost, every call to [appSecureStorage] fails
/// before it starts, a delete as much as a read, so its own `deleteAll()`
/// would leave the storage unreadable for good and the app could never
/// start again. This one call is made with `resetOnError: true` and the
/// same storage otherwise: the plugin then deletes the values it cannot
/// read, the key that wrapped them and the Keystore key, starts afresh, and
/// deletes all. When the storage still works it deletes the values only, as
/// `deleteAll()` does.
///
/// If the storage had not opened before in this run, the plugin keeps that
/// setting for its later calls too, so the app closes straight after (see
/// `AppRestarter`).
Future<void> eraseAppSecureStorage() => appSecureStorage.deleteAll(
  aOptions: appSecureStorage.aOptions.copyWith(resetOnError: true),
);
