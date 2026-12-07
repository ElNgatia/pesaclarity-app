import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/time/clock.dart';
import '../../../data/database/app_database.dart';
import '../../../data/database/database_providers.dart';
import '../../../data/database/space_databases.dart';
import '../../../data/repositories/accounts_repository.dart';
import '../../../data/repositories/app_settings_repository.dart';
import '../../../data/repositories/journal_repository.dart';
import '../../../data/repositories/transactions_repository.dart';
import '../../../domain/income/income_sources.dart';
import '../../../domain/spaces/line_routing.dart';
import '../../../domain/spaces/space.dart';
import '../../../domain/spaces/space_summary.dart';
import '../../../domain/time/calendar.dart';
import '../../balances/application/balances_providers.dart';
import '../../income/application/income_providers.dart';
import '../../payees/application/payee_providers.dart';

/// Every space on this phone, Personal first, kept in Personal's database.
class SpacesController extends AsyncNotifier<List<Space>> {
  static const settingsKey = spacesListKey;

  @override
  Future<List<Space>> build() async => spacesFromJson(
    await ref.watch(mainSettingsRepositoryProvider).readJson(settingsKey),
  );

  /// Adds a space and opens it. Returns its id.
  /// [tills], [paybills] and [pochi] say which money on a shared line goes
  /// to it.
  Future<String> add(
    String name,
    SpaceKind kind, {
    List<String> tills = const [],
    List<String> paybills = const [],
    bool pochi = false,
  }) async {
    final clean = name.trim();
    if (clean.isEmpty) throw ArgumentError.value(name, 'name', 'is empty');
    final current = await future;
    final id = _newId(current);
    final next = [
      ...current,
      Space(
        id: id,
        name: clean,
        kind: kind,
        tills: tills,
        paybills: paybills,
        pochi: pochi,
      ),
    ];
    await _save(next);
    await ref.read(activeSpaceIdProvider.notifier).switchTo(id);
    await ref.read(appDatabaseProvider).becomeSpace(kind);
    // How money comes in, so a business plans week by week and a farm by
    // how long the money lasts, from the first day.
    final sources = switch (kind) {
      SpaceKind.business => {IncomeSource.business},
      SpaceKind.farm => {IncomeSource.seasonal},
      _ => null,
    };
    if (sources != null) {
      await ref.read(incomeSourcesProvider.notifier).choose(sources);
    }
    return id;
  }

  Future<void> rename(String id, String name) async {
    final clean = name.trim();
    if (clean.isEmpty) return;
    final current = await future;
    await _save([
      for (final s in current) s.id == id ? s.copyWith(name: clean) : s,
    ]);
  }

  /// Makes [id] a [kind] of space. Its records stay; its categories follow
  /// the new kind. [db] is that space's database.
  Future<void> changeKind(String id, SpaceKind kind, AppDatabase db) async {
    if (id == personalSpaceId) return;
    final current = await future;
    await db.becomeSpace(kind);
    await _save([
      for (final s in current) s.id == id ? s.copyWith(kind: kind) : s,
    ]);
  }

  /// Which money goes to [id]: its till numbers and its Pochi, and its
  /// paybills when given (kept as they are otherwise).
  Future<void> setMoneyMarkers(
    String id, {
    required List<String> tills,
    required bool pochi,
    List<String>? paybills,
  }) async {
    final current = await future;
    await _save([
      for (final s in current)
        s.id == id
            ? s.copyWith(tills: tills, paybills: paybills, pochi: pochi)
            : s,
    ]);
  }

  /// Names the till or paybill [number] as [id]'s, keeping its other
  /// markers.
  Future<void> addMarker(String id, ChannelKind kind, String number) async {
    final space = (await future).where((s) => s.id == id).firstOrNull;
    if (space == null) return;
    final paybill = kind == ChannelKind.paybill;
    final held = paybill ? space.paybills : space.tills;
    if (held.contains(number)) return;
    await setMoneyMarkers(
      id,
      tills: paybill ? space.tills : [...held, number],
      paybills: paybill ? [...held, number] : space.paybills,
      pochi: space.pochi,
    );
  }

