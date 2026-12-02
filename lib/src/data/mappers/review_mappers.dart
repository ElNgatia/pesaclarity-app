import 'package:drift/drift.dart';
import 'package:ujumbe/ujumbe.dart' show dedupeKeyFor;

import '../../core/money/money.dart';
import '../../domain/payees/payee_identifier.dart';
import '../../domain/reader/message_reading.dart';
import '../../domain/review/review_draft.dart';
import '../../domain/review/review_item_info.dart';
import '../database/app_database.dart';

/// The stored review item row as the screens see it.
extension ReviewItemToInfo on ReviewItem {
  ReviewItemInfo toInfo() => ReviewItemInfo(
    id: id,
    institutionId: institutionId,
    sender: sender,
    receivedAt: receivedAt,
    messageHash: messageHash,
    body: body,
    reason: reason,
    resolvedAt: resolvedAt,
  );
}

/// A review item back as the row the inbox repository works on.
extension ReviewItemInfoToRow on ReviewItemInfo {
  ReviewItem toRow() => ReviewItem(
    id: id,
    institutionId: institutionId,
    sender: sender,
    receivedAt: receivedAt,
    messageHash: messageHash,
    body: body,
    reason: reason,
    resolvedAt: resolvedAt,
  );
}

/// A review draft as the ledger row it becomes.
extension ReviewDraftToTransaction on ReviewDraft {
  /// The ledger row for the institution's account [accountId], in
  /// [currency]: the one printed with the amount, else the institution's.
  /// Keeps the values and the message hash, never the message text.
  ///
  /// [ledgerKind] is what the message's own words say it is, such as a
  /// Fuliza repayment, which then sets the direction too.
  TransactionsCompanion toTransaction({
    required int accountId,
    required DateTime receivedAt,
    required String messageHash,
    required String currency,
    TransactionKind? ledgerKind,
  }) {
    final when = occurredAt(receivedAt);
    final out = switch (ledgerKind) {
      TransactionKind.fulizaRepayment || TransactionKind.loanRepayment => true,
      TransactionKind.fulizaDraw => false,
      _ => kind == MessageKind.moneyOut,
    };
    // Read amounts are in hundredths; some currencies have other minor units.
    int inCurrency(int hundredths) => rescaleMinor(
      hundredths,
      fromDigits: 2,
      toDigits: minorUnitDigits(currency),
    );
    final name = counterparty;
    // A phone number in the payee lets a named payee apply; a printed name
    // alone is kept as the name only.
    final phone = phoneNumber == null
        ? null
        : PayeeIdentifier.phone(phoneNumber!);
    return TransactionsCompanion.insert(
      accountId: accountId,
      occurredAt: when,
      amountMinor: inCurrency(amountMinor!),
      direction: out
          ? TransactionDirection.outflow
          : TransactionDirection.inflow,
      kind: Value(
        ledgerKind ?? (out ? TransactionKind.sent : TransactionKind.received),
      ),
      feeMinor: Value(inCurrency(feeMinor ?? 0)),
      currency: Value(currency),
      counterpartyKind: Value(phone?.kind),
      counterpartyValue: Value(phone?.value),
      counterpartyName: Value(name),
      receiptNo: Value(reference),
      source: TransactionSource.sms,
      messageHash: Value(messageHash),
      dedupeKey: Value(
        dedupeKeyFor(receipt: reference, amountMinor: amountMinor!, time: when),
      ),
      // What the reader found or the person typed is a claim, used only
      // when it agrees with the account's reported balances.
      claimedBalanceMinor: Value(
        balanceMinor == null ? null : inCurrency(balanceMinor!),
      ),
    );
  }
}
