import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../data/repositories/stock_repository.dart';
import '../../../data/repositories/tabs_repository.dart';
import '../../../data/repositories/transactions_repository.dart';
import '../../../domain/sales/tab.dart';

/// Open tabs, the oldest first, following every change.
final openTabsProvider = FutureProvider<List<OpenTab>>((ref) {
  ref.watch(ledgerChangesProvider);
  return ref.watch(tabsRepositoryProvider).open();
});

/// One tab's lines, in the order they were added.
final tabLinesProvider = FutureProvider.family<List<TabLine>, int>((
  ref,
  tabId,
) {
  ref.watch(ledgerChangesProvider);
  return ref.watch(tabsRepositoryProvider).lines(tabId);
});

/// What open tabs hold of each item, in thousandths of its own unit.
final heldOnTabsProvider = FutureProvider<Map<int, int>>((ref) {
  ref.watch(ledgerChangesProvider);
  return ref.watch(tabsRepositoryProvider).held();
});

/// What the person does with tabs. Each is the repository's own step (see
/// [TabsRepository]); the screens ask for it here.
class TabActions {
  TabActions(this._ref);

  final Ref _ref;

  TabsRepository get _repo => _ref.read(tabsRepositoryProvider);

  /// Opens a tab for [name] at [at]; its id.
  Future<int> start(String name, {required DateTime at}) =>
      _repo.start(name, at: at);

  /// Puts [lines] on tab [tabId] at [at].
  Future<void> add(int tabId, List<SaleLine> lines, {required DateTime at}) =>
      _repo.add(tabId, lines, at: at);

  /// Closes tab [tabId] at [at].
  Future<void> close(int tabId, {required DateTime at}) =>
      _repo.close(tabId, at: at);
}

final tabActionsProvider = Provider<TabActions>(TabActions.new);
