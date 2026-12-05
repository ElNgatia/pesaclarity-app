import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../data/database/space_databases.dart';
import '../../../data/repositories/account_edits.dart';
import '../../../data/repositories/accounts_repository.dart';
import '../../../data/repositories/institutions_repository.dart';
import '../../../data/repositories/transactions_repository.dart';
import '../../../domain/enums.dart';
import '../../../domain/spaces/space.dart';

/// Switches [institutionId] on or off in the open space.
Future<void> setInstitutionSelected(
  WidgetRef ref,
  String institutionId, {
  required bool selected,
}) => ref
    .read(institutionsRepositoryProvider)
    .setSelected(institutionId, selected: selected);

/// The space other than the open one that reads [institutionId], if any.
Future<Space?> institutionReader(WidgetRef ref, String institutionId) =>
    ref.read(spaceDatabasesProvider).readerOf(institutionId);

/// How many of account [accountId]'s transactions are in its own currency.
Future<int> countInOwnCurrency(WidgetRef ref, int accountId) =>
    ref.read(accountsRepositoryProvider).countInOwnCurrency(accountId);

/// Changes account [accountId]'s currency to [currency]; false when a rate
/// is missing.
Future<bool> setAccountCurrency(
  WidgetRef ref,
  int accountId,
  String currency,
) => ref.read(accountsRepositoryProvider).setCurrency(accountId, currency);

/// How many transactions an account has, and the first and last.
final accountStatsProvider = FutureProvider.autoDispose
    .family<({int count, DateTime? first, DateTime? last}), int>((
      ref,
      accountId,
    ) {
      ref.watch(ledgerChangesProvider);
      return ref.watch(accountEditsProvider).stats(accountId);
    });

/// Account [accountId]'s transaction count, and the first and last, now.
Future<({int count, DateTime? first, DateTime? last})> accountStats(
  WidgetRef ref,
  int accountId,
) => ref.read(accountEditsProvider).stats(accountId);

/// Saves what the account page changed (see [AccountEdits.save]).
Future<void> saveAccount(
  WidgetRef ref,
  int accountId, {
  String? name,
  AccountType? type,
  String? lastDigits,
  bool? hidden,
  bool? countsOnHand,
  bool setCountsOnHand = false,
}) => ref
    .read(accountEditsProvider)
    .save(
      accountId,
      name: name,
      type: type,
      lastDigits: lastDigits,
      hidden: hidden,
      countsOnHand: countsOnHand,
      setCountsOnHand: setCountsOnHand,
    );

/// Sets account [accountId]'s opening balance and date.
Future<void> setAccountOpening(
  WidgetRef ref,
  int accountId,
  int balanceMinor,
  DateTime date,
) => ref
    .read(accountsRepositoryProvider)
    .setOpening(accountId, balanceMinor, date);

/// Deletes account [accountId] and its transactions.
Future<void> deleteAccount(WidgetRef ref, int accountId) =>
    ref.read(accountEditsProvider).delete(accountId);

/// Moves account [fromId]'s transactions to [toId], then removes it.
Future<void> moveAndRemoveAccount(WidgetRef ref, int fromId, int toId) =>
    ref.read(accountEditsProvider).moveAndRemove(fromId, toId);
