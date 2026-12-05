import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../data/mappers/account_mappers.dart';
import '../../../data/repositories/institutions_repository.dart';
import '../../../domain/accounts/account_info.dart';
import '../../../domain/accounts/mpesa_lines.dart';
import '../../activity/application/activity_providers.dart';
import 'institution_catalogue.dart';
import 'mpesa_lines_providers.dart';

/// Ids of the institutions switched on in My accounts.
final selectedInstitutionIdsProvider = StreamProvider<Set<String>>(
  (ref) => ref.watch(institutionsRepositoryProvider).watchSelectedIds(),
);

/// Whether the open space reads M-Pesa itself, where the offer to split and
/// the questions about lines wait.
final readsMpesaHereProvider = Provider<AsyncValue<bool>>(
  (ref) => ref
      .watch(selectedInstitutionIdsProvider)
      .whenData((ids) => ids.contains(mpesaInstitutionId)),
);

/// SMS sender IDs the capture reads; every other sender is ignored.
final senderWatchListProvider = Provider<Set<String>>((ref) {
  final selected = ref.watch(selectedInstitutionIdsProvider).value ?? const {};
  return senderWatchList(ref.watch(institutionCatalogueProvider), selected);
});

/// The sender IDs of the [selected] institutions in [catalogue].
Set<String> senderWatchList(
  List<Institution> catalogue,
  Set<String> selected,
) => {
  for (final institution in institutionsReadWith(catalogue, selected))
    ...institution.senderIds,
};

/// The open space's accounts by id, as the screens see them.
final accountInfosProvider = Provider<AsyncValue<Map<int, AccountInfo>>>(
  (ref) => ref
      .watch(activityAccountsProvider)
      .whenData((all) => {for (final a in all.values) a.id: a.toInfo()}),
);

/// The open space's accounts in line order (see [byLineOrder]), each M-Pesa
/// line account named for its line (see [withLineNames]): My accounts'
/// list.
final namedAccountsProvider = Provider<AsyncValue<List<AccountInfo>>>((ref) {
  final lineAccounts = ref.watch(readLineAccountsProvider);
  final lines = ref.watch(mpesaLinesProvider).value ?? MpesaLines.empty;
  return ref.watch(activityAccountsProvider).whenData((all) {
    final named = withLineNames(all, lineAccounts).values.toList()
      ..sort(byLineOrder(lines, lineAccounts.keys));
    return [for (final a in named) a.toInfo()];
  });
});
