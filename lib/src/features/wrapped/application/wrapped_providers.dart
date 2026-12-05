import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/time/clock.dart';
import '../../../data/database/app_database.dart';
import '../../../data/database/space_databases.dart';
import '../../../data/repositories/app_settings_repository.dart';
import '../../../data/repositories/hours_repository.dart';
import '../../../data/repositories/transactions_repository.dart';
import '../../../data/repositories/year_review_queries.dart';
import '../../../domain/ledger/ledger_entry.dart';
import '../../../domain/ledger/ledger_role.dart';
import '../../../domain/spaces/space.dart';
import '../../../domain/time/calendar.dart';
import '../../../domain/wrapped/year_review.dart';
import '../../auth/application/auth_controller.dart';
import '../../currency/application/currency_controller.dart';
import '../../export/application/export_service.dart';

/// A day to use as today for "Your year", for trying it out of season:
/// `--dart-define=WRAP_TODAY=2026-12-01`. Empty in real builds.
const wrapTodayDefine = String.fromEnvironment('WRAP_TODAY');

/// Today, as "Your year" reads it: [wrapTodayDefine] when given, else the
/// clock's day. Tests override it to try other days.
final wrapTodayProvider = Provider<CalendarDate>((ref) {
  if (DateTime.tryParse(wrapTodayDefine) case final day?) {
    return CalendarDate(day.year, day.month, day.day);
  }
  return CalendarDate.local(ref.watch(clockProvider)());
});

/// Whether the story keeps still: no moving on by itself and nothing
/// drifting, as with reduced motion. Tests set it to settle.
final wrapStillProvider = Provider<bool>((ref) => false);

/// The year "Your year" is about today; null outside December and January.
final wrapYearProvider = Provider<int?>(
  (ref) => wrapYearOn(ref.watch(wrapTodayProvider)),
);

/// The years whose "Your year" has opened, kept with the app's settings.
class WrapSeenController extends AsyncNotifier<Set<int>> {
  static const settingsKey = 'wrapped.seen';

  @override
  Future<Set<int>> build() async {
    final json = await ref
        .watch(mainSettingsRepositoryProvider)
        .readJson(settingsKey);
    return {
      for (final y in (json?['years'] as List<Object?>?) ?? const [])
        if (y is int) y,
    };
  }

  Future<void> markSeen(int year) async {
    final years = {...await future, year};
    await ref.read(mainSettingsRepositoryProvider).writeJson(settingsKey, {
      'years': years.toList()..sort(),
    });
    state = AsyncData(years);
  }
}

final wrapSeenProvider = AsyncNotifierProvider<WrapSeenController, Set<int>>(
  WrapSeenController.new,
);

/// The calendar years with any transaction, in Personal or a business
/// space, newest first: each has a story in "Your years".
final yearsWithDataProvider = FutureProvider<List<int>>((ref) async {
  final databases = ref.watch(spaceDatabasesProvider);
  final years = <int>{
    ...await _inSpace(databases, personalSpaceId, yearsWithTransactions),
  };
  for (final space in await databases.listed()) {
    if (space.kind != SpaceKind.business) continue;
    years.addAll(await _inSpace(databases, space.id, yearsWithTransactions));
  }
  final thisYear = ref.watch(wrapTodayProvider).year;
  return years.where((y) => y <= thisYear).toList()
    ..sort((a, b) => b.compareTo(a));
});

/// "Your year" for any year, worked out on the phone from Personal and
/// every business space, against the year before it when there is one.
/// This year's runs up to today.
final yearReviewProvider = FutureProvider.family<YearReview?, int>((
  ref,
  year,
) async {
  final today = ref.watch(wrapTodayProvider);
  final databases = ref.watch(spaceDatabasesProvider);
  final converter = ref.watch(currencyConverterProvider);
  final name = ref.watch(displayNameProvider)?.trim().split(' ').first;
  // December two years back, so Fuliza repayments in January find draws.
  final from = CalendarDate(year - 2, 12, 1).startInstant;
  final to = CalendarDate(year + 1, 1, 1).startInstant;
  final yearFrom = CalendarDate(year, 1, 1);
  final yearTo = today.isBefore(CalendarDate(year + 1, 1, 1))
      ? today.addDays(1)
      : CalendarDate(year + 1, 1, 1);
  Future<T> inSpace<T>(String id, Future<T> Function(AppDatabase db) work) =>
      _inSpace(databases, id, work);
  Future<List<LedgerEntry>> entries(AppDatabase db) =>
      DriftTransactionsRepository(
        db,
        converter: converter,
      ).categoryEntries(from: from, to: to);

  final (personal, keys) = await inSpace(
    personalSpaceId,
    (db) async => (await entries(db), await categoryKeys(db)),
  );
  final businesses = <BusinessYear>[];
  var businessIn = (now: 0, before: 0);
  for (final space in await databases.listed()) {
    if (space.kind != SpaceKind.business) continue;
    final business = await inSpace(space.id, (db) async {
      final ledger = await entries(db);
      return (
        ledger,
        BusinessYear.of(
          space.name,
          hours: await DriftHoursRepository(db).between(yearFrom, yearTo),
          invoices: await wrapInvoices(db, from: yearFrom),
          entries: ledger,
          from: yearFrom,
          to: yearTo,
          compare: ledger.any((e) => e.date.isBefore(yearFrom)),
        ),
      );
    });
    businesses.add(business.$2);
    businessIn = (
      now: businessIn.now + _inBetween(business.$1, yearFrom, yearTo),
      before:
          businessIn.before +
          _inBetween(
            business.$1,
            CalendarDate(year - 1, 1, 1),
            CalendarDate(yearTo.year - 1, yearTo.month, yearTo.day),
          ),
    );
  }
  return YearReview.of(
    personal,
    year: year,
    today: today,
    categoryKeys: keys,
    businesses: businesses,
    businessInMinor: businessIn,
    name: name == null || name.isEmpty ? null : name,
  );
});

Future<T> _inSpace<T>(
  SpaceDatabases databases,
  String id,
  Future<T> Function(AppDatabase db) work,
) async {
  final (db, close) = await databases.open(id);
  try {
    return await work(db);
  } finally {
    if (close) await db.close();
  }
}

int _inBetween(List<LedgerEntry> entries, CalendarDate from, CalendarDate to) {
  var sum = 0;
  for (final e in entries) {
    if (!e.date.isBefore(from) && e.date.isBefore(to)) sum += incomeOf(e);
  }
  return sum;
}

/// The year to open "Your year" for by itself now, once: in December, when
/// it has not opened this year and the year has transactions. Null
/// otherwise.
final wrapOpensItselfProvider = FutureProvider<int?>((ref) async {
  final today = ref.watch(wrapTodayProvider);
  if (today.month != 12) return null;
  final seen = await ref.watch(wrapSeenProvider.future);
  if (seen.contains(today.year)) return null;
  final review = await ref.watch(yearReviewProvider(today.year).future);
  final opens = wrapOpensItself(
    today,
    seenYears: seen,
    hasTransactions: review != null && !review.isEmpty,
  );
  return opens ? today.year : null;
});

/// Shares a PNG of the share card for a year through the phone's share
/// sheet.
final shareYearCardProvider =
    Provider<Future<void> Function(Uint8List png, int year)>(
      (ref) => (png, year) async {
        final dir = await ref.read(exportCacheDirectoryProvider)();
        final file = File('${dir.path}/your-$year.png');
        await file.writeAsBytes(png, flush: true);
        await ref
            .read(fileSharerProvider)
            .share(file, mimeType: 'image/png', subject: 'My $year');
      },
    );
