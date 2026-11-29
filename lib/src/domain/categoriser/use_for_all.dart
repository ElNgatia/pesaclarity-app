import '../payees/payee_directory.dart';

/// What "Use for all" did: how many transactions show another category
/// now, and how to put back exactly what was there.
class UseForAll {
  const UseForAll({required this.changed, required this.undo});

  /// Transactions whose category changed; the one it was chosen on, and any
  /// set by hand, are not among them.
  final int changed;

  /// Puts back what was there before, leaving alone any category set by
  /// hand since.
  final Future<void> Function() undo;
}

/// The category a transaction shows, as [applyPayee] decides it: null for
/// Uncategorised. [payeeCategoryId] and [payeeAsksPurpose] are its named
/// payee's, when it has one.
int? shownCategory({
  required int? categoryOverrideId,
  required int? autoCategoryId,
  required bool isInflow,
  int? payeeCategoryId,
  bool payeeAsksPurpose = false,
}) => applyPayee(
  PayeeRule(
    id: 0,
    displayName: '',
    defaultCategoryId: payeeCategoryId,
    askPurpose: payeeAsksPurpose,
  ),
  categoryOverrideId: categoryOverrideId,
  autoCategoryId: autoCategoryId,
  isInflow: isInflow,
).categoryId;

/// How many of [before]'s transactions, by id, show another category in
/// [after].
int changedCategories(Map<int, int?> before, Map<int, int?> after) => [
  for (final MapEntry(:key, :value) in before.entries)
    if (after.containsKey(key) && after[key] != value) key,
].length;
