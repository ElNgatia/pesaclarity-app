import 'dart:convert';

import '../../../core/backup/backup.dart';
import '../../../domain/backup/backup_settings.dart';
import 'key_value_store.dart';

export '../../../domain/backup/backup_settings.dart';

/// Reads and writes [BackupSettings] and the backup secrets.
///
/// Everything lives in secure storage rather than the database, so a restore
/// replaces the data without touching where backups go.
class BackupSettingsRepository {
  BackupSettingsRepository(this._store);

  final KeyValueStore _store;

  static const _settingsKey = 'pesaclarity.backup.settings.v1';
  static const _passphraseKey = 'pesaclarity.backup.passphrase.v1';
  static const _recoveryKeyKey = 'pesaclarity.backup.recovery.v1';

  Future<BackupSettings> load() async {
    final isSetUp = await readSecrets() != null;
    final raw = await _store.read(_settingsKey);
    if (raw == null) return BackupSettings(isSetUp: isSetUp);
    final Map<String, Object?> json;
    try {
      json = jsonDecode(raw) as Map<String, Object?>;
    } on Object {
      return BackupSettings(isSetUp: isSetUp);
    }
    Set<BackupLocationId> ids(Object? names) => {
      for (final name in (names as List<Object?>? ?? const []))
        for (final id in BackupLocationId.values)
          if (id.name == name) id,
    };
    final folderUri = json['folderUri'] as String?;
    final lastAt = json['lastSuccessAt'] as String?;
    return BackupSettings(
      isSetUp: isSetUp,
      enabled: ids(json['enabled']),
      folder: folderUri == null
          ? null
          : DeviceFolder(
              uri: folderUri,
              name: json['folderName'] as String? ?? 'Chosen folder',
            ),
      lastSuccessAt: lastAt == null ? null : DateTime.tryParse(lastAt),
      lastSuccessTo: ids(json['lastSuccessTo']),
      vaultPending: json['vaultPending'] == true,
      pendingOnlineDeletes: {
        if (json['pendingOnlineDeletes'] case final Map<String, Object?> map)
          for (final MapEntry(:key, :value) in map.entries)
            key: ?DateTime.tryParse(value is String ? value : ''),
      },
    );
  }

  Future<void> save(BackupSettings settings) => _store.write(
    _settingsKey,
    jsonEncode({
      'enabled': [for (final id in settings.enabled) id.name],
      'folderUri': settings.folder?.uri,
      'folderName': settings.folder?.name,
      'lastSuccessAt': settings.lastSuccessAt?.toUtc().toIso8601String(),
      'lastSuccessTo': [for (final id in settings.lastSuccessTo) id.name],
      'vaultPending': settings.vaultPending,
      'pendingOnlineDeletes': {
        for (final MapEntry(:key, :value)
            in settings.pendingOnlineDeletes.entries)
          key: value.toUtc().toIso8601String(),
      },
    }),
  );

  /// The passphrase and recovery key new backups are written with.
  ///
  /// Kept on the phone so scheduled backups run without asking. The recovery
  /// key is never shown again after setup.
  Future<BackupSecrets?> readSecrets() async {
    final passphrase = await _store.read(_passphraseKey);
    final recovery = await _store.read(_recoveryKeyKey);
    if (passphrase == null || recovery == null) return null;
    try {
      return BackupSecrets(
        passphrase: passphrase,
        recoveryKey: RecoveryKey.fromBytes(base64Decode(recovery)),
      );
    } on Object {
      return null;
    }
  }

  Future<void> writeSecrets(BackupSecrets secrets) async {
    await _store.write(_passphraseKey, secrets.passphrase);
    await _store.write(
      _recoveryKeyKey,
      base64Encode(secrets.recoveryKey.bytes),
    );
  }
}
