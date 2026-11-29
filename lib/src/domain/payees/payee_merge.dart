/// "Same person?": two payees of one name on different numbers, which only
/// the person can say are one. Made one, they are one payee with both
/// numbers; split again, each has what it had before.
library;

import '../categoriser/rule_categoriser.dart';
import '../categoriser/similar_payees.dart';
import '../enums.dart';
import 'payee_identifier.dart';

/// One side of "Same person?": a named payee, or a number no payee names
/// yet, as the person knows it.
class PayeeParty {
  const PayeeParty({
    required this.name,
    required this.numbers,
    this.payeeId,
    this.transactionCount = 0,
    this.categoryId,
    this.categoryName,
    this.hasMerged = false,
  });

  /// The payee; null for a number no payee names.
  final int? payeeId;

  /// The payee's name, or the one the number's messages print.
  final String name;

  /// Its numbers: a payee's, or the one number.
  final List<PayeeIdentifier> numbers;
  final int transactionCount;

  /// Its category: a payee's own, or the one the person chose for the
  /// number. Null is Uncategorised.
  final int? categoryId;
  final String? categoryName;

  /// Whether another payee or number was already made one with it.
  final bool hasMerged;

  bool get isNamed => payeeId != null;

  /// Whether one of its numbers may be a person's ([isPersonNumber]).
  bool get hasPersonNumber => numbers.any((n) => isPersonNumber(n, name));

  /// Whether [other] is this same payee or number.
  bool isSameAs(PayeeParty other) =>
      (payeeId != null && payeeId == other.payeeId) ||
      numbers.any((n) => other.numbers.any(n.matches));
}

/// Two parties the person says are one: [kept] stays, with its name, and
/// [joining] becomes part of it.
class PayeeMergePlan {
  const PayeeMergePlan({required this.kept, required this.joining});

  final PayeeParty kept;
  final PayeeParty joining;

  /// The name they then share.
  String get name => kept.name;

  /// The category they then take: [kept]'s, or [joining]'s when [kept]
  /// has none. Null leaves them as they are.
  int? get categoryId => kept.categoryId ?? joining.categoryId;

  /// The name of [categoryId].
  String? get categoryName =>
      kept.categoryId != null ? kept.categoryName : joining.categoryName;

  /// How many numbers the one payee then has.
  int get numberCount => kept.numbers.length + joining.numbers.length;
}

/// Which of [current], the payee the person is looking at, and [other], a
/// namesake on another number, would stay if they are one; null when the
/// two cannot be made one.
///
/// The one with a name stays, so its name is theirs: a number no payee
/// names yet joins a payee. Of two payees, one that took in another before
/// stays, so a split always puts back one payee as it was; [current]
/// stays otherwise. Two numbers that no payee names, two payees that each
/// took in another, and the same payee twice are never asked about.
PayeeMergePlan? planMerge(PayeeParty current, PayeeParty other) {
  if (current.isSameAs(other)) return null;
  if (!current.isNamed && !other.isNamed) return null;
  if (!other.isNamed) return PayeeMergePlan(kept: current, joining: other);
  if (!current.isNamed) return PayeeMergePlan(kept: other, joining: current);
  if (current.hasMerged && other.hasMerged) return null;
  return other.hasMerged
      ? PayeeMergePlan(kept: other, joining: current)
      : PayeeMergePlan(kept: current, joining: other);
}

/// Whether [a] and [b] are the same name once tidied ([PayeeName]): the
/// same words in any case or order, as the suggester takes a namesake.
bool sameName(String a, String b) =>
    payeeSimilarity(PayeeName.of(a), PayeeName.of(b)) >= 1;

/// Whether [number] may be a person's: a phone, or a bank account whose
/// [name] is not a business's. Tills and paybills are businesses.
bool isPersonNumber(PayeeIdentifier number, String name) =>
    switch (number.kind) {
      PayeeIdentifierKind.phone => true,
      PayeeIdentifierKind.account => !namesBusiness(name),
      PayeeIdentifierKind.till || PayeeIdentifierKind.paybill => false,
    };

/// How a number is kept when the person says two are not one person:
/// `phone:0700***001`.
String numberKey(PayeeIdentifier number) =>
    '${number.kind.name}:${number.value}';

/// Each pair of [a]'s and [b]'s numbers ([numberKey]), the smaller first,
/// as "Someone else" remembers them.
Set<(String, String)> numberPairs(PayeeParty a, PayeeParty b) => {
  for (final x in a.numbers)
    for (final y in b.numbers)
      if (numberKey(x).compareTo(numberKey(y)) <= 0)
        (numberKey(x), numberKey(y))
      else
        (numberKey(y), numberKey(x)),
};

/// What a merge made: the one payee, and the merge that a split undoes.
class PayeeMerged {
  const PayeeMerged({
    required this.mergeId,
    required this.payeeName,
    required this.numberCount,
  });

  final int mergeId;
  final String payeeName;

  /// How many numbers the payee now has.
  final int numberCount;
}

/// One of a payee's numbers, as its sheet lists them.
class PayeeNumber {
  const PayeeNumber({
    required this.number,
    required this.transactionCount,
    this.mergeId,
  });

  final PayeeIdentifier number;

  /// The payee's transactions this number reaches.
  final int transactionCount;

  /// The merge it joined the payee by, which splitting it off undoes; null
  /// for a number the payee had of its own.
  final int? mergeId;
}

/// A payee's numbers, and namesakes on other numbers it could be one with.
class PayeeNumbers {
  const PayeeNumbers({
    required this.payee,
    required this.numbers,
    this.namesakes = const [],
  });

  /// The payee, as one side of "Same person?".
  final PayeeParty payee;
  final List<PayeeNumber> numbers;

  /// Payees and numbers of the same name, each a person's on another
  /// number, not said to be someone else.
  final List<PayeeParty> namesakes;
}

/// What splitting a number off a payee puts back, for the sheet that asks.
class PayeeSplit {
  const PayeeSplit({
    required this.mergeId,
    required this.payeeName,
    required this.numbers,
    required this.transactionCount,
    required this.formerName,
    this.formerWasPayee = false,
    this.categoryName,
    this.formerCategoryName,
  });

  final int mergeId;

  /// The payee it leaves.
  final String payeeName;

  /// The numbers that go.
  final List<PayeeIdentifier> numbers;

  /// Their transactions, which go with them.
  final int transactionCount;

  /// The payee it was, or the name its messages print.
  final String formerName;

  /// Whether it was a payee of its own, which comes back; otherwise it was
  /// a number no payee named, and is again.
  final bool formerWasPayee;

  /// The payee's category now; null is none.
  final String? categoryName;

  /// The category it had before, which it has again; null is none.
  final String? formerCategoryName;
}
