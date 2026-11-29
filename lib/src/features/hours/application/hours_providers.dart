import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../data/repositories/hours_repository.dart';
import '../../../data/repositories/transactions_repository.dart';
import '../../../domain/hours/hours.dart';
import '../../../domain/time/calendar.dart';
import '../../people/application/people_providers.dart';

/// Hours logged in the week starting on [from], a Monday.
final weekHoursProvider = FutureProvider.family<WeekHours, CalendarDate>((
  ref,
  from,
) async {
  ref.watch(ledgerChangesProvider);
  final entries = await ref
      .watch(hoursRepositoryProvider)
      .between(from, from.addDays(7));
  return WeekHours(from, entries);
});

/// Billable hours not on an invoice yet.
final unbilledHoursProvider = FutureProvider<List<HourEntry>>((ref) {
  ref.watch(ledgerChangesProvider);
  return ref.watch(hoursRepositoryProvider).unbilled();
});

/// Clients to suggest when logging, with their projects: those with hours
/// first, then customers.
final hourClientsProvider = FutureProvider<Map<String, List<String>>>((
  ref,
) async {
  ref.watch(ledgerChangesProvider);
  final logged = await ref.watch(hoursRepositoryProvider).clientsAndProjects();
  final customers = await ref.watch(customersProvider.future);
  return {
    ...logged,
    for (final c in customers)
      if (!logged.keys.any((k) => k.toLowerCase() == c.name.toLowerCase()))
        c.name: const <String>[],
  };
});

/// What the person does with hours. Each is the repository's own step (see
/// [HoursRepository]); the screens ask for it here.
class HoursActions {
  HoursActions(this._ref);

  final Ref _ref;

  HoursRepository get _repo => _ref.read(hoursRepositoryProvider);

  /// Logs [minutes] for [client] on [day]; the new entry's id.
  Future<int> log({
    required String client,
    required String what,
    required CalendarDate day,
    required int minutes,
    required DateTime at,
    String? project,
    bool billable = true,
    int? rateMinor,
  }) => _repo.log(
    client: client,
    what: what,
    day: day,
    minutes: minutes,
    at: at,
    project: project,
    billable: billable,
    rateMinor: rateMinor,
  );

  /// Saves the changes to [entry].
  Future<void> update(HourEntry entry) => _repo.update(entry);

  /// Deletes entry [id].
  Future<void> remove(int id) => _repo.remove(id);

  /// The rate last used for [client] and [project], or for [client].
  Future<int?> lastRate(String client, {String? project}) =>
      _repo.lastRate(client, project: project);

  /// [client]'s billable hours not on an invoice yet, oldest first.
  Future<List<HourEntry>> unbilled({String? client}) =>
      _repo.unbilled(client: client);
}

final hoursActionsProvider = Provider<HoursActions>(HoursActions.new);
