import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/time/clock.dart';
import '../../../data/repositories/accounts_repository.dart';
import '../../../data/repositories/day_closes_repository.dart';
import '../../../data/repositories/journal_repository.dart';
import '../../../data/repositories/transactions_repository.dart';
import '../../../domain/close/day_close.dart';
import '../../../domain/enums.dart';
import '../../../domain/ledger/ledger_entry.dart';
import '../../sales/application/sales_providers.dart';
import 'business_day_providers.dart';

/// Today's drawer: what it should hold from the records.
final todayCashProvider = FutureProvider<DayCash>((ref) async {
  ref.watch(ledgerChangesProvider);
  final business = await ref.watch(businessDayProvider.future);
  final today = business.dayOf(ref.watch(clockProvider)());
  final cash = [
    for (final a in await ref.watch(accountsRepositoryProvider).openings())
      if (a.type == AccountType.cash) a,
  ];
  final entries = await ref
      .watch(transactionsRepositoryProvider)
      .ledgerEntries(from: DateTime.utc(1970), to: business.endOf(today));
  return dayCash(
    cash,
    entries,
    balances: await readJournal(ref),
    day: today,
    business: business,
  );
});

/// Money in today with no record yet.
final unmatchedTodayProvider = FutureProvider<List<LedgerEntry>>((ref) async {
  ref.watch(ledgerChangesProvider);
  final business = await ref.watch(businessDayProvider.future);
  final today = business.dayOf(ref.watch(clockProvider)());
  return ref
      .watch(salesControllerProvider)
      .unmatchedOn(today, business: business);
});

/// Close the day: keeps [close], what the drawer held against the records,
/// at [at].
Future<void> saveDayClose(
  WidgetRef ref,
  DayClose close, {
  required DateTime at,
}) => ref.read(dayClosesRepositoryProvider).save(close, at: at);
