import '../accounts/account_info.dart';
import '../categories/category_info.dart';
import '../payees/payee_identifier.dart';
import '../payees/payee_info.dart';
import 'manual_entry.dart';
import 'transaction_info.dart';

/// A transaction as its detail sheet shows it.
class TransactionDetail {
  const TransactionDetail({
    required this.record,
    required this.account,
    this.payee,
    this.category,
    this.payeeCategory,
    this.isCategoryAuto = false,
    this.needsPurpose = false,
  });

  final TransactionInfo record;
  final AccountInfo account;
  final PayeeInfo? payee;

  /// The override, or else the payee's default, or auto-category; null is Uncategorised.
  final CategoryInfo? category;

  /// The payee's default category, which applies without an override.
  final CategoryInfo? payeeCategory;

  final bool isCategoryAuto;

  /// Money in from a payee whose money has meant different things, waiting
  /// for the person to say what it was.
  final bool needsPurpose;

  bool get isCategoryOverridden => record.categoryOverrideId != null;

  /// The transaction as its Edit form fills in from it, when it was typed
  /// in by hand.
  ManualEntry get manualEntry => record.manualEntry;

  /// The other party's raw identifier, for naming the payee.
  PayeeIdentifier? get counterparty {
    final kind = record.counterpartyKind;
    final value = record.counterpartyValue;
    return kind == null || value == null
        ? null
        : PayeeIdentifier.stored(kind, value);
  }
}
