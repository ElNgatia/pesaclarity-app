import '../../core/money/money.dart';
import '../enums.dart';
import '../time/calendar.dart';

/// One transaction as the ledger rules see it: immutable, amounts in integer
/// minor units, with its payee's category already resolved.
class LedgerEntry {
  LedgerEntry({
    required this.id,
    required this.accountId,
    required this.occurredAt,
    required this.amountMinor,
    required this.direction,
    required this.kind,
    String? currency,
    this.feeMinor = 0,
    this.payeeId,
    this.categoryId,
    this.subcategoryId,
    this.categoryType,
    this.isDailySpending = false,
    this.categoryIsAuto = false,
    this.needsPurpose = false,
    this.transferPairId,
    this.transferAccountId,
    this.source = TransactionSource.sms,
    this.payeeName,
    this.leakType = LeakType.none,
    this.tagIds = const {},
    this.counterpartyName,
    this.counterpartyKind,
    this.counterpartyValue,
    this.note,
    this.balanceAfterMinor,
    this.claimedBalanceMinor,
    this.availableBalanceMinor,
    this.owedAfterMinor,
    this.owedDueAt,
    this.originalAmountMinor,
    this.originalCurrency,
    this.exchangeCostMinor,
    this.linkedSpaceId,
    this.heldForAccountId,
    this.placeId,
    this.lentLoanId,
    this.repaysFamilyLoan = false,
    this.reversedPair = false,
    this.customerPaidMinor,
    this.hiddenFromTotals = false,
    this.splitWholeMinor,
    this.splitIndex,
    this.awayHeldForAccountId,
    this.splitParts,
  }) : currency = currency ?? BaseCurrency.code,
       assert(amountMinor >= 0, 'amountMinor is always positive'),
       assert(feeMinor >= 0, 'feeMinor is always positive');

  final int id;
  final int accountId;

  /// The account balance the institution reported after this entry, such as
  /// M-Pesa's "New M-PESA balance". Null when the message gave none.
  final int? balanceAfterMinor;

  /// A balance the reader found or the person typed while checking the
  /// message: used only when it agrees with the checkpoint before it.
  final int? claimedBalanceMinor;

  /// An available balance the message printed: shown and compared with
  /// the running balance ([availableGap]), never a checkpoint.
  final int? availableBalanceMinor;

  /// For a Fuliza draw, what the message said is owed in all after it,
  /// daily charges included, and when it is due.
  final int? owedAfterMinor;
  final DateTime? owedDueAt;
  final DateTime occurredAt;

  /// Always positive; [direction] says which way it moved.
  final int amountMinor;
  final TransactionDirection direction;
  final TransactionKind kind;
  final String currency;

  /// Transaction cost charged on top of [amountMinor], such as an M-Pesa fee.
  final int feeMinor;
  final int? payeeId;

  /// The category override, or else the payee's default category.
  ///
  /// Always a top-level category: a subcategory's money adds up into its
  /// parent here, and [subcategoryId] says which subcategory it was.
  final int? categoryId;

  /// The subcategory of [categoryId] the transaction is in, such as Uber
  /// under Transport; null for the parent itself.
  final int? subcategoryId;

  /// The category the person sees on the transaction: the subcategory when
  /// there is one.
  int? get ownCategoryId => subcategoryId ?? categoryId;

  final CategoryType? categoryType;

  /// Whether [categoryId] counts towards the day-to-day budget.
  final bool isDailySpending;

  /// Whether [categoryId] was auto-assigned by ML/rules prediction.
  final bool categoryIsAuto;

  /// Money in from a payee whose money has meant different things, waiting
  /// for the person to say what it was.
  final bool needsPurpose;

  /// The other half of an own-account transfer.
  final int? transferPairId;

  /// The other account of an own transfer the person named, while (and
  /// after) it waits for its other side.
  final int? transferAccountId;

  /// Where it came from: a message, a statement or typed in.
  final TransactionSource source;

  /// The payee's display name, when the payee is named.
  final String? payeeName;

  /// The payee's leak type; a category override does not change it.
  final LeakType leakType;

  /// Tags the user put on this transaction.
  final Set<int> tagIds;

  /// The other party's name as the message printed it, or as typed for a
  /// manual entry.
  final String? counterpartyName;

  /// The other party's normalised identifier (see `PayeeIdentifier`), which
  /// naming a payee links to.
  final PayeeIdentifierKind? counterpartyKind;
  final String? counterpartyValue;

  /// What was bought or a note, when known.
  final String? note;

  /// The amount and currency the money actually moved in, when the entry
  /// was converted into the base currency.
  final int? originalAmountMinor;
  final String? originalCurrency;

