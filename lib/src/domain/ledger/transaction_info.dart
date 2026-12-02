import '../enums.dart';
import 'ledger_entry.dart';
import 'manual_entry.dart';

/// One stored transaction as its detail sheet shows it.
class TransactionInfo {
  const TransactionInfo({
    required this.id,
    required this.accountId,
    required this.occurredAt,
    required this.amountMinor,
    required this.direction,
    required this.feeMinor,
    required this.currency,
    required this.source,
    this.kind,
    this.fxRateMicros,
    this.fxRateCurrency,
    this.payeeId,
    this.counterpartyKind,
    this.counterpartyValue,
    this.counterpartyName,
    this.categoryOverrideId,
    this.receiptNo,
    this.balanceAfterMinor,
    this.transferPairId,
    this.transferAccountId,
    this.autoCategoryId,
    this.autoCategorySource,
    this.linkId,
  });

  final int id;
  final int accountId;
  final DateTime occurredAt;
  final int amountMinor;
  final TransactionDirection direction;
  final TransactionKind? kind;
  final int feeMinor;
  final String currency;
  final TransactionSource source;

  /// The rate the person got, in millionths, against [fxRateCurrency].
  final int? fxRateMicros;
  final String? fxRateCurrency;
  final int? payeeId;
  final PayeeIdentifierKind? counterpartyKind;
  final String? counterpartyValue;
  final String? counterpartyName;
  final int? categoryOverrideId;
  final String? receiptNo;
  final int? balanceAfterMinor;
  final int? transferPairId;
  final int? transferAccountId;
  final int? autoCategoryId;
  final SuggestionSource? autoCategorySource;
  final String? linkId;

  /// The rate the person got, when they set one.
  double? get rateGot => fxRateMicros == null ? null : fxRateMicros! / 1e6;

  /// The transaction as its Edit form fills in from it.
  ManualEntry get manualEntry => ManualEntry(
    id: id,
    accountId: accountId,
    occurredAt: occurredAt,
    amountMinor: amountMinor,
    currency: currency,
    direction: direction,
    counterpartyName: counterpartyName,
    categoryOverrideId: categoryOverrideId,
  );

  /// The transaction as matching own transfers sees it: amounts as stored,
  /// no category.
  LedgerEntry get moveEntry => LedgerEntry(
    id: id,
    accountId: accountId,
    occurredAt: occurredAt,
    amountMinor: amountMinor,
    direction: direction,
    kind: kind ?? TransactionKind.bank,
    currency: currency,
    feeMinor: feeMinor,
    transferPairId: transferPairId,
    transferAccountId: transferAccountId,
    source: source,
    counterpartyName: counterpartyName,
    counterpartyKind: counterpartyKind,
    counterpartyValue: counterpartyValue,
  );
}
