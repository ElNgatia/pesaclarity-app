import 'package:drift/drift.dart' show Value;

import '../../../data/database/app_database.dart';
import '../../../data/repositories/accounts_repository.dart';
import '../../../data/repositories/transactions_repository.dart';

/// Adds a cash account named [name] in [currency], opened on [openingDate];
/// returns its id.
Future<int> addCashAccount(
  AccountsRepository accounts, {
  required String name,
  required String currency,
  required DateTime openingDate,
}) => accounts.add(
  AccountsCompanion.insert(
    name: name,
    type: AccountType.cash,
    currency: Value(currency),
    openingDate: openingDate,
  ),
);

/// Adds a transaction typed in by hand; returns its id.
Future<int> addManualTransaction(
  TransactionsRepository transactions, {
  required int accountId,
  required DateTime occurredAt,
  required int amountMinor,
  required String currency,
  required TransactionDirection direction,
  required String? counterpartyName,
  required int? categoryId,
}) => transactions.add(
  TransactionsCompanion.insert(
    accountId: accountId,
    occurredAt: occurredAt,
    amountMinor: amountMinor,
    currency: Value(currency),
    direction: direction,
    source: TransactionSource.manual,
    counterpartyName: Value(counterpartyName),
    categoryOverrideId: Value(categoryId),
  ),
);
