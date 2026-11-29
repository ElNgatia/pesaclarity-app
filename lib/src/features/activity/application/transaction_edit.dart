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
/// [rowOrigin] and [canHideFromTotals]); null once it is gone. Follows
/// every change to the ledger and to the space's members and rule.
final rowOriginProvider = FutureProvider.autoDispose.family<RowChanges?, int>((
  ref,
  id,
) async {
  ref.watch(ledgerChangesProvider);
  final found = await ref.watch(transactionEditsProvider).factsOf(id);
  if (found == null) return null;
  final (row, facts, role) = found;
  final share = await ref.watch(shareOverviewProvider.future);
  final policy = await ref.watch(sharePolicyProvider.future);
  final origin = rowOrigin(
    facts.withKeptToOthers(keptFromMe(row, share, policy)),
  );
  return RowChanges(
    origin,
    hidden: row.hiddenFromTotals,
    canHide: canHideFromTotals(
      origin,
      role,
      linked:
          row.lentLoanId != null || row.debtId != null || row.goalId != null,
    ),
  );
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

  /// Hides [id] from totals, or counts it again.
  Future<void> setHidden(int id, {required bool hidden}) =>
      _edits.setHidden(id, hidden: hidden);

  /// Puts back [id] from Recently deleted, with the same id, tags and
  /// links. Returns false when it cannot: its account is gone.
  Future<bool> restoreDeleted(int id) => _edits.restoreDeleted(id);

  /// Lets go of [ids] in Recently deleted, for good.
  Future<void> forget(Iterable<int> ids) => _edits.forget(ids);

  /// Deletes [id]. Returns what brings it back as it was (true when it
  /// did), or null when it was gone already.
  Future<Future<bool> Function()?> delete(int id) async {
    final edits = _edits;
    final deleted = await edits.delete(id);
    if (deleted == null) return null;
    return () => edits.restore(deleted);
  }
}

/// A transaction Recently deleted keeps (decision 0036), as its list
/// shows it.
class DeletedRow {
  const DeletedRow({
    required this.id,
    required this.accountId,
    required this.occurredAt,
    required this.amountMinor,
    required this.currency,
    required this.outflow,
    required this.goesAt,
    this.name,
  });

  final int id;
  final int accountId;
  final DateTime occurredAt;
  final int amountMinor;
  final String currency;
  final bool outflow;

  /// When it goes for good.
  final DateTime goesAt;

  /// Who it was paid to or received from, as typed.
  final String? name;
}

/// What Recently deleted keeps in the open space, newest deletion first.
/// What is older than 30 days goes when it is first read.
final recentlyDeletedProvider = StreamProvider.autoDispose<List<DeletedRow>>((
  ref,
) async* {
  final edits = ref.watch(transactionEditsProvider);
  await edits.forgetOld();
  yield* edits.watchDeleted().map(
    (kept) => [
      for (final k in kept)
        DeletedRow(
          id: k.deleted.row.id,
          accountId: k.deleted.row.accountId,
          occurredAt: k.deleted.row.occurredAt,
          amountMinor: k.deleted.row.amountMinor,
          currency: k.deleted.row.currency,
          outflow: k.deleted.row.direction == TransactionDirection.outflow,
          goesAt: k.goesAt,
          name: k.deleted.row.counterpartyName,
        ),
    ],
  );
});

final transactionEditorProvider = Provider<TransactionEditor>(
  TransactionEditor.new,
);
