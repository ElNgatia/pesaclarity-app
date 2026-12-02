import '../../core/backup/recovery_key.dart';

/// Places a backup can be sent to automatically and restored from.
enum BackupLocationId { vault, drive, deviceFolder }

/// A folder the user chose with the system picker.
final class DeviceFolder {
  const DeviceFolder({required this.uri, required this.name});

  final String uri;
  final String name;

  @override
  bool operator ==(Object other) =>
      other is DeviceFolder && other.uri == uri && other.name == name;

  @override
  int get hashCode => Object.hash(uri, name);
}

/// Where backups go and when one last succeeded.
final class BackupSettings {
  const BackupSettings({
    this.isSetUp = false,
    this.enabled = const {},
    this.folder,
    this.lastSuccessAt,
    this.lastSuccessTo = const {},
    this.vaultPending = false,
    this.pendingOnlineDeletes = const {},
  });

  /// Whether a passphrase and recovery key exist on this phone.
  final bool isSetUp;
  final Set<BackupLocationId> enabled;
  final DeviceFolder? folder;
  final DateTime? lastSuccessAt;
  final Set<BackupLocationId> lastSuccessTo;

  /// Whether the last backup could not reach the vault for want of a
  /// connection, so it goes there once the phone is online.
  final bool vaultPending;

  /// Spaces whose online copies are still to be deleted, by space id, with
  /// when that was asked: copies made afterwards stay.
  final Map<String, DateTime> pendingOnlineDeletes;

  BackupSettings copyWith({
    bool? isSetUp,
    Set<BackupLocationId>? enabled,
    DeviceFolder? folder,
    DateTime? lastSuccessAt,
    Set<BackupLocationId>? lastSuccessTo,
    bool? vaultPending,
    Map<String, DateTime>? pendingOnlineDeletes,
  }) => BackupSettings(
    isSetUp: isSetUp ?? this.isSetUp,
    enabled: enabled ?? this.enabled,
    folder: folder ?? this.folder,
    lastSuccessAt: lastSuccessAt ?? this.lastSuccessAt,
    lastSuccessTo: lastSuccessTo ?? this.lastSuccessTo,
    vaultPending: vaultPending ?? this.vaultPending,
    pendingOnlineDeletes: pendingOnlineDeletes ?? this.pendingOnlineDeletes,
  );
}

/// The passphrase and recovery key every new backup is encrypted for.
final class BackupSecrets {
  const BackupSecrets({required this.passphrase, required this.recoveryKey});

  final String passphrase;
  final RecoveryKey recoveryKey;

  @override
  String toString() => 'BackupSecrets(redacted)';
}
