import 'package:drift/drift.dart';
import 'package:ujumbe/ujumbe.dart';

import '../../domain/ledger/manual_entry.dart';
import '../../domain/ledger/transaction_info.dart';
import '../../domain/reader/parsed_transactions.dart';
import '../database/app_database.dart';

/// The stored transaction row as its detail sheet shows it.
extension TransactionRecordToInfo on TransactionRecord {
  TransactionInfo toInfo() => TransactionInfo(
    id: id,
    accountId: accountId,
    occurredAt: occurredAt,
    amountMinor: amountMinor,
    direction: direction,
    kind: kind,
    feeMinor: feeMinor,
    currency: currency,
    source: source,
    fxRateMicros: fxRateMicros,
    fxRateCurrency: fxRateCurrency,
    payeeId: payeeId,
    counterpartyKind: counterpartyKind,
    counterpartyValue: counterpartyValue,
    counterpartyName: counterpartyName,
    categoryOverrideId: categoryOverrideId,
    receiptNo: receiptNo,
    balanceAfterMinor: balanceAfterMinor,
    transferPairId: transferPairId,
    transferAccountId: transferAccountId,
    autoCategoryId: autoCategoryId,
    autoCategorySource: autoCategorySource,
    linkId: linkId,
  );
}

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

/// [parsed] as a row for [accountId]. Keeps the parsed fields and the hash of
/// the message; the message text is not part of the row.
TransactionsCompanion transactionFromParsed(
  ParsedTransaction parsed, {
  required int accountId,
}) {
  final counterparty = counterpartyIdentifier(parsed);
  return TransactionsCompanion.insert(
    accountId: accountId,
    occurredAt: parsed.time,
    amountMinor: inCurrencyMinor(parsed.amountMinor, parsed.currency),
    direction: transactionDirectionFor(parsed.direction),
    kind: Value(transactionKindOf(parsed)),
    feeMinor: Value(inCurrencyMinor(parsed.feeMinor ?? 0, parsed.currency)),
    currency: Value(parsed.currency),
    counterpartyKind: Value(counterparty?.kind),
    counterpartyValue: Value(counterparty?.value),
    counterpartyName: Value(parsed.counterparty),
    receiptNo: Value(parsed.receipt),
    linkedReceiptNo: Value(linkedReceiptOf(parsed)),
    source: TransactionSource.sms,
    messageHash: Value(parsed.rawHash),
    dedupeKey: Value(parsed.dedupeKey),
    // Only a ledger balance, or one the message does not name, is a
    // checkpoint; an available balance is kept apart (see
    // `isSoftBalance`).
    balanceAfterMinor: Value(
      parsed.balanceMinor == null || isSoftBalance(parsed.balanceType)
          ? null
          : inCurrencyMinor(parsed.balanceMinor!, parsed.currency),
    ),
    availableBalanceMinor: Value(
      parsed.balanceMinor == null || !isSoftBalance(parsed.balanceType)
          ? null
          : inCurrencyMinor(parsed.balanceMinor!, parsed.currency),
    ),
    owedAfterMinor: Value(
      parsed.owedMinor == null
          ? null
          : inCurrencyMinor(parsed.owedMinor!, parsed.currency),
    ),
    owedDueAt: Value(parsed.due),
  );
}

/// The row for one side of money the person moved between their own
/// accounts, read from a message: out of [accountId] when [out], else in,
/// to or from [transferAccountId].
TransactionsCompanion ownTransferFromMessage({
  required int accountId,
  required DateTime occurredAt,
  required int amountMinor,
  required bool out,
  required int feeMinor,
  required String currency,
  required String messageHash,
  required int transferAccountId,
}) => TransactionsCompanion.insert(
  accountId: accountId,
  occurredAt: occurredAt,
  amountMinor: amountMinor,
  direction: out ? TransactionDirection.outflow : TransactionDirection.inflow,
  kind: const Value(TransactionKind.bank),
  feeMinor: Value(feeMinor),
  currency: Value(currency),
  source: TransactionSource.sms,
  messageHash: Value(messageHash),
  transferAccountId: Value(transferAccountId),
);

/// Changes to a transaction row read from a message, as the message reader
/// makes them.
extension MessageTransactionRow on TransactionsCompanion {
  /// This row, read by [readBy], with the other balance the message printed.
  TransactionsCompanion withReading({
    required String readBy,
    required int? otherBalanceMinor,
  }) => copyWith(
    readBy: Value(readBy),
    otherBalanceMinor: Value(otherBalanceMinor),
  );

  /// This row with the other balance the message printed.
  TransactionsCompanion withOtherBalance(int? otherBalanceMinor) =>
      copyWith(otherBalanceMinor: Value(otherBalanceMinor));

  /// This row placed at [occurredAt] under [dedupeKey].
  TransactionsCompanion placedAt(DateTime occurredAt, String? dedupeKey) =>
      copyWith(occurredAt: Value(occurredAt), dedupeKey: Value(dedupeKey));

  /// This row under [dedupeKey].
  TransactionsCompanion withDedupeKey(String? dedupeKey) =>
      copyWith(dedupeKey: Value(dedupeKey));
}

/// Whether a balance worded as [type] is soft: an available balance, which
/// holds and uncleared funds move, so it never resets the running balance
/// nor counts as a discrepancy. Ledger balances, and those the message
/// does not name, are checkpoints.
bool isSoftBalance(BalanceType? type) => type == BalanceType.available;