  /// On the money in of an own transfer across currencies, read with both
  /// sides in one currency at real rates of their days: what the exchange
  /// cost, the money out less this money in. It counts with fees, on the
  /// day the money arrived; negative when more came in than the money out
  /// was worth, which lowers fees. Null otherwise, also when either side
  /// has no rate for its day or only an approximate one.
  final int? exchangeCostMinor;

  /// The space on the other side of money between spaces (decision 0027):
  /// for a switched payment, a side of Pay yourself, or a purchase with
  /// another space's money.
  final String? linkedSpaceId;

  /// For a balance record (what a payment switched to another space leaves
  /// where its account lives), the Held for account it posts against. A
  /// balance record is never a transaction: only the journal and balances
  /// read it, with [id] the record's id made negative so it never meets a
  /// transaction's.
  final int? heldForAccountId;

  /// For a balance record, the id its payment had as a transaction, which
  /// keeps its place among entries at the same time.
  final int? placeId;

  /// The money lent to a friend or relative this entry is: money out that
  /// made the loan, or money in that pays it back. It is then neither
  /// spending nor income ([LedgerRole.lending]).
  final int? lentLoanId;

  /// Whether this is money out paying back a family or friend loan in
  /// Lent and borrowed ("Paid back a loan"): not a bank, SACCO or app
  /// loan, so Plan leaves it out of debt payments.
  final bool repaysFamilyLoan;

  /// Whether this is a payment and the reversal that took it back, tied by
  /// the code the reversal names, or that reversal: together they changed
  /// nothing, so neither is income, spending, money in or waiting to be
  /// named ([LedgerRole.correction]).
  final bool reversedPair;

  /// For a customer's payment in a business's books, what of it took off
  /// what that customer owed; anything beyond it is income, as People shows
  /// it. Null when no customer is named on it.
  final int? customerPaidMinor;

  /// Whether the person hid it from totals (decision 0036): it moves its
  /// account as its message says, and counts in no total
  /// ([LedgerRole.leftOut]).
  final bool hiddenFromTotals;

  /// For one part of a split payment (see `splitIntoParts`), the whole
  /// payment's amount; null for an entry that is not a part.
  final int? splitWholeMinor;

  /// Which part of its split payment this is, from 0.
  final int? splitIndex;

  /// For a part of a split payment that belongs to another space, the
  /// Held for account where the payment's account lives: the part is
  /// money between spaces here ([LedgerRole.betweenSpaces]) and counts in
  /// that space, where it is a payment of its own.
  final int? awayHeldForAccountId;

  /// For a split payment read whole, its parts (see `splitIntoParts`): the
  /// journal posts one line per part. Null for any other entry.
  final List<LedgerEntry>? splitParts;

  /// Whether this is one part of a split payment.
  bool get isSplitPart => splitWholeMinor != null;

  /// Where this entry stands among entries at the same time.
  int get order => placeId ?? id;

  /// Whether this is a balance record (see [heldForAccountId]).
  bool get isBalanceRecord => heldForAccountId != null;

  /// The balance record's own id, for a balance record.
  int? get balanceRecordId => isBalanceRecord ? -id : null;

  bool get isInflow => direction == TransactionDirection.inflow;

  bool get isOutflow => direction == TransactionDirection.outflow;

  /// The calendar day this entry belongs to, in the user's active timezone.
  CalendarDate get date => CalendarDate.of(occurredAt);

  /// Amount with sign: positive in, negative out.
  int get signedMinor => isInflow ? amountMinor : -amountMinor;

  /// Whether this is a balance correction rather than money that moved.
  bool get isCorrection => kind == TransactionKind.correction;

  LedgerEntry copyWith({
    int? transferPairId,
    int? accountId,
    int? exchangeCostMinor,
    bool? hiddenFromTotals,
  }) => _with(
    transferPairId: transferPairId ?? this.transferPairId,
    accountId: accountId ?? this.accountId,
    exchangeCostMinor: exchangeCostMinor ?? this.exchangeCostMinor,
    hiddenFromTotals: hiddenFromTotals ?? this.hiddenFromTotals,
  );

  /// This own transfer as plain money out or in, for a view of some
  /// accounts that leaves out the account at the other end: it reads as
  /// spending going out and income coming in.
  LedgerEntry asMoneyOutOrIn() => _with(
    kind: TransactionKind.bank,
    transferPairId: null,
    transferAccountId: null,
    categoryType:
        categoryType == CategoryType.transfer ||
            categoryType == CategoryType.savings
        ? null
        : categoryType,
  );

