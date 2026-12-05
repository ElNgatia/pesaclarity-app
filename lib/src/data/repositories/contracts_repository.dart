import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/hours/contract.dart';
import '../database/app_database.dart';
import '../database/database_providers.dart';

/// Clients' contracts and their projects.
abstract interface class ContractsRepository {
  /// Every contract, oldest first, with its projects.
  Future<List<Contract>> all();

  /// Keeps [contract] and its projects, and returns its id. Projects it no
  /// longer lists are removed; hours logged on them stay, without one.
  Future<int> save(Contract contract, {required DateTime at});
}

class DriftContractsRepository implements ContractsRepository {
  DriftContractsRepository(this._db);

  final AppDatabase _db;

  T _enum<T extends Enum>(List<T> values, String name, T fallback) =>
      values.where((v) => v.name == name).firstOrNull ?? fallback;

  @override
  Future<List<Contract>> all() async {
    final projects = <int, List<ContractProject>>{};
    for (final p in await (_db.select(
      _db.contractProjects,
    )..orderBy([(p) => OrderingTerm.asc(p.id)])).get()) {
      projects
          .putIfAbsent(p.contractId, () => [])
          .add(
            ContractProject(
              id: p.id,
              name: p.name,
              rateMinor: p.rateMinor,
              currency: p.currency,
            ),
          );
    }
    return [
      for (final r in await (_db.select(
        _db.contracts,
      )..orderBy([(c) => OrderingTerm.asc(c.id)])).get())
        Contract(
          id: r.id,
          client: r.client,
          currency: r.currency,
          pricing: _enum(
            ContractPricing.values,
            r.pricing,
            ContractPricing.byDay,
          ),
          rateMinor: r.rateMinor,
          hoursPerDay: r.hoursPerDay,
          partDay: _enum(PartDay.values, r.partDay, PartDay.exactHours),
          minDays: r.minDays,
          maxDays: r.maxDays,
          withholdingRate: r.withholdingRate,
          invoiceEvery: _enum(
            InvoiceEvery.values,
            r.invoiceEvery,
            InvoiceEvery.monthEnd,
          ),
          dueDays: r.dueDays,
          payIntoAccountId: r.payIntoAccountId,
          projects: projects[r.id] ?? const [],
          feeMinor: r.feeMinor,
          includedMinutes: r.includedMinutes,
          rollover: _enum(Rollover.values, r.rollover, Rollover.none),
          invoiceDay: r.invoiceDay,
        ),
    ];
  }

  @override
  Future<int> save(Contract c, {required DateTime at}) =>
      _db.transaction(() async {
        final row = ContractsCompanion(
          client: Value(c.client.trim()),
          currency: Value(c.currency),
          pricing: Value(c.pricing.name),
          rateMinor: Value(c.rateMinor),
          hoursPerDay: Value(c.hoursPerDay),
          partDay: Value(c.partDay.name),
          minDays: Value(c.minDays),
          maxDays: Value(c.maxDays),
          withholdingRate: Value(c.withholdingRate),
          invoiceEvery: Value(c.invoiceEvery.name),
          dueDays: Value(c.dueDays),
          payIntoAccountId: Value(c.payIntoAccountId),
          feeMinor: Value(c.feeMinor),
          includedMinutes: Value(c.includedMinutes),
          rollover: Value(c.rollover.name),
          invoiceDay: Value(c.invoiceDay),
        );
        final id = c.id == null
            ? await _db
                  .into(_db.contracts)
                  .insert(row.copyWith(createdAt: Value(at)))
            : c.id!;
        if (c.id != null) {
          await (_db.update(
            _db.contracts,
          )..where((r) => r.id.equals(id))).write(row);
        }
        final kept = [
          for (final p in c.projects)
            if (p.id != null) p.id!,
        ];
        final gone = await (_db.select(
          _db.contractProjects,
        )..where((p) => p.contractId.equals(id) & p.id.isNotIn(kept))).get();
        final goneIds = [for (final p in gone) p.id];
        if (goneIds.isNotEmpty) {
          await (_db.update(_db.hourEntries)
                ..where((h) => h.projectId.isIn(goneIds)))
              .write(const HourEntriesCompanion(projectId: Value(null)));
          await (_db.delete(
            _db.contractProjects,
          )..where((p) => p.id.isIn(goneIds))).go();
        }
        for (final p in c.projects) {
          final project = ContractProjectsCompanion(
            contractId: Value(id),
            name: Value(p.name.trim()),
            rateMinor: Value(p.rateMinor),
            currency: Value(p.currency),
          );
          if (p.id == null) {
            await _db.into(_db.contractProjects).insert(project);
          } else {
            await (_db.update(
              _db.contractProjects,
            )..where((r) => r.id.equals(p.id!))).write(project);
            // Hours logged on it carry its name too.
            await (_db.update(_db.hourEntries)
                  ..where((h) => h.projectId.equals(p.id!)))
                .write(HourEntriesCompanion(project: Value(p.name.trim())));
          }
        }
        return id;
      });
}

final contractsRepositoryProvider = Provider<ContractsRepository>(
  (ref) => DriftContractsRepository(ref.watch(appDatabaseProvider)),
);
