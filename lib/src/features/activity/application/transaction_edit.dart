import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../data/database/app_database.dart';
import '../../../data/repositories/transaction_edits.dart';
import '../../../data/repositories/transactions_repository.dart';
import '../../../domain/ledger/row_origin.dart';
import '../../../domain/ledger/transaction_changes.dart';
import '../../../domain/sharing/share_rules.dart';
import '../../categoriser/application/auto_categoriser.dart';
import '../../categoriser/application/categoriser_providers.dart';
import '../../sharing/application/share_providers.dart';

export '../../../domain/ledger/row_origin.dart';
export '../../../domain/ledger/transaction_changes.dart';

/// Whether, in a shared space, [row] is another member's and the space's
/// "Someone else's transactions" rule keeps it from this member: a viewer
/// changes nothing; anyone may change what they added or typed in; the
/// Owner, and a chama's Treasurer, may change anything; others may unless
/// the rule says only the Owner.
bool keptFromMe(
  TransactionRecord row,
  ShareOverview share,
  SharePolicy policy,
) {
  if (!share.shared) return false;
  final role = share.myRole;
  if (!role.canSend) return true;
  final by = row.addedBy;
  if (by == null || by == share.myId || row.recordedBy == share.myId) {
    return false;
  }
  return policy.level(RuleArea.others) == ChangeLevel.restricted &&
      !policy.trusted(role);
}

/// What transaction [id] is for editing, deleting and hiding (see
/// [rowOrigin]); null once it is gone. Follows every change to the ledger
/// and to the space's members and rule.
final rowOriginProvider = FutureProvider.autoDispose.family<RowOrigin?, int>((
  ref,
  id,
) async {
  ref.watch(ledgerChangesProvider);
  final found = await ref.watch(transactionEditsProvider).factsOf(id);
  if (found == null) return null;
  final (row, facts) = found;
  final share = await ref.watch(shareOverviewProvider.future);
  final policy = await ref.watch(sharePolicyProvider.future);
  return rowOrigin(facts.withKeptToOthers(keptFromMe(row, share, policy)));
});

/// Edit, Delete and bringing a deleted transaction back, for the
/// transaction sheet.
class TransactionEditor {
  TransactionEditor(this._ref);

  final Ref _ref;

  TransactionEdits get _edits => _ref.read(transactionEditsProvider);

  /// Saves [changes] over [id]. A new name gets its category predicted
  /// again, unless the person chose one.
  Future<void> edit(int id, TransactionChanges changes) async {
    if (!await _edits.edit(id, changes)) return;
    if (changes.categoryId != null) return;
    final suggester = _ref.read(categorySuggesterProvider);
    if (suggester == null) return;
    unawaited(
      _ref
          .read(autoCategoriserProvider)
          .autoCategorise(suggester, transactionIds: [id]),
    );
  }

  /// Deletes [id]. Returns what brings it back as it was (true when it
  /// did), or null when it was gone already.
  Future<Future<bool> Function()?> delete(int id) async {
    final edits = _edits;
    final deleted = await edits.delete(id);
    if (deleted == null) return null;
    return () => edits.restore(deleted);
  }
}

final transactionEditorProvider = Provider<TransactionEditor>(
  TransactionEditor.new,
);
