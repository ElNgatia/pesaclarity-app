import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../data/database/database_providers.dart';
import '../../../data/repositories/space_move_repository.dart';
import '../../../data/repositories/split_repository.dart';
import '../../../data/repositories/transactions_repository.dart';
import '../../../domain/ledger/ledger_entry.dart';
import '../../../domain/plan/plan_inputs.dart';
import '../../../domain/split/split_payment.dart';
import '../../../domain/time/calendar.dart';
import '../../activity/application/activity_providers.dart';

final splitRepositoryProvider = Provider<SplitRepository>(
  (ref) => SplitRepository(ref.watch(appDatabaseProvider)),
);

/// The parts of transaction [id]; empty when it is not split.
final transactionPartsProvider = StreamProvider.autoDispose
    .family<List<TransactionPart>, int>(
      (ref, id) => ref.watch(splitRepositoryProvider).watchParts(id),
    );

/// The split remembered for a payee, by payee id.
final splitRuleProvider = FutureProvider.autoDispose.family<SplitRule?, int>(
  (ref, payeeId) => ref.watch(splitRepositoryProvider).ruleFor(payeeId),
);

/// Payments whose remembered split looked off, waiting to be asked about.
final splitAsksProvider = StreamProvider<List<SplitAsk>>(
  (ref) => ref.watch(splitRepositoryProvider).watchAsks(),
);

/// Activity's split payments from [from], as their parts' entries, by
/// transaction id: what a split row opens to and a category filter lists.
final activitySplitsProvider =
    FutureProvider.family<Map<int, List<LedgerEntry>>, CalendarDate>((
      ref,
      from,
    ) async {
      final entries = await ref.watch(activityEntriesProvider(from).future);
      final read = await withSplitParts(
        ref.watch(appDatabaseProvider),
        entries,
      );
      final out = <int, List<LedgerEntry>>{};
      for (final e in read) {
        if (e.isSplitPart) (out[e.id] ??= []).add(e);
      }
      return out;
    });

/// Saves, undoes and remembers splits.
class SplitActions {
  SplitActions(this._repository, [this._spaces]);

  final SplitRepository _repository;

  /// Places parts in other spaces there; none leaves every part here.
  final SpaceMoveRepository? _spaces;

  Future<void> save(int id, List<TransactionPart> parts) async {
    await _repository.saveSplit(id, parts);
    await _spaces?.placeSplitParts();
  }

  Future<void> undo(int id) async {
    await _repository.undoSplit(id);
    await _spaces?.placeSplitParts();
  }

  Future<void> remember(int payeeId, SplitRule rule) =>
      _repository.remember(payeeId, rule);

  /// Bill [recurringId]'s parts, as saved.
  Future<List<BillPart>> billParts(int recurringId) async =>
      (await _repository.billParts([recurringId]))[recurringId] ?? const [];

  Future<void> saveBillParts(int recurringId, List<BillPart> parts) =>
      _repository.saveBillParts(recurringId, parts);

  /// Leaves the payment whole without asking again.
  Future<void> dismissAsk(int id) => _repository.dismissAsk(id);
}

/// Keeps parts in other spaces placed there as the open space's records
/// change: a split saved before parts moved, a payment deleted or switched
/// away (its parts go with it), on every change and once on open.
final splitPartsPlacerProvider = Provider<void>((ref) {
  // One run at a time; a change during a run runs it once more after.
  Future<void>? running;
  var again = false;
  Future<void> run() async {
    do {
      again = false;
      try {
        await ref.read(spaceMoveRepositoryProvider).placeSplitParts();
      } on Object catch (error) {
        if (kDebugMode) debugPrint('Placing split parts failed: $error');
      }
    } while (again);
  }

  ref.listen(ledgerChangesProvider, (_, _) {
    if (running != null) {
      again = true;
      return;
    }
    running = run().whenComplete(() => running = null);
  }, fireImmediately: true);
});

final splitActionsProvider = Provider<SplitActions>(
  (ref) => SplitActions(
    ref.watch(splitRepositoryProvider),
    ref.watch(spaceMoveRepositoryProvider),
  ),
);
