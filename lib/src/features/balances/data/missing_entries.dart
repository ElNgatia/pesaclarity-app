import 'package:drift/drift.dart' show Value;

import '../../../data/database/app_database.dart';

/// A payment typed in by hand for a gap: [amountMinor] on account
/// [accountId] at [at], in [currency].
TransactionsCompanion missingEntry({
  required int accountId,
  required DateTime at,
  required int amountMinor,
  required bool out,
  required TransactionKind kind,
  required String currency,
  required String? counterpartyName,
  required int? categoryId,
}) => TransactionsCompanion.insert(
  accountId: accountId,
  occurredAt: at,
  amountMinor: amountMinor,
  direction: out ? TransactionDirection.outflow : TransactionDirection.inflow,
  kind: Value(kind),
  currency: Value(currency),
  source: TransactionSource.manual,
  counterpartyName: Value(counterpartyName),
  categoryOverrideId: Value(categoryId),
);
