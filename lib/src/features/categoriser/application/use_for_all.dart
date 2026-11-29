import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/time/clock.dart';
import '../../../data/repositories/category_suggestions_repository.dart';
import '../../../domain/categoriser/use_for_all.dart';
import '../../../domain/ledger/ledger_entry.dart';

/// "Use for all", as the screens offer it once a category is chosen: each
/// says how many transactions changed and can be undone.
class UseForAllActions {
  UseForAllActions(this._ref);

  final Ref _ref;

  /// [categoryId] for all of [entry]'s payee's transactions not set by
  /// hand, and remembered for later ones from them.
  Future<UseForAll> forPayeeOf(LedgerEntry entry, int categoryId) => _ref
      .read(categorySuggestionsRepositoryProvider)
      .useForPayee(
        entry,
        categoryId: categoryId,
        at: _ref.read(clockProvider)(),
      );

  /// [categoryId] becomes payee [payeeId]'s category, and [chosenOn], the
  /// transaction it was chosen on, follows the payee again.
  Future<UseForAll> asPayeeCategory(
    int payeeId,
    int categoryId, {
    required int chosenOn,
  }) => _ref
      .read(categorySuggestionsRepositoryProvider)
      .setPayeeCategory(payeeId, categoryId, chosenOn: chosenOn);
}

final useForAllProvider = Provider<UseForAllActions>(UseForAllActions.new);
