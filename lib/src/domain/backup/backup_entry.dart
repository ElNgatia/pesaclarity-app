import '../spaces/space.dart';

/// One backup file at a location, as listed for restore.
final class BackupEntry {
  const BackupEntry({
    required this.id,
    required this.name,
    required this.createdAt,
    this.sizeBytes,
    this.space = personalSpaceId,
  });

  /// The location's own handle: a vault id, Drive file id or document URI.
  final String id;
  final String name;
  final DateTime createdAt;
  final int? sizeBytes;

  /// Which space this is a copy of.
  final String space;
}

/// A location that is switched on but cannot be reached.
final class BackupLocationException implements Exception {
  const BackupLocationException(this.message, {this.offline = false});

  /// Copy for a location the phone could not reach for want of a
  /// connection.
  const BackupLocationException.offline(this.message) : offline = true;

  final String message;

  /// Whether the phone could not reach the location for want of a
  /// connection, so trying again online should work.
  final bool offline;

  @override
  String toString() => 'BackupLocationException: $message';
}
