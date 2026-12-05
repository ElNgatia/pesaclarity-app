import '../enums.dart';

/// A transaction typed in by hand, as its Edit form fills in from it
/// (decision 0036). Immutable.
class ManualEntry {
  const ManualEntry({
    required this.id,
    required this.accountId,
    required this.occurredAt,
    required this.amountMinor,
    required this.currency,
    required this.direction,
    this.counterpartyName,
    this.categoryOverrideId,
  });

  final int id;
  final int accountId;
  final DateTime occurredAt;

  /// Always positive; [direction] says which way it moved.
  final int amountMinor;
  final String currency;
  final TransactionDirection direction;

  /// The other party's name as it was typed.
  final String? counterpartyName;
  final int? categoryOverrideId;

  @override
  bool operator ==(Object other) =>
      other is ManualEntry &&
      other.id == id &&
      other.accountId == accountId &&
      other.occurredAt == occurredAt &&
      other.amountMinor == amountMinor &&
      other.currency == currency &&
      other.direction == direction &&
      other.counterpartyName == counterpartyName &&
      other.categoryOverrideId == categoryOverrideId;

  @override
  int get hashCode => Object.hash(
    id,
    accountId,
    occurredAt,
    amountMinor,
    currency,
    direction,
    counterpartyName,
    categoryOverrideId,
  );
}
