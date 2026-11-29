import '../enums.dart';
import 'ledger_role.dart';

/// Where a transaction came from, as far as changing it goes (decision
/// 0036): what the person typed in can be edited and deleted; what a
/// message or a statement says keeps its amount and date; what the app
/// wrote as the other side or the record of something else changes
/// through that.
enum RowOrigin {
  /// Typed in by the person: from Activity's +, or "Add what's missing" on
  /// a balance gap, a Fuliza repayment there included. Edit and Delete.
  byHand,

  /// Read from a message: the inbox, iPhone Shortcuts, pasted, or checked
  /// in the Review inbox. Its amount and date stay as the message says.
  message,

  /// Read from a statement. Its amount and date stay as the statement
  /// says.
  statement,

  /// The cash side of an agent withdrawal or deposit, which follows its
  /// message.
  agentCash,

  /// The side the app writes on an account that gets no messages, such as
  /// cash, for money the person said moved to or from it ("To another of
  /// my accounts"). It follows that payment.
  quietSide,

  /// An entry on a savings app the app keeps, such as Chumz, or on a
  /// SACCO: their interest, and the mirror of a payment into them. They
  /// follow the payments and the balances typed for them.
  savings,

  /// A balance correction, which "Undo this correction" takes back.
  correction,

  /// One side of money between spaces (decision 0027), which switching
  /// back takes back.
  betweenSpaces,

  /// A business's sale or record (Sell, an invoice, Bought, Got paid,
  /// Paid, Close the day), which changes through that sale or record.
  business,

  /// Another member's, in a shared space whose rule keeps changes to what
  /// someone else added to them and the Owner.
  someoneElses,
}

/// What [rowOrigin] reads: the transaction's own columns, and whether
/// rows elsewhere point at it.
class RowFacts {
  const RowFacts({
    required this.source,
    this.kind,
    this.accountType = AccountType.other,
    this.onSavingsApp = false,
    this.savingsEntry = false,
    this.linkId,
    this.linkedSpaceId,
    this.businessRecord = false,
    this.quietSide = false,
    this.keptToOthers = false,
  });

  final TransactionSource source;
  final TransactionKind? kind;

  /// The type of the account it is on.
  final AccountType accountType;

  /// Whether its account is a savings app the app keeps (it has a
  /// product).
  final bool onSavingsApp;

  /// Whether it is an entry on such an account.
  final bool savingsEntry;

  /// The link and other space of money between spaces.
  final String? linkId;
  final String? linkedSpaceId;

  /// Whether a business's sale or record is behind it: a sale's payment or
  /// a quick record points at it, or it is Close the day's difference.
  final bool businessRecord;

  /// Whether the app wrote it as the side of a payment on an account that
  /// gets no messages.
  final bool quietSide;

  /// Whether, in a shared space, it is another member's and the space's
  /// "Someone else's transactions" rule keeps it from this member.
  final bool keptToOthers;

  /// These facts, with what the shared space's rule says.
  RowFacts withKeptToOthers(bool kept) => RowFacts(
    source: source,
    kind: kind,
    accountType: accountType,
    onSavingsApp: onSavingsApp,
    savingsEntry: savingsEntry,
    linkId: linkId,
    linkedSpaceId: linkedSpaceId,
    businessRecord: businessRecord,
    quietSide: quietSide,
    keptToOthers: kept,
  );
}

/// The one rule that says what a transaction is for editing, deleting and
/// hiding (decision 0036). About fifteen writers store rows as typed in
/// ([TransactionSource.manual]), many of them the app itself: each kind
/// of those is told apart here by the columns it always sets.
RowOrigin rowOrigin(RowFacts f) {
  if (f.kind == TransactionKind.correction) return RowOrigin.correction;
  if (f.linkId != null ||
      f.linkedSpaceId != null ||
      f.accountType.isBetweenSpaces) {
    return RowOrigin.betweenSpaces;
  }
  if (f.onSavingsApp || f.savingsEntry || f.accountType == AccountType.sacco) {
    return RowOrigin.savings;
  }
  if (f.businessRecord) return RowOrigin.business;
  if (f.quietSide) return RowOrigin.quietSide;
  if (f.source == TransactionSource.manual &&
      (f.kind == TransactionKind.withdrawal ||
          f.kind == TransactionKind.deposit)) {
    return RowOrigin.agentCash;
  }
  if (f.keptToOthers) return RowOrigin.someoneElses;
  return switch (f.source) {
    TransactionSource.sms => RowOrigin.message,
    TransactionSource.statement => RowOrigin.statement,
    TransactionSource.manual => RowOrigin.byHand,
  };
}

/// What the transaction sheet can offer for one row (decision 0036).
class RowChanges {
  const RowChanges(this.origin, {this.hidden = false, this.canHide = false});

  final RowOrigin origin;

  /// Whether it is hidden from totals now.
  final bool hidden;

  /// Whether it can be hidden from totals, or counted again.
  final bool canHide;
}

/// The roles a row read from a message or a statement can be hidden from
/// totals in: money that would count as income, spending, fees, tax or
/// saving. Not an own transfer, borrowing or paying a debt back, money
/// lent, a correction or money between spaces: those are not totals.
const _hideableRoles = {
  LedgerRole.spending,
  LedgerRole.income,
  LedgerRole.fee,
  LedgerRole.tax,
  LedgerRole.saving,
  LedgerRole.awaitingPayee,
  LedgerRole.reversal,
};

/// Whether a row of [origin] that counts as [role] (as it would with
/// nothing hidden) can be hidden from totals: read from a message or a
/// statement, in a role totals count, and linked to no loan, debt or goal
/// ([linked]).
bool canHideFromTotals(
  RowOrigin origin,
  LedgerRole role, {
  required bool linked,
}) => origin.isRead && !linked && _hideableRoles.contains(role);

extension RowOriginChanges on RowOrigin {
  /// Whether the person can edit and delete it.
  bool get isByHand => this == RowOrigin.byHand;

  /// Whether a message or a statement says it, so its amount and date stay.
  bool get isRead => this == RowOrigin.message || this == RowOrigin.statement;
}
