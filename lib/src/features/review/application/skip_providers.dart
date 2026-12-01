import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/time/clock.dart';
import '../../../data/repositories/app_settings_repository.dart';
import '../../../data/repositories/ledger_history.dart';
import '../../../data/repositories/skipped_items_repository.dart';
import '../../../data/repositories/transactions_repository.dart';
import '../../../domain/ledger/ledger_entry.dart';
import '../../../domain/ledger/ledger_role.dart';
import 'sort_from_providers.dart';

export '../../../domain/review/skipped_item.dart';

/// Everything skipped, newest first.
final skippedItemsProvider = StreamProvider<List<SkippedItem>>(
  (ref) => ref.watch(skippedItemsRepositoryProvider).watchAll(),
);

/// The keys of everything skipped; empty while it loads.
final skippedKeysProvider = Provider<Set<String>>(
  (ref) => {
    for (final s
        in ref.watch(skippedItemsProvider).value ?? const <SkippedItem>[])
      s.key,
  },
);

/// One item to skip: its key and how the Skipped list names it.
typedef ToSkip = ({String key, String title, String detail});

/// Skips [items] now. They leave the lists and counts that ask about
/// them; totals and Activity keep them.
Future<void> skipItems(WidgetRef ref, Iterable<ToSkip> items) => ref
    .read(skippedItemsRepositoryProvider)
    .skip(items, at: ref.read(clockProvider)());

/// Brings [keys] back to be sorted.
Future<void> unskipItems(WidgetRef ref, Iterable<String> keys) =>
    ref.read(skippedItemsRepositoryProvider).unskip(keys);

/// Why a row is in Not yet sorted.
enum UnsortedKind {
  /// Spending with no category.
  noCategory,

  /// Money in from someone not named yet.
  noName,
}

/// One row of Not yet sorted.
class UnsortedItem {
  const UnsortedItem(this.entry, this.kind, {this.duplicateOf});

  final LedgerEntry entry;
  final UnsortedKind kind;

  /// Another row that looks like the same payment; such a pair is never
  /// skipped, only kept both or one removed.
  final int? duplicateOf;

  /// Who it was with, as the message printed it.
  String get name =>
      entry.payeeName ?? entry.counterpartyName ?? 'Someone not named';

  /// The key that groups rows "like this": the same name.
  String get likeKey => name.trim().toLowerCase();
}

/// The pairs of rows the person said were both real ("Keep both").
class KeptBothController extends AsyncNotifier<Set<String>> {
  static const settingsKey = 'review.keptBoth';

  @override
  Future<Set<String>> build() async {
    final json = await ref
        .watch(appSettingsRepositoryProvider)
        .readJson(settingsKey);
    final list = json?['pairs'];
    return {
      if (list is List)
        for (final p in list)
          if (p is String) p,
    };
  }

  Future<void> keepBoth(int a, int b) async {
    final next = {...state.value ?? await future, pairKey(a, b)};
    await ref.read(appSettingsRepositoryProvider).writeJson(settingsKey, {
      'pairs': next.toList()..sort(),
    });
    state = AsyncData(next);
  }

  static String pairKey(int a, int b) => a < b ? '$a-$b' : '$b-$a';
}

final keptBothProvider = AsyncNotifierProvider<KeptBothController, Set<String>>(
  KeptBothController.new,
);

/// Not yet sorted from where sorting starts (see [SortFrom]): spending
/// with no category and money in with no name,
/// newest first, leaving out what was skipped. Two rows on the same
/// account, day and amount with the same name are flagged as a likely
/// duplicate, unless the person kept both.
final unsortedItemsProvider = FutureProvider<List<UnsortedItem>>((ref) async {
  final from = await ref.watch(sortFromProvider.future);
  return [
    for (final i in await ref.watch(allUnsortedItemsProvider.future))
      if (from.asks(i.entry.date)) i,
  ];
});

/// Every row of Not yet sorted, before any start date (see
/// [unsortedItemsProvider]).
final allUnsortedItemsProvider = FutureProvider<List<UnsortedItem>>((
  ref,
) async {
  ref.watch(ledgerChangesProvider);
  final skipped = ref.watch(skippedKeysProvider);
  final kept = await ref.watch(keptBothProvider.future);
  final entries = await readLedgerHistory(
    ref,
    from: DateTime.utc(1970),
    to: DateTime.utc(3000),
  );
  final rows = <(LedgerEntry, UnsortedKind)>[];
  for (final e in entries) {
    if (skipped.contains(skippedTransactionKey(e.id))) continue;
    final role = roleOf(e);
    if (role == LedgerRole.awaitingPayee) {
      rows.add((e, UnsortedKind.noName));
    } else if (role == LedgerRole.spending && e.categoryId == null) {
      rows.add((e, UnsortedKind.noCategory));
    }
  }
  final seen = <String, int>{};
  final twin = <int, int>{};
  for (final (e, _) in rows) {
    final key =
        '${e.accountId}|${e.date}|${e.amountMinor}|${e.direction}|'
        '${(e.counterpartyName ?? e.payeeName ?? '').toLowerCase()}';
    final other = seen[key];
    if (other != null &&
        !kept.contains(KeptBothController.pairKey(other, e.id))) {
      twin[e.id] = other;
      twin[other] = e.id;
    } else {
      seen[key] = e.id;
    }
  }
  return [
    for (final (e, kind) in rows)
      UnsortedItem(e, kind, duplicateOf: twin[e.id]),
  ]..sort((a, b) => b.entry.occurredAt.compareTo(a.entry.occurredAt));
});
