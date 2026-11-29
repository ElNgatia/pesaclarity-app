import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../data/database/database_providers.dart';
import '../../../data/repositories/savings_repository.dart';
import '../../../domain/savings/savings_account.dart';
import '../../../domain/savings/savings_product.dart';
import '../../../domain/savings/savings_prompt.dart';
import '../../../domain/spaces/space.dart';

// What the savings screens watch. Each follows the records, so a new
// payment, a typed balance or an answer shows without being asked for.

/// Counts changes behind the savings providers: the ledger's, and the
/// answers kept in settings ("It's not mine", the one-time line).
final savingsChangesProvider = StreamProvider<int>((ref) async* {
  var count = 0;
  await for (final _ in ref.watch(savingsRepositoryProvider).watchChanges()) {
    yield ++count;
  }
});

/// Whether savings accounts are offered in the open space: only Personal
/// keeps them in this version.
final savingsOfferedProvider = Provider<bool>(
  (ref) => ref.watch(activeSpaceIdProvider) == personalSpaceId,
);

/// Every savings account the open space keeps, oldest first.
final savingsAccountsProvider = FutureProvider<List<SavingsAccountSummary>>((
  ref,
) async {
  ref.watch(savingsChangesProvider);
  return ref.watch(savingsRepositoryProvider).accounts();
});

/// One savings account, by account id; null when it is not one.
final savingsAccountProvider =
    FutureProvider.family<SavingsAccountSummary?, int>((ref, accountId) async {
      ref.watch(savingsChangesProvider);
      return ref.watch(savingsRepositoryProvider).account(accountId);
    });

/// The question to ask under a payment in Activity, "Is this your Chumz
/// savings?" or "You have Ziidi. Add it?": null when there is nothing to
/// ask, after "It's not mine" or "Not now", and once the product is added.
/// Savings apps are asked about in Personal only; the M-Pesa family
/// (decision 0026 item 5) wherever its moves are read.
final savingsPromptProvider = FutureProvider<SavingsPrompt?>((ref) async {
  ref.watch(savingsChangesProvider);
  return ref
      .watch(savingsRepositoryProvider)
      .prompt(apps: ref.watch(savingsOfferedProvider));
});

/// What the records show of a savings product, by product id, for the sheet
/// that adds it: the account codes to name and the payments that would
/// change. Null for a product this app does not know.
final savingsDiscoveryProvider =
    FutureProvider.family<SavingsDiscovery?, String>((ref, productId) async {
      ref.watch(savingsChangesProvider);
      final product = savingsProductById(productId);
      if (product == null) return null;
      return ref.watch(savingsRepositoryProvider).discover(product);
    });

/// The line to show once after a savings product was added, under the
/// payment the question was asked under. Null once it was seen.
final savingsAddedNoticeProvider = FutureProvider<SavingsAddedNotice?>((
  ref,
) async {
  ref.watch(savingsChangesProvider);
  return ref.watch(savingsRepositoryProvider).addedNotice();
});

/// What a transaction, by id, is to a savings account: an entry on one, or
/// the payment such an entry mirrors. Null for every other transaction.
/// Such transactions are not unmatched, moved or undone one by one.
final savingsEntryProvider = FutureProvider.family<SavingsEntryLink?, int>((
  ref,
  transactionId,
) async {
  ref.watch(savingsChangesProvider);
  return ref.watch(savingsRepositoryProvider).entryOf(transactionId);
});

/// The savings products the person could add here: those the records show
/// payments into, or that they said are not theirs, and not added yet.
/// Savings apps in Personal only; an M-Pesa family member once it was
/// answered "Not now" (decision 0026 item 5), wherever its moves are read.
final savingsToAddProvider = FutureProvider<List<SavingsProduct>>((ref) async {
  ref.watch(savingsChangesProvider);
  final apps = ref.watch(savingsOfferedProvider);
  final repository = ref.watch(savingsRepositoryProvider);
  final added = {for (final a in await repository.accounts()) a.productId};
  final declined = await repository.declined();
  return [
    for (final product in savingsProducts)
      if (!added.contains(product.id))
        if (product.keptOnItsOwn
            ? declined.contains(product.id) &&
                  (await repository.discover(product)).found
            : apps &&
                  (declined.contains(product.id) ||
                      (await repository.discover(product)).found))
          product,
  ];
});

/// What the person does on the savings screens. Each is the repository's
/// own step (see [SavingsRepository]); the screens ask for it here.
class SavingsActions {
  SavingsActions(this._ref);

  final Ref _ref;

  SavingsRepository get _repo => _ref.read(savingsRepositoryProvider);

  /// Adds [product] as a savings account, opened at [at].
  Future<SavingsAdded> add(
    SavingsProduct product, {
    required DateTime at,
    String? name,
    List<SavingsPocketDraft> pockets = const [],
    int? promptedTransactionId,
  }) => _repo.add(
    product,
    at: at,
    name: name,
    pockets: pockets,
    promptedTransactionId: promptedTransactionId,
  );

  /// Savings account [accountId] as it is now; null when it is not one.
  Future<SavingsAccountSummary?> account(int accountId) =>
      _repo.account(accountId);

  /// "It's not mine", or "Not now": [productId] is not asked about again.
  Future<void> decline(String productId) => _repo.decline(productId);

  /// The balances the savings app shows at [at], by pocket id.
  Future<void> updateBalances(
    int accountId, {
    required Map<int, int> balanceByPocket,
    required DateTime at,
  }) =>
      _repo.updateBalances(accountId, balanceByPocket: balanceByPocket, at: at);

  /// Undoes the update typed at [at].
  Future<void> undoUpdate(int accountId, DateTime at) =>
      _repo.undoUpdate(accountId, at);

  /// A pocket's name, lock and whether its code is not the person's.
  Future<void> savePocket(
    int pocketId, {
    required String name,
    required DateTime? lockedUntil,
    bool ignored = false,
  }) => _repo.savePocket(
    pocketId,
    name: name,
    lockedUntil: lockedUntil,
    ignored: ignored,
  );

  /// Puts entry [transactionId] in pocket [pocketId], or in none.
  Future<void> assignEntry(int transactionId, int? pocketId) =>
      _repo.assignEntry(transactionId, pocketId);

  /// Gives the account another name.
  Future<void> rename(int accountId, String name) =>
      _repo.rename(accountId, name);

  /// Removes the account.
  Future<void> remove(int accountId) => _repo.remove(accountId);

  /// The line shown once after a product was added has been seen.
  Future<void> markAddedNoticeSeen() => _repo.markAddedNoticeSeen();
}

final savingsActionsProvider = Provider<SavingsActions>(SavingsActions.new);
