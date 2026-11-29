import 'package:drift/drift.dart';

import '../../core/money/money.dart';
import '../../domain/ask/data_source.dart';
import '../../domain/ask/matcher.dart';
import '../../domain/ask/periods.dart';
import '../../domain/ask/understanding.dart';
import '../database/app_database.dart';

// The queries Ask's data source (`AppAskDataSource`) makes of the open
// space's database itself; every other figure it gives comes from the
// providers the screens use.

/// Everything a question can name in [db]: categories, payees, accounts,
/// items, and the names printed on messages from people not named as payees
/// yet.
Future<List<AskEntity>> askEntities(AppDatabase db) async {
  final payees = await db.select(db.payees).get();
  final out = <AskEntity>[
    for (final c in await db.select(db.categories).get())
      AskEntity(SlotKind.category, 'c:${c.id}', c.name),
    for (final p in payees)
      AskEntity(SlotKind.payee, 'p:${p.id}', p.displayName),
    for (final a in await db.select(db.accounts).get())
      AskEntity(SlotKind.account, 'a:${a.id}', a.name),
    for (final i in await db.select(db.items).get())
      AskEntity(SlotKind.item, 'i:${i.id}', i.name),
  ];
  // Names printed on messages from people not named as payees yet.
  final t = db.transactions;
  final query = db.selectOnly(t, distinct: true)
    ..addColumns([t.counterpartyName])
    ..where(t.payeeId.isNull() & t.counterpartyName.isNotNull());
  final named = {for (final p in payees) normaliseName(p.displayName)};
  for (final row in await query.get()) {
    final name = row.read(t.counterpartyName);
    if (name == null) continue;
    final key = normaliseName(name);
    if (key.isEmpty || named.contains(key)) continue;
    out.add(AskEntity(SlotKind.payee, 'n:$key', _titleCase(name)));
  }
  return out;
}

/// Sales in the base currency in [period]: their total and how many.
Future<AskLine> askSales(AppDatabase db, AskPeriod period) async {
  final s = db.sales;
  final total = s.totalMinor.sum();
  final count = s.id.count();
  final row =
      await (db.selectOnly(s)
            ..addColumns([total, count])
            ..where(
              _inPeriod(s.soldAt, period) &
                  s.currency.equals(BaseCurrency.code),
            ))
          .getSingle();
  return AskLine('Sales', row.read(total) ?? 0, count: row.read(count) ?? 0);
}

/// What was sold in the base currency in [period], by item name, the
/// biggest total first.
Future<List<AskLine>> askItemsSold(AppDatabase db, AskPeriod period) async {
  final l = db.saleLines;
  final s = db.sales;
  final total = l.totalMinor.sum();
  final count = l.id.count();
  final rows =
      await (db.selectOnly(l).join([innerJoin(s, s.id.equalsExp(l.saleId))])
            ..addColumns([l.name, total, count])
            ..where(
              _inPeriod(s.soldAt, period) &
                  s.currency.equals(BaseCurrency.code),
            )
            ..groupBy([l.name])
            ..orderBy([OrderingTerm.desc(total)]))
          .get();
  return [
    for (final r in rows)
      AskLine(r.read(l.name)!, r.read(total) ?? 0, count: r.read(count)),
  ];
}

Expression<bool> _inPeriod(GeneratedColumn<DateTime> at, AskPeriod period) =>
    at.isBiggerOrEqualValue(period.fromInstant) &
    at.isSmallerThanValue(period.toInstant);

String _titleCase(String name) => name
    .toLowerCase()
    .split(' ')
    .map((w) => w.isEmpty ? w : '${w[0].toUpperCase()}${w.substring(1)}')
    .join(' ');
