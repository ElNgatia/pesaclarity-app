import '../../domain/ledger/manual_entry.dart';
import '../database/app_database.dart';

/// The stored transaction row as its Edit form fills in from it.
extension TransactionRecordToManualEntry on TransactionRecord {
  ManualEntry toManualEntry() => ManualEntry(
    id: id,
    accountId: accountId,
    occurredAt: occurredAt,
    amountMinor: amountMinor,
    currency: currency,
    direction: direction,
    counterpartyName: counterpartyName,
    categoryOverrideId: categoryOverrideId,
  );
}
