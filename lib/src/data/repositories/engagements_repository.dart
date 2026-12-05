import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/hours/engagement.dart';
import '../../domain/time/calendar.dart';
import '../database/app_database.dart';
import '../database/database_providers.dart';

/// Jobs priced as a whole, with their milestones and changes.
abstract interface class EngagementsRepository {
  /// Every job, oldest first.
  Future<List<Engagement>> all();

  /// Keeps [job], its milestones and changes, and returns its id. Ones it
  /// no longer lists are removed.
  Future<int> save(Engagement job, {required DateTime at});

  /// Marks milestone [id] done on [on], billed by [invoiceId] when given.
  Future<void> markDone(int id, CalendarDate on, {int? invoiceId});

  /// Keeps [invoiceId] as the invoice for what job [id] held back.
  Future<void> setRetentionInvoice(int id, int invoiceId);
}

class DriftEngagementsRepository implements EngagementsRepository {
  DriftEngagementsRepository(this._db);

  final AppDatabase _db;

  @override
  Future<List<Engagement>> all() async {
    final milestones = <int, List<Milestone>>{};
    for (final m in await (_db.select(
      _db.milestones,
    )..orderBy([(m) => OrderingTerm.asc(m.id)])).get()) {
      milestones
          .putIfAbsent(m.engagementId, () => [])
          .add(
            Milestone(
              id: m.id,
              name: m.name,
              percent: m.percent,
              amountMinor: m.percent == null ? m.amountMinor ?? 0 : null,
              doneOn: m.doneOn == null ? null : CalendarDate.local(m.doneOn!),
              invoiceId: m.invoiceId,
            ),
          );
    }
    final changes = <int, List<JobChange>>{};
    for (final c in await (_db.select(
      _db.jobChanges,
    )..orderBy([(c) => OrderingTerm.asc(c.id)])).get()) {
      changes
          .putIfAbsent(c.engagementId, () => [])
          .add(JobChange(id: c.id, name: c.name, amountMinor: c.amountMinor));
    }
    return [
      for (final r in await (_db.select(
        _db.engagements,
      )..orderBy([(e) => OrderingTerm.asc(e.id)])).get())
        Engagement(
          id: r.id,
          client: r.client,
          name: r.name,
          currency: r.currency,
          quoteMinor: r.quoteMinor,
          retention: r.retention,
          retentionDays: r.retentionDays,
          dueDays: r.dueDays,
          withholdingRate: r.withholdingRate,
          retentionInvoiceId: r.retentionInvoiceId,
          milestones: milestones[r.id] ?? const [],
          changes: changes[r.id] ?? const [],
        ),
    ];
  }

  @override
  Future<int> save(Engagement job, {required DateTime at}) =>
      _db.transaction(() async {
        final row = EngagementsCompanion(
          client: Value(job.client.trim()),
          name: Value(job.name.trim()),
          currency: Value(job.currency),
          quoteMinor: Value(job.quoteMinor),
          retention: Value(job.retention),
          retentionDays: Value(job.retentionDays),
          dueDays: Value(job.dueDays),
          withholdingRate: Value(job.withholdingRate),
        );
        final id =
            job.id ??
            await _db
                .into(_db.engagements)
                .insert(row.copyWith(createdAt: Value(at)));
        if (job.id != null) {
          await (_db.update(
            _db.engagements,
          )..where((r) => r.id.equals(id))).write(row);
        }
        final keptMilestones = [for (final m in job.milestones) ?m.id];
        await (_db.delete(_db.milestones)..where(
              (m) => m.engagementId.equals(id) & m.id.isNotIn(keptMilestones),
            ))
            .go();
        for (final m in job.milestones) {
          final milestone = MilestonesCompanion(
            engagementId: Value(id),
            name: Value(m.name.trim()),
            percent: Value(m.percent),
            amountMinor: Value(m.amountMinor),
            doneOn: Value(m.doneOn?.startInstant),
            invoiceId: Value(m.invoiceId),
          );
          if (m.id == null) {
            await _db.into(_db.milestones).insert(milestone);
          } else {
            await (_db.update(
              _db.milestones,
            )..where((r) => r.id.equals(m.id!))).write(milestone);
          }
        }
        final keptChanges = [for (final c in job.changes) ?c.id];
        await (_db.delete(_db.jobChanges)..where(
              (c) => c.engagementId.equals(id) & c.id.isNotIn(keptChanges),
            ))
            .go();
        for (final c in job.changes) {
          if (c.id != null) continue;
          await _db
              .into(_db.jobChanges)
              .insert(
                JobChangesCompanion.insert(
                  engagementId: id,
                  name: c.name.trim(),
                  amountMinor: c.amountMinor,
                ),
              );
        }
        return id;
      });

  @override
  Future<void> markDone(int id, CalendarDate on, {int? invoiceId}) =>
      (_db.update(_db.milestones)..where((m) => m.id.equals(id))).write(
        MilestonesCompanion(
          doneOn: Value(on.startInstant),
          invoiceId: invoiceId == null
              ? const Value.absent()
              : Value(invoiceId),
        ),
      );

  @override
  Future<void> setRetentionInvoice(int id, int invoiceId) =>
      (_db.update(_db.engagements)..where((e) => e.id.equals(id))).write(
        EngagementsCompanion(retentionInvoiceId: Value(invoiceId)),
      );
}

final engagementsRepositoryProvider = Provider<EngagementsRepository>(
  (ref) => DriftEngagementsRepository(ref.watch(appDatabaseProvider)),
);
