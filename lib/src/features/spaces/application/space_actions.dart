import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/time/clock.dart';
import '../../../data/database/database_providers.dart';
import '../../../data/database/space_databases.dart';
import '../../../data/repositories/category_seeds.dart';
import '../../../data/repositories/institutions_repository.dart';
import '../../../data/repositories/money_repair.dart';
import '../../../domain/spaces/line_routing.dart';
import '../../../domain/spaces/space.dart';
import '../../../domain/spaces/space_categories.dart';
import '../data/space_files.dart';
import 'routing_providers.dart';

/// Opens the space [spaceId].
Future<void> switchToSpace(WidgetRef ref, String spaceId) =>
    ref.read(activeSpaceIdProvider.notifier).switchTo(spaceId);

/// Marks the question of which space to open as answered.
void answerSpaceQuestion(WidgetRef ref) =>
    ref.read(spaceQuestionProvider.notifier).answered();

/// Whether to ask which space to open before the app opens.
final askSpaceQuestionProvider = Provider<bool>(
  (ref) => ref.watch(spaceQuestionProvider),
);

/// Which space the app opens in: the last one, or one chosen.
final openSpaceSettingProvider = Provider<String>(
  (ref) => ref.watch(openSpaceChoiceProvider),
);

/// Sets which space the app opens in to [choice].
Future<void> chooseOpenSpace(WidgetRef ref, String choice) =>
    ref.read(openSpaceChoiceProvider.notifier).choose(choice);

/// Lines Personal reads, whichever space is open.
final personalLinesProvider = StreamProvider<Set<String>>(
  (ref) =>
      DriftInstitutionsRepository(ref.watch(personalDatabaseProvider))
          .watchSelectedIds(),
);

/// Says where the money on [institutionId] goes for the business
/// [businessId].
Future<void> setBusinessLine(
  WidgetRef ref,
  String institutionId,
  LineChoice choice, {
  required String businessId,
}) => ref
    .read(routingRulesProvider.notifier)
    .setLine(
      institutionId,
      choice,
      businessId: businessId,
      business: ref.read(institutionsRepositoryProvider),
      personal: DriftInstitutionsRepository(ref.read(personalDatabaseProvider)),
    );

/// What Personal holds for a space on the owner's accounts, by Held for
/// account (decision 0027).
final heldForSpaceProvider = FutureProvider.autoDispose
    .family<Map<int, int>, String>(
      (ref, spaceId) =>
          heldForSpaceIn(ref.watch(personalDatabaseProvider), spaceId),
    );

/// What clearing a space from `from` up to `to` takes off its money on the
/// owner's accounts (decision 0027, owner's decision 9).
final clearedPartProvider = FutureProvider.autoDispose
    .family<int, (String, DateTime, DateTime)>((ref, key) async {
      final (spaceId, from, to) = key;
      final (db, close) = await ref.watch(spaceDatabasesProvider).open(spaceId);
      try {
        return (await ownersPartIn(
          db,
          from: from,
          to: to,
        )).values.fold<int>(0, (sum, v) => sum + v);
      } finally {
        if (close) await db.close();
      }
    });

/// Makes what Personal holds for [space] the owner's own.
Future<void> settleHeldForSpace(WidgetRef ref, Space space) async {
  final personal = ref.read(personalDatabaseProvider);
  await settleHeldFor(
    personal,
    spaceId: space.id,
    spaceName: space.name,
    payCategoryId: await ensureCategory(personal, payFromBusinessSeed),
    at: ref.read(clockProvider)(),
  );
}

/// Saves, once the repair was shown, what is still to ask. Reads the store
/// now, so it saves after the sheets close.
Future<void> Function(MoneyRepairResult left) moneyRepairShownSaver(
  WidgetRef ref,
) {
  final store = MoneyRepairStore(ref.read(personalDatabaseProvider));
  return (left) =>
      store.save(MoneyRepairState(ran: true, shown: true, result: left));
}

/// Sets the business's part of the owner's line in [question] to
/// [partMinor].
Future<void> setSpacePartFor(
  WidgetRef ref,
  RepairQuestion question, {
  required String businessName,
  required int partMinor,
}) async {
  final (db, close) = await ref
      .read(spaceDatabasesProvider)
      .open(question.spaceId);
  try {
    await setSpacePart(
      personal: ref.read(personalDatabaseProvider),
      business: db,
      businessId: question.spaceId,
      businessName: businessName,
      ownersAccountId: question.ownersAccountId,
      partMinor: partMinor,
      at: ref.read(clockProvider)(),
    );
  } finally {
    if (close) await db.close();
  }
}

/// What closes the app after everything is deleted.
AppRestarter readAppRestarter(WidgetRef ref) => ref.read(appRestarterProvider);
