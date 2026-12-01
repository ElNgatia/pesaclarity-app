import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../data/database/space_databases.dart';
import '../../../data/repositories/accounts_repository.dart';
import '../../../data/repositories/institutions_repository.dart';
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
