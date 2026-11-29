import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/time/clock.dart';
import '../../../data/repositories/subscriptions_repository.dart';
import '../../../data/repositories/transactions_repository.dart';
import '../../../domain/enums.dart';
import '../../../domain/reminders/recurring_charges.dart';
import '../../../domain/subscriptions/subscriptions.dart';
import '../../../domain/time/calendar.dart';

/// Saved subscriptions, tracked and dismissed.
final savedSubscriptionsProvider = StreamProvider<List<Subscription>>(
  (ref) => ref.watch(subscriptionsRepositoryProvider).watchAll(),
);

/// Tracked subscriptions with their latest charges, their cost, and repeat
/// charges worth tracking. Reads a year back so yearly charges are found.
final subscriptionsOverviewProvider = FutureProvider<SubscriptionsOverview>((
  ref,
) async {
  ref.watch(ledgerChangesProvider);
  final saved = await ref.watch(savedSubscriptionsProvider.future);
  final today = CalendarDate.local(ref.watch(clockProvider)());
  final entries = await ref
      .watch(transactionsRepositoryProvider)
      .ledgerEntries(
        from: today.yearMonth.addMonths(-13).startInstant,
        to: today.addDays(1).startInstant,
      );
  return SubscriptionsOverview.of(saved: saved, entries: entries, today: today);
});

/// What the person does with subscriptions. Each is the repository's own
/// step (see [SubscriptionsRepository]); the screen asks for it here.
class SubscriptionActions {
  SubscriptionActions(this._ref);

  final Ref _ref;

  SubscriptionsRepository get _repo =>
      _ref.read(subscriptionsRepositoryProvider);

  /// "Track it": a suggested [charge] becomes a subscription.
  Future<int> track(RecurringCharge charge) => _repo.track(charge);

  /// "One-off": [charge] is not suggested again.
  Future<void> dismiss(RecurringCharge charge) => _repo.dismiss(charge);

  /// Adds a subscription typed in; its id.
  Future<int> add({
    required String name,
    required int amountMinor,
    required RecurrenceFrequency frequency,
    required CalendarDate nextDate,
  }) => _repo.add(
    name: name,
    amountMinor: amountMinor,
    frequency: frequency,
    nextDate: nextDate,
  );

  /// Saves the changes to [subscription].
  Future<void> update(Subscription subscription) => _repo.update(subscription);

  /// Stops tracking subscription [id].
  Future<void> remove(int id) => _repo.remove(id);
}

final subscriptionActionsProvider = Provider<SubscriptionActions>(
  SubscriptionActions.new,
);
