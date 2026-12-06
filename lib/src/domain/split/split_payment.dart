import '../enums.dart';
import '../ledger/ledger_entry.dart';

/// One part of a split payment, such as the water inside a rent payment.
///
/// Parts add up to the payment's amount; its fee, such as an M-Pesa charge,
/// stays a fee and is never divided.
class TransactionPart {
  const TransactionPart({
    required this.amountMinor,
    required this.categoryId,
    this.note,
    this.spaceId,
  }) : assert(amountMinor >= 0, 'a part is never negative');

  final int amountMinor;
  final int? categoryId;
  final String? note;

  /// Another space the part belongs to, such as a business; null for this
  /// space.
  final String? spaceId;

  TransactionPart withAmount(int amountMinor) => TransactionPart(
    amountMinor: amountMinor,
    categoryId: categoryId,
    note: note,
    spaceId: spaceId,
  );

  @override
  bool operator ==(Object other) =>
      other is TransactionPart &&
      other.amountMinor == amountMinor &&
      other.categoryId == categoryId &&
      other.note == note &&
      other.spaceId == spaceId;

  @override
  int get hashCode => Object.hash(amountMinor, categoryId, note, spaceId);

  @override
  String toString() => 'TransactionPart($amountMinor → $categoryId)';
}

/// What of [totalMinor] the [parts] have not taken yet: "Left to split".
/// Negative when the parts take more than the payment.
int leftToSplit(int totalMinor, Iterable<TransactionPart> parts) =>
    totalMinor - parts.fold(0, (sum, p) => sum + p.amountMinor);

/// Why a split cannot be saved, or null when it can.
enum SplitProblem { tooFewParts, notBalanced, noCategory }

/// Checks a split of [totalMinor]: at least two parts, each with a category,
/// adding up to the total exactly.
SplitProblem? checkSplit(int totalMinor, List<TransactionPart> parts) {
  if (parts.length < 2) return SplitProblem.tooFewParts;
  if (parts.any((p) => p.categoryId == null)) return SplitProblem.noCategory;
  if (leftToSplit(totalMinor, parts) != 0) return SplitProblem.notBalanced;
  return null;
}

/// [parts] after the payment's total became [newTotalMinor]: the [restIndex]
/// part (the last one when not given) takes the change, never going below
/// zero. Returns null when the other parts already take more than the new
/// total, so the person has to look.
List<TransactionPart>? adjustToTotal(
  List<TransactionPart> parts,
  int newTotalMinor, {
  int? restIndex,
}) {
  if (parts.isEmpty) return null;
  final rest = restIndex ?? parts.length - 1;
  var others = 0;
  for (var i = 0; i < parts.length; i++) {
    if (i != rest) others += parts[i].amountMinor;
  }
  final left = newTotalMinor - others;
  if (left < 0) return null;
  return [
    for (var i = 0; i < parts.length; i++)
      i == rest ? parts[i].withAmount(left) : parts[i],
  ];
}

/// [parts] after [refundMinor] came back against the part at [index]: that
/// part shrinks, never below zero (what is left over comes off the others in
/// order).
List<TransactionPart> refundAgainst(
  List<TransactionPart> parts,
  int index,
  int refundMinor,
) {
  final out = [...parts];
  var left = refundMinor;
  for (final i in [index, for (var j = 0; j < parts.length; j++) j]) {
    if (left <= 0) break;
    final take = left < out[i].amountMinor ? left : out[i].amountMinor;
    out[i] = out[i].withAmount(out[i].amountMinor - take);
    left -= take;
  }
  return out;
}

/// How a remembered split takes each part of a new payment.
enum SplitRuleMode {
  /// The same amount every time, such as rent.
  fixed,

  /// Whatever the other parts leave, such as water.
  rest,

  /// A share of the payment, in basis points (100 = 1%).
  share,
}

/// One part of a remembered split.
class SplitRulePart {
  const SplitRulePart({
    required this.mode,
    required this.categoryId,
    this.value = 0,
    this.note,
    this.spaceId,
  });

  final SplitRuleMode mode;
  final int? categoryId;

  /// Minor units for [SplitRuleMode.fixed], basis points for
  /// [SplitRuleMode.share]; unused for [SplitRuleMode.rest].
  final int value;
  final String? note;

  /// The space the part goes to; null for the payment's own space, as
  /// every rule remembered before parts kept a space.
  final String? spaceId;

  Map<String, Object?> toJson() => {
    'mode': mode.name,
    'category': categoryId,
    'value': value,
    if (note != null) 'note': note,
    if (spaceId != null) 'space': spaceId,
  };

  static SplitRulePart fromJson(Map<String, Object?> json) => SplitRulePart(
    mode: SplitRuleMode.values.byName(json['mode']! as String),
    categoryId: json['category'] as int?,
    value: (json['value'] as int?) ?? 0,
    note: json['note'] as String?,
    spaceId: json['space'] as String?,
  );
}

/// "Split every payment to this payee like this", remembered from [parts]
/// as the person chose.
class SplitRule {
  const SplitRule({required this.parts, this.askIfOff = true});

  /// The rule a first split suggests: every part fixed but the last, which
  /// takes the rest.
  factory SplitRule.suggestedFrom(List<TransactionPart> parts) => SplitRule(
    parts: [
      for (var i = 0; i < parts.length; i++)
        SplitRulePart(
          mode: i == parts.length - 1
              ? SplitRuleMode.rest
              : SplitRuleMode.fixed,
          categoryId: parts[i].categoryId,
          value: i == parts.length - 1 ? 0 : parts[i].amountMinor,
          note: parts[i].note,
          spaceId: parts[i].spaceId,
        ),
    ],
  );

  final List<SplitRulePart> parts;

  /// Whether to leave a payment unsplit and ask when the split looks off.
  final bool askIfOff;

