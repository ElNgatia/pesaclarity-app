/// A message waiting to be checked (or set aside), as the screens see it:
/// the fields of the stored row, and nothing of how it is stored.
/// Immutable.
class ReviewItemInfo {
  const ReviewItemInfo({
    required this.id,
    required this.institutionId,
    required this.sender,
    required this.receivedAt,
    required this.messageHash,
    required this.reason,
    this.body,
    this.resolvedAt,
  });

  final int id;

  /// The parser pack (and institution) that owns the sender.
  final String institutionId;
  final String sender;
  final DateTime receivedAt;
  final String messageHash;

  /// The message text; null once the item is resolved.
  final String? body;

  /// Why the parser produced no transaction.
  final String reason;
  final DateTime? resolvedAt;

  @override
  bool operator ==(Object other) =>
      other is ReviewItemInfo &&
      other.id == id &&
      other.institutionId == institutionId &&
      other.sender == sender &&
      other.receivedAt == receivedAt &&
      other.messageHash == messageHash &&
      other.body == body &&
      other.reason == reason &&
      other.resolvedAt == resolvedAt;

  @override
  int get hashCode => Object.hash(
    id,
    institutionId,
    sender,
    receivedAt,
    messageHash,
    body,
    reason,
    resolvedAt,
  );
}
