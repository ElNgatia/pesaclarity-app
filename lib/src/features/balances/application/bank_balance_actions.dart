import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/time/clock.dart';
import '../../../data/repositories/app_settings_repository.dart';
import '../../../data/repositories/balances_repository.dart';
import 'balance_actions.dart';
import 'balances_providers.dart';

/// Where the banks already asked "What's in these today?" are kept.
const _askedKey = 'bank_balances_asked';

/// The ids of the banks whose balance the person was already asked for,
/// after the first scan or since, whether they gave it or skipped it.
final askedBanksProvider = FutureProvider<Set<int>>((ref) async {
  final saved = await ref
      .watch(appSettingsRepositoryProvider)
      .readJson(_askedKey);
  final ids = saved?['ids'];
  return {
    if (ids is List)
      for (final id in ids)
        if (id is int) id,
  };
});

/// Banks of unknown balance not asked about yet: the question for them
/// shows again on Balances when one first appears after the first scan.
final banksToAskProvider = FutureProvider<List<AccountBalance>>((ref) async {
  final overview = await ref.watch(balancesOverviewProvider.future);
  final asked = await ref.watch(askedBanksProvider.future);
  return [
    for (final a in overview.unknown)
      if (!asked.contains(a.account.id)) a,
  ];
});

/// Remembers that [balances] were asked about, so they are not asked again.
Future<void> markBanksAsked(
  WidgetRef ref,
  Iterable<AccountBalance> balances,
) async {
  final store = ref.read(appSettingsRepositoryProvider);
  final asked = await ref.read(askedBanksProvider.future);
  await store.writeJson(_askedKey, {
    'ids': {...asked, for (final b in balances) b.account.id}.toList(),
  });
  ref.invalidate(askedBanksProvider);
}

/// Records that [balance]'s account holds [statedMinor] now: a checkpoint
/// at this moment. On a bank of unknown balance it changes nothing that
/// was recorded: the account's history is placed by working back from it,
/// so its opening follows, and no correction amount is booked. Elsewhere
/// it is the usual balance correction.
Future<void> setBalanceToday(
  WidgetRef ref,
  AccountBalance balance,
  int statedMinor,
) => recordBalanceToday(
  ref.read(balanceEditsProvider),
  balance,
  statedMinor,
  at: ref.read(clockProvider)(),
);

/// [setBalanceToday] in [repository], at [at].
Future<void> recordBalanceToday(
  BalancesRepository repository,
  AccountBalance balance,
  int statedMinor, {
  required DateTime at,
}) => repository.setBalance(
  balance.account.id,
  statedMinor: statedMinor,
  differenceMinor: balance.unknown ? 0 : statedMinor - balance.heldMinor,
  at: at,
  currency: balance.opening.currency,
);

/// "Yes, matches": the balance [balance] shows is right now, a checkpoint
/// that changes nothing and starts the month before asking again.
Future<void> confirmStillRight(WidgetRef ref, AccountBalance balance) =>
    setBalanceToday(ref, balance, balance.heldMinor);