  /// The fixed amounts together.
  int get fixedMinor => parts
      .where((p) => p.mode == SplitRuleMode.fixed)
      .fold(0, (sum, p) => sum + p.value);

  /// [totalMinor] split by this rule. The first rest part takes what is
  /// left, or with none the last share part does, so the parts always add
  /// up. Null when they cannot: the fixed parts and shares take more than
  /// the payment, or nothing takes what is left.
  List<TransactionPart>? apply(int totalMinor) {
    final amounts = <int>[];
    var taken = 0;
    for (final p in parts) {
      final amount = switch (p.mode) {
        SplitRuleMode.fixed => p.value,
        SplitRuleMode.share => totalMinor * p.value ~/ 10000,
        SplitRuleMode.rest => 0,
      };
      amounts.add(amount);
      taken += amount;
    }
    var rest = parts.indexWhere((p) => p.mode == SplitRuleMode.rest);
    if (rest < 0) {
      rest = parts.lastIndexWhere((p) => p.mode == SplitRuleMode.share);
    }
    final left = totalMinor - taken;
    if (left < 0 || (left > 0 && rest < 0)) return null;
    if (rest >= 0) amounts[rest] += left;
    return [
      for (var i = 0; i < parts.length; i++)
        TransactionPart(
          amountMinor: amounts[i],
          categoryId: parts[i].categoryId,
          note: parts[i].note,
          spaceId: parts[i].spaceId,
        ),
    ];
  }

  /// Whether [totalMinor] split by this rule looks off, so the person is
  /// asked first: it cannot be split, it is under the fixed parts, or the
  /// rest is more than double or under half of what it has averaged
  /// ([restAverageMinor], when known).
  bool looksOff(int totalMinor, {int? restAverageMinor}) {
    if (totalMinor < fixedMinor) return true;
    final split = apply(totalMinor);
    if (split == null) return true;
    final rest = parts.indexWhere((p) => p.mode == SplitRuleMode.rest);
    if (rest < 0 || restAverageMinor == null || restAverageMinor <= 0) {
      return false;
    }
    final amount = split[rest].amountMinor;
    return amount > restAverageMinor * 2 || amount * 2 < restAverageMinor;
  }

  Map<String, Object?> toJson() => {
    'parts': [for (final p in parts) p.toJson()],
  };

  static SplitRule fromJson(
    Map<String, Object?> json, {
    bool askIfOff = true,
  }) => SplitRule(
    parts: [
      for (final p in json['parts']! as List<Object?>)
        SplitRulePart.fromJson((p! as Map).cast<String, Object?>()),
    ],
    askIfOff: askIfOff,
  );
}

/// A payment the person is asked about before its remembered split is
/// used: the split looked off.
typedef SplitAsk = ({int transactionId, int payeeId});

/// What a category is, as a part's entry takes it on.
typedef PartCategory = ({
  int categoryId,
  int? subcategoryId,
  CategoryType type,
  bool isDailySpending,
});

/// [entries] with each split payment read as its parts: the one source
/// every total by category reads (budgets, Plan, Insights, Activity's
/// category filter, exports, Ask).
///
/// A part's entry keeps the payment's id, date, account and payee, with
/// the part's amount and category ([LedgerEntry.splitWholeMinor] marks it).
/// The fee stays with the first part. Amounts converted into another
/// currency are shared out in proportion, the last part taking what
/// rounding leaves. [partsById] are the parts by transaction id;
/// [categoryOf] resolves a part's category, null when it is gone.
///
/// A part in another space counts there, as a payment of its own: here it
/// is money between spaces, against the Held for account [heldForOf] gives
/// for its space and the payment's account. Without one it counts here.
List<LedgerEntry> splitIntoParts(
  Iterable<LedgerEntry> entries,
  Map<int, List<TransactionPart>> partsById,
  PartCategory? Function(int categoryId) categoryOf, {
  int? Function(String spaceId, int accountId)? heldForOf,
}) {
  if (partsById.isEmpty) return [...entries];
  final out = <LedgerEntry>[];
  for (final e in entries) {
    final parts = partsById[e.id];
    if (parts == null || parts.length < 2 || e.isBalanceRecord) {
      out.add(e);
      continue;
    }
    final whole = parts.fold(0, (sum, p) => sum + p.amountMinor);
    var given = 0;
    for (var i = 0; i < parts.length; i++) {
      final part = parts[i];
      final last = i == parts.length - 1;
      final amount = last
          ? e.amountMinor - given
          : whole == 0
          ? 0
          : part.amountMinor * e.amountMinor ~/ whole;
      given += amount;
      final category = part.categoryId == null
          ? null
          : categoryOf(part.categoryId!);
      out.add(
        e.asPart(
          amountMinor: amount,
          feeMinor: i == 0 ? e.feeMinor : 0,
          wholeMinor: e.amountMinor,
          index: i,
          categoryId: category?.categoryId,
          subcategoryId: category?.subcategoryId,
          categoryType: category?.type,
          isDailySpending: category?.isDailySpending ?? false,
          note: part.note ?? e.note,
          last: last,
          awayHeldForAccountId: part.spaceId == null
              ? null
              : heldForOf?.call(part.spaceId!, e.accountId),
        ),
      );
    }
  }
  return out;
}

/// The amount an "about" bill part plans for: the average of what it came
/// to in the last months ([recentMinor], newest last, at most three
/// counted), or [fallbackMinor] before there is any.
int aboutAmount(List<int> recentMinor, int fallbackMinor) {
  final last = recentMinor.length > 3
      ? recentMinor.sublist(recentMinor.length - 3)
      : recentMinor;
  if (last.isEmpty) return fallbackMinor;
  return (last.fold(0, (s, m) => s + m) / last.length).round();
}
