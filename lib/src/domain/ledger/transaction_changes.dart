import '../enums.dart';

/// What Edit can change on a transaction typed in by hand (decision 0036):
/// what the add form holds.
class TransactionChanges {
  const TransactionChanges({
    required this.accountId,
    required this.occurredAt,
    required this.amountMinor,
    required this.currency,
    required this.direction,
    this.counterpartyName,
    this.categoryId,
  });

  final int accountId;
  final DateTime occurredAt;

  /// Always positive; [direction] says which way it moved.
  final int amountMinor;
  final String currency;
  final TransactionDirection direction;

  /// Who it was paid to or received from, as typed.
  final String? counterpartyName;

  /// The category the person chose; null leaves it to be predicted.
  final int? categoryId;
}
