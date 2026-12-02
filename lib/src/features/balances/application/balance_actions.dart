import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../data/repositories/balances_repository.dart';
import '../../../data/repositories/categories_repository.dart';
import '../../../data/repositories/fuliza_tracking.dart';
import '../../../data/repositories/transactions_repository.dart';
import '../../../domain/enums.dart';
import '../../../domain/ledger/balance_check.dart';
import '../../../domain/ledger/ledger_entry.dart';
import '../../../domain/ledger/own_move_question.dart';
import '../data/missing_entries.dart';

/// The balances, for setting, correcting and adding to them.
final balanceEditsProvider = Provider<BalancesRepository>(
  (ref) => ref.watch(balancesRepositoryProvider),
);

/// Whether the open space shows Fuliza; false while that loads.
final fulizaShownProvider = Provider<bool>(
  (ref) => ref.watch(fulizaTrackingProvider).value?.shown ?? false,
);

/// Whether the open space has Fuliza and the person tracks it; unseen
/// while that loads.
final fulizaTrackingNowProvider = Provider<FulizaTracking>(
  (ref) => ref.watch(fulizaTrackingProvider).value ?? FulizaTracking.unseen,
);

/// Sets the open space's "Track Fuliza" switch to [track].
Future<void> setFulizaTracked(WidgetRef ref, bool track) =>
    ref.read(fulizaTrackedProvider.notifier).setTracked(track);

/// Applies [fix].
Future<void> applyGapFix(WidgetRef ref, GapFix fix) {
  final repository = ref.read(balancesRepositoryProvider);
  return switch (fix) {
    RemoveCopy(:final entryId, :final keptId) => repository.removeCopy(
      entryId,
      keptId: keptId,
    ),
    MoveHere(:final entryId, :final toAccountId) => repository.moveToAccount(
      entryId,
      toAccountId,
    ),
  };
}

/// Records a correction that closes [gap], just before its later balance.
Future<void> correctGap(WidgetRef ref, BalanceGap gap, String currency) =>
    recordGapCorrection(ref.read(balancesRepositoryProvider), gap, currency);

/// [correctGap] in [repository]. Two balances printed in the same minute
/// leave no time between them: the correction then goes with the later one
/// and states its balance, so the balances that follow count from it.
Future<void> recordGapCorrection(
  BalancesRepository repository,
  BalanceGap gap,
  String currency,
) {
  final at = gap.to.occurredAt.subtract(const Duration(seconds: 1));
  if (!identical(gap.from, gap.to) &&
      !gap.to.occurredAt.isAfter(gap.from.occurredAt)) {
    return repository.setBalance(
      gap.accountId,
      statedMinor: gap.reportedMinor,
      differenceMinor: gap.gapMinor,
      at: gap.to.occurredAt,
      currency: currency,
    );
  }
  return repository.addGapCorrection(
    gap.accountId,
    differenceMinor: gap.gapMinor,
    at: at.isAfter(gap.from.occurredAt) || identical(gap.from, gap.to)
        ? at
        : gap.from.occurredAt,
    currency: currency,
  );
}

/// Adds a payment missing from a gap on account [accountId], in the
/// category with [categoryKey] when there is one.
Future<void> addMissingEntry(
  WidgetRef ref, {
  required int accountId,
  required DateTime at,
  required int amountMinor,
  required bool out,
  required TransactionKind kind,
  required String currency,
  required String? counterpartyName,
  required String? categoryKey,
}) async {
  final categoryId = categoryKey == null
      ? null
      : (await ref.read(categoriesRepositoryProvider).byKey(categoryKey))?.id;
  await ref
      .read(transactionsRepositoryProvider)
      .add(
        missingEntry(
          accountId: accountId,
          at: at,
          amountMinor: amountMinor,
          out: out,
          kind: kind,
          currency: currency,
          counterpartyName: counterpartyName,
          categoryId: categoryId,
        ),
      );
}

/// Answers "Was this a move between your accounts?" for [question].
Future<void> answerOwnMove(
  WidgetRef ref,
  OwnMoveQuestion question, {
  required bool yes,
}) => ref
    .read(transactionsRepositoryProvider)
    .answerOwnMove(question.outflowId, question.inflowId, yes: yes);

/// Takes [shown] out of its own transfer: unpairs it, or forgets the other
/// account it waits for.
Future<void> unmatchOwnTransfer(WidgetRef ref, LedgerEntry shown) {
  final transactions = ref.read(transactionsRepositoryProvider);
  return shown.transferPairId != null
      ? transactions.unmatch(shown.id)
      : transactions.setTransferAccount(shown.id, null);
}

/// Pairs money out [outflowId] with money in [inflowId] as an own transfer.
Future<void> matchOwnTransfer(WidgetRef ref, int outflowId, int inflowId) =>
    ref.read(transactionsRepositoryProvider).match(outflowId, inflowId);

/// Marks transaction [id] as money moved to or from account [accountId],
/// whose side can come later.
Future<void> setTransferAccount(WidgetRef ref, int id, int accountId) =>
    ref.read(transactionsRepositoryProvider).setTransferAccount(id, accountId);

/// Removes balance correction [id].
Future<void> undoCorrection(WidgetRef ref, int id) =>
    ref.read(balancesRepositoryProvider).undoCorrection(id);
