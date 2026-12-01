import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/time/calendar.dart';
import '../database/app_database.dart';
import '../database/database_providers.dart';

/// Each day's daily amount, as Home worked it out on that day.
abstract interface class DailyAmountsRepository {
  /// Keeps [dailyMinor] as [day]'s amount: the first value worked out on a
  /// day adds the row, and later ones replace it, so the day ends with its
  /// last value.
  Future<void> record(CalendarDate day, int dailyMinor);

  /// The amounts kept for days in `[from, to)`, by day. Days with no row
  /// (before this was kept, or when Home was not opened) are missing.
  Future<Map<CalendarDate, int>> between(CalendarDate from, CalendarDate to);
}

class DriftDailyAmountsRepository implements DailyAmountsRepository {
  DriftDailyAmountsRepository(this._db);

  final AppDatabase _db;

  @override
  Future<void> record(CalendarDate day, int dailyMinor) => _db
      .into(_db.dailyAmounts)
      .insert(
        DailyAmountsCompanion.insert(
          day: day.startInstant,
          dailyMinor: dailyMinor,
        ),
        onConflict: DoUpdate(
          (_) => DailyAmountsCompanion(dailyMinor: Value(dailyMinor)),
        ),
      );

  @override
  Future<Map<CalendarDate, int>> between(
    CalendarDate from,
    CalendarDate to,
  ) async => {
    for (final r
        in await (_db.select(_db.dailyAmounts)..where(
              (d) =>
                  d.day.isBiggerOrEqualValue(from.startInstant) &
                  d.day.isSmallerThanValue(to.startInstant),
            ))
            .get())
      CalendarDate.local(r.day): r.dailyMinor,
  };
}

final dailyAmountsRepositoryProvider = Provider<DailyAmountsRepository>(
  (ref) => DriftDailyAmountsRepository(ref.watch(appDatabaseProvider)),
);