  /// Part [index] of this split payment, of [wholeMinor] in all, with its
  /// own amount and category. Only the [last] part keeps the balances the
  /// message reported after the payment, so a balance read part by part
  /// checks against them once the whole payment has moved.
  LedgerEntry asPart({
    required int amountMinor,
    required int feeMinor,
    required int wholeMinor,
    required int index,
    required int? categoryId,
    required int? subcategoryId,
    required CategoryType? categoryType,
    required bool isDailySpending,
    required String? note,
    required bool last,
    int? awayHeldForAccountId,
  }) => _with(
    amountMinor: amountMinor,
    balanceAfterMinor: last ? balanceAfterMinor : null,
    claimedBalanceMinor: last ? claimedBalanceMinor : null,
    owedAfterMinor: last ? owedAfterMinor : null,
    feeMinor: feeMinor,
    categoryId: categoryId,
    subcategoryId: subcategoryId,
    categoryType: categoryType,
    isDailySpending: isDailySpending,
    categoryIsAuto: false,
    note: note,
    splitWholeMinor: wholeMinor,
    splitIndex: index,
    awayHeldForAccountId: awayHeldForAccountId,
    splitParts: null,
  );

  /// This split payment, read whole, with its [parts] for the journal.
  LedgerEntry withSplitParts(List<LedgerEntry> parts) =>
      _with(splitParts: parts);

  LedgerEntry _with({
    int? amountMinor,
    int? feeMinor,
    TransactionKind? kind,
    Object? accountId = _keep,
    Object? transferPairId = _keep,
    Object? transferAccountId = _keep,
    Object? exchangeCostMinor = _keep,
    Object? categoryId = _keep,
    Object? subcategoryId = _keep,
    Object? categoryType = _keep,
    Object? note = _keep,
    Object? balanceAfterMinor = _keep,
    Object? claimedBalanceMinor = _keep,
    Object? owedAfterMinor = _keep,
    bool? isDailySpending,
    bool? categoryIsAuto,
    bool? hiddenFromTotals,
    int? splitWholeMinor,
    int? splitIndex,
    Object? awayHeldForAccountId = _keep,
    Object? splitParts = _keep,
  }) {
    T keep<T>(Object? given, T own) =>
        identical(given, _keep) ? own : given as T;
    return LedgerEntry(
      id: id,
      accountId: keep(accountId, this.accountId),
      occurredAt: occurredAt,
      amountMinor: amountMinor ?? this.amountMinor,
      direction: direction,
      kind: kind ?? this.kind,
      currency: currency,
      feeMinor: feeMinor ?? this.feeMinor,
      payeeId: payeeId,
      categoryId: keep(categoryId, this.categoryId),
      subcategoryId: keep(subcategoryId, this.subcategoryId),
      categoryType: keep(categoryType, this.categoryType),
      isDailySpending: isDailySpending ?? this.isDailySpending,
      categoryIsAuto: categoryIsAuto ?? this.categoryIsAuto,
      needsPurpose: needsPurpose,
      transferPairId: keep(transferPairId, this.transferPairId),
      transferAccountId: keep(transferAccountId, this.transferAccountId),
      source: source,
      payeeName: payeeName,
      leakType: leakType,
      tagIds: tagIds,
      counterpartyName: counterpartyName,
      counterpartyKind: counterpartyKind,
      counterpartyValue: counterpartyValue,
      note: keep(note, this.note),
      balanceAfterMinor: keep(balanceAfterMinor, this.balanceAfterMinor),
      claimedBalanceMinor: keep(claimedBalanceMinor, this.claimedBalanceMinor),
      availableBalanceMinor: availableBalanceMinor,
      owedAfterMinor: keep(owedAfterMinor, this.owedAfterMinor),
      owedDueAt: owedDueAt,
      originalAmountMinor: originalAmountMinor,
      originalCurrency: originalCurrency,
      exchangeCostMinor: keep(exchangeCostMinor, this.exchangeCostMinor),
      linkedSpaceId: linkedSpaceId,
      heldForAccountId: heldForAccountId,
      placeId: placeId,
      lentLoanId: lentLoanId,
      repaysFamilyLoan: repaysFamilyLoan,
      reversedPair: reversedPair,
      customerPaidMinor: customerPaidMinor,
      hiddenFromTotals: hiddenFromTotals ?? this.hiddenFromTotals,
      splitWholeMinor: splitWholeMinor ?? this.splitWholeMinor,
      splitIndex: splitIndex ?? this.splitIndex,
      awayHeldForAccountId: keep(
        awayHeldForAccountId,
        this.awayHeldForAccountId,
      ),
      splitParts: keep(splitParts, this.splitParts),
    );
  }

  @override
  String toString() =>
      'LedgerEntry($id, ${kind.name} ${direction.name} $amountMinor $currency)';
}

const Object _keep = Object();
