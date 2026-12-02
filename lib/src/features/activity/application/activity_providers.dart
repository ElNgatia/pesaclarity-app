import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/time/clock.dart';
import '../../../data/database/app_database.dart';
import '../../../data/database/database_providers.dart';
import '../../../data/mappers/category_mappers.dart';
import '../../../data/repositories/accounts_repository.dart';
import '../../../data/repositories/app_settings_repository.dart';
import '../../../data/repositories/categories_repository.dart';
import '../../../data/repositories/journal_repository.dart';
import '../../../data/repositories/transactions_repository.dart';
import '../../../domain/books/journal_balances.dart';
import '../../../domain/categories/category_info.dart';
import '../../../domain/ledger/activity_feed.dart';
import '../../../domain/ledger/ledger_entry.dart';
import '../../../domain/time/calendar.dart';
import '../../settings/application/week_start_provider.dart';
import '../data/hand_entries.dart' as hand;

/// Days of history Activity loads at first; "Show older" adds as much again.
const activityPageDays = 60;

/// Ledger entries from [from] to today, oldest first, refreshed whenever the
/// ledger changes. Always reaches back to this week's Monday so the weekly
/// totals are whole.
final activityEntriesProvider =
    FutureProvider.family<List<LedgerEntry>, CalendarDate>((ref, from) async {
      ref.watch(ledgerChangesProvider);
      final today = CalendarDate.local(ref.watch(clockProvider)());
      final monday = startOfWeek(today, ref.watch(weekStartsOnProvider));
      final start = from.isBefore(monday) ? from : monday;
      return ref
          .watch(transactionsRepositoryProvider)
          .ledgerEntries(
            from: start.startInstant,
            to: today.addDays(1).startInstant,
          );
    });

/// The open space's journal, which Activity's week in and out read
/// (decision 0018, stage 4), following every change to the ledger.
final activityJournalProvider = FutureProvider<JournalBalances>((ref) {
  ref.watch(ledgerChangesProvider);
  return readJournal(ref);
});

/// Accounts by id, for filters and line labels.
final activityAccountsProvider = StreamProvider<Map<int, Account>>(
  (ref) => ref
      .watch(accountsRepositoryProvider)
      .watchAll()
      .map((list) => {for (final a in list) a.id: a}),
);

/// Categories by id, for line labels and search.
final activityCategoriesProvider = StreamProvider<Map<int, Category>>(
  (ref) => ref
      .watch(categoriesRepositoryProvider)
      .watchAll()
      .map((list) => {for (final c in list) c.id: c}),
);

/// Categories by id, as the screens see them.
final activityCategoryInfosProvider =
    Provider<AsyncValue<Map<int, CategoryInfo>>>(
      (ref) => ref
          .watch(activityCategoriesProvider)
          .whenData((all) => {for (final c in all.values) c.id: c.toInfo()}),
    );

/// Clears the app setting [key], such as a note once it is closed.
Future<void> clearSettingNote(WidgetRef ref, String key) =>
    ref.read(appSettingsRepositoryProvider).writeJson(key, const {});

/// Adds a cash account named [name] in [currency], opened on [openingDate];
/// returns its id.
Future<int> addCashAccount(
  WidgetRef ref, {
  required String name,
  required String currency,
  required DateTime openingDate,
}) => hand.addCashAccount(
  ref.read(accountsRepositoryProvider),
  name: name,
  currency: currency,
  openingDate: openingDate,
);

/// Adds a transaction typed in by hand; returns its id.
Future<int> addManualTransaction(
  WidgetRef ref, {
  required int accountId,
  required DateTime occurredAt,
  required int amountMinor,
  required String currency,
  required TransactionDirection direction,
  required String? counterpartyName,
  required int? categoryId,
}) => hand.addManualTransaction(
  ref.read(transactionsRepositoryProvider),
  accountId: accountId,
  occurredAt: occurredAt,
  amountMinor: amountMinor,
  currency: currency,
  direction: direction,
  counterpartyName: counterpartyName,
  categoryId: categoryId,
);

/// The id of the open space, which chosen transactions move out of.
final openSpaceIdProvider = Provider<String>(
  (ref) => ref.watch(activeSpaceIdProvider),
);