  /// Stops the till or paybill [number] going to [id]. Money already on
  /// [id] stays there.
  Future<void> removeMarker(String id, ChannelKind kind, String number) async {
    final space = (await future).where((s) => s.id == id).firstOrNull;
    if (space == null) return;
    final paybill = kind == ChannelKind.paybill;
    await setMoneyMarkers(
      id,
      tills: [...space.tills.where((t) => paybill || t != number)],
      paybills: [...space.paybills.where((p) => !paybill || p != number)],
      pochi: space.pochi,
    );
  }

  /// Takes [id] off the list. Its files are handled by the caller.
  Future<void> remove(String id) async {
    if (id == personalSpaceId) return;
    await _save([
      for (final s in await future)
        if (s.id != id) s,
    ]);
  }

  /// Puts [space] back on the list, as it was.
  Future<void> putBack(Space space) async {
    final current = await future;
    if (current.any((s) => s.id == space.id)) return;
    await _save([...current, space]);
  }

  Future<void> _save(List<Space> spaces) async {
    await ref
        .read(mainSettingsRepositoryProvider)
        .writeJson(settingsKey, spacesToJson(spaces));
    state = AsyncData(spaces);
  }

  static String _newId(List<Space> existing) {
    final random = Random.secure();
    while (true) {
      final id = List.generate(
        8,
        (_) => 'abcdefghijklmnopqrstuvwxyz0123456789'[random.nextInt(36)],
      ).join();
      if (existing.every((s) => s.id != id)) return id;
    }
  }
}

final spacesProvider = AsyncNotifierProvider<SpacesController, List<Space>>(
  SpacesController.new,
);

/// Checks the space the app is about to open against the list, once the
/// list can be read and before any screen opens that space's database. A
/// space that is not on the list is never opened: no file is made for it
/// and no message is read into it. The app opens in Personal instead, and
/// "Open the app in" goes back to the last space used.
final openSpaceCheckProvider = FutureProvider<void>((ref) async {
  final listed = {
    for (final space in await ref.read(spacesProvider.future)) space.id,
  };
  if (!listed.contains(ref.read(activeSpaceIdProvider))) {
    await ref.read(activeSpaceIdProvider.notifier).switchTo(personalSpaceId);
  }
  final choice = ref.read(openSpaceChoiceProvider);
  if (choice != openLastSpace &&
      choice != askForSpace &&
      !listed.contains(choice)) {
    await ref.read(openSpaceChoiceProvider.notifier).choose(openLastSpace);
  }
});

/// The open space, or Personal while the list loads.
final activeSpaceProvider = Provider<Space>((ref) {
  final id = ref.watch(activeSpaceIdProvider);
  final spaces = ref.watch(spacesProvider).value ?? const [Space.personal];
  return spaces.firstWhere((s) => s.id == id, orElse: () => Space.personal);
});

/// What Home shows first for a space that is not Personal; null for
/// Personal.
final spaceSummaryProvider = FutureProvider<SpaceSummary?>((ref) async {
  ref.watch(ledgerChangesProvider);
  final space = ref.watch(activeSpaceProvider);
  if (space.kind == SpaceKind.personal) return null;
  final today = CalendarDate.local(ref.watch(clockProvider)());
  // A line no longer tracked leaves the balance.
  final untracked = await ref.watch(untrackedAccountIdsProvider.future);
  final accounts = [
    for (final a in await ref.watch(accountsRepositoryProvider).openings())
      if (!untracked.contains(a.id)) a,
  ];
  var from = today.addDays(-31 * farmSeasonMonths).startInstant;
  for (final a in accounts) {
    if (a.openingDate.isBefore(from)) from = a.openingDate;
  }
  final entries = await ref
      .watch(transactionsRepositoryProvider)
      .categoryEntries(from: from, to: today.addDays(1).startInstant);
  final categories = await ref.watch(categoriesProvider.future);
  return SpaceSummary.of(
    space.kind,
    entries,
    today: today,
    categories: {
      for (final c in categories)
        c.id: (key: c.key, name: c.name, type: c.type),
    },
    balanceMinor: accounts.isEmpty
        ? 0
        : (await readJournal(ref)).totalHeldAt(
            accounts,
            at: today.addDays(1).startInstant,
            where: (_) => true,
          ),
  );
});
