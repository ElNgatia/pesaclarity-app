// Split payments end to end on a real database: saving and undoing a
// split, every total by category reading the parts, remembered splits on
// new payments, bills with parts and the export. Made-up names and amounts.
import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pesaclarity/src/data/database/app_database.dart';
import 'package:pesaclarity/src/data/repositories/export_repository.dart';
import 'package:pesaclarity/src/data/repositories/payees_repository.dart';
import 'package:pesaclarity/src/data/repositories/plan_repository.dart';
import 'package:pesaclarity/src/data/repositories/split_repository.dart';
import 'package:pesaclarity/src/data/repositories/transactions_repository.dart';
import 'package:pesaclarity/src/domain/export/export_tables.dart';
import 'package:pesaclarity/src/domain/insights/spending_charts.dart';
import 'package:pesaclarity/src/domain/ledger/fuliza.dart';
import 'package:pesaclarity/src/domain/ledger/ledger_entry.dart';
import 'package:pesaclarity/src/domain/payees/payee_identifier.dart';
import 'package:pesaclarity/src/domain/plan/month_plan.dart';
import 'package:pesaclarity/src/domain/plan/plan_inputs.dart';
import 'package:pesaclarity/src/domain/split/split_payment.dart';
import 'package:pesaclarity/src/domain/time/calendar.dart';

void main() {
  late AppDatabase db;
  late DriftTransactionsRepository transactions;
  late SplitRepository splits;
  late int account;
  late int housing;
  late int utilities;
  final landlord = PayeeIdentifier.till('Sample Apartments')!;
  final month = YearMonth(2026, 12);

  Future<int> category(String key) async => (await (db.select(
    db.categories,
  )..where((c) => c.key.equals(key))).getSingle()).id;

  TransactionsCompanion payment(int day, int amount, {int monthOf = 12}) =>
      TransactionsCompanion.insert(
        accountId: account,
        occurredAt: DateTime.utc(2026, monthOf, day, 9),
        amountMinor: amount,
        direction: TransactionDirection.outflow,
        kind: const Value(TransactionKind.paybill),
        feeMinor: const Value(5000),
        source: TransactionSource.sms,
        counterpartyKind: Value(landlord.kind),
        counterpartyValue: Value(landlord.value),
        messageHash: Value('hash-$monthOf-$day-$amount'),
      );

  List<TransactionPart> rentAndWater(int water) => [
    TransactionPart(amountMinor: 2500000, categoryId: housing, note: 'Rent'),
    TransactionPart(amountMinor: water, categoryId: utilities, note: 'Water'),
  ];

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    transactions = DriftTransactionsRepository(db);
    splits = SplitRepository(db);
    account = await db
        .into(db.accounts)
        .insert(
          AccountsCompanion.insert(
            name: 'M-Pesa',
            type: AccountType.mpesa,
            openingDate: DateTime.utc(2026),
          ),
        );
    housing = await category('rent');
    utilities = await category('utilities');
  });

  tearDown(() => db.close());

  Future<int> namedLandlord() async {
    await DriftPayeesRepository(db).name(
      landlord,
      displayName: 'Sample Apartments',
      defaultCategoryId: housing,
    );
    return (await db.select(db.payees).getSingle()).id;
  }

  Map<int?, int> spendingByCategory(List<LedgerEntry> entries) {
    final fuliza = FulizaLedger.of(entries);
    final out = <int?, int>{};
    for (final e in entries) {
      for (final (key, amount) in spendingPartsOf(e, fuliza)) {
        final id = switch (key) {
          CategorySlice(:final categoryId) => categoryId,
          _ => -1,
        };
        out[id] = (out[id] ?? 0) + amount;
      }
    }
    return out;
  }

  test('saves and undoes a split; totals by category follow it', () async {
    final id = await transactions.add(payment(1, 2640000));
    await db.customStatement(
      'UPDATE transactions SET category_override_id = $housing',
    );
    await splits.saveSplit(id, rentAndWater(140000));

    final read = await transactions.categoryEntries(
      from: month.startInstant,
      to: month.endInstant,
    );
    expect(read.map((e) => (e.categoryId, e.amountMinor)), [
      (housing, 2500000),
      (utilities, 140000),
    ]);
    // Insights by category: each part in its own, the fee once.
    final spent = spendingByCategory(read);
    expect(spent[housing], 2500000);
    expect(spent[utilities], 140000);
    expect(spent[-1], 5000);
    // Activity and balances still read one payment.
    expect(
      await transactions.ledgerEntries(
        from: month.startInstant,
        to: month.endInstant,
      ),
      hasLength(1),
    );

    await splits.undoSplit(id);
    final whole = await transactions.categoryEntries(
      from: month.startInstant,
      to: month.endInstant,
    );
    expect(whole.single.categoryId, housing);
    expect(whole.single.amountMinor, 2640000);
  });

  test('refuses a split that does not add up', () async {
    final id = await transactions.add(payment(1, 2640000));
    expect(
      () => splits.saveSplit(id, rentAndWater(100000)),
      throwsArgumentError,
    );
    expect(await splits.partsOf(), isEmpty);
  });

  test('Plan: a bill with parts is paid by one split payment', () async {
    final house = await db
        .into(db.recurring)
        .insert(
          RecurringCompanion.insert(
            name: 'House',
            amountMinor: 2640000,
            frequency: RecurrenceFrequency.monthly,
            startDate: DateTime.utc(2026, 1, 1, 6),
          ),
        );
    // Water came to 1,200, 1,400 and 1,600 over the last 3 months.
    for (final (m, water) in [(9, 120000), (10, 140000), (11, 160000)]) {
      final id = await transactions.add(
        payment(1, 2500000 + water, monthOf: m),
      );
      await splits.saveSplit(id, rentAndWater(water));
    }
    await splits.saveBillParts(house, [
      BillPart(name: 'Rent', categoryId: housing, amountMinor: 2500000),
      BillPart(
        name: 'Water',
        categoryId: utilities,
        amountMinor: 100000,
        isAbout: true,
      ),
    ]);
    final plan = await DriftPlanRepository(db).monthPlan(month);
    expect(plan.lines.map((l) => (l.billName, l.name, l.amountMinor)), [
      ('House', 'Rent', 2500000),
      ('House', 'Water', 140000),
    ]);

    final id = await transactions.add(payment(1, 2640000));
    await splits.saveSplit(id, rentAndWater(140000));
    final review = MonthReview.of(
      plan,
      await transactions.categoryEntries(
        from: month.startInstant,
        to: month.endInstant,
      ),
    );
    final byCategory = {for (final c in review.categories) c.categoryId: c};
    expect(byCategory[housing]!.actualMinor, 2500000);
    expect(byCategory[utilities]!.actualMinor, 140000);
    expect(byCategory[housing]!.status, PlanStatus.done);
    expect(byCategory[utilities]!.status, PlanStatus.done);
  });

  test('a remembered split splits the next payment by itself', () async {
    final payee = await namedLandlord();
    await splits.remember(payee, SplitRule.suggestedFrom(rentAndWater(140000)));
    await transactions.addNew([payment(1, 2650000)]);
    final read = await transactions.categoryEntries(
      from: month.startInstant,
      to: month.endInstant,
    );
    expect(read.map((e) => (e.categoryId, e.amountMinor)), [
      (housing, 2500000),
      (utilities, 150000),
    ]);
  });

  test('one that looks off is left whole and asked about', () async {
    final payee = await namedLandlord();
    await splits.remember(payee, SplitRule.suggestedFrom(rentAndWater(140000)));
    await transactions.addNew([payment(1, 2000000)]);
    expect(await splits.partsOf(), isEmpty);
    final asks = await splits.watchAsks().first;
    expect(asks.single.payeeId, payee);

    await splits.dismissAsk(asks.single.transactionId);
    expect(await splits.watchAsks().first, isEmpty);
  });

  test('without asking, an unusual total still splits', () async {
    final payee = await namedLandlord();
    await splits.remember(
      payee,
      SplitRule(
        parts: SplitRule.suggestedFrom(rentAndWater(140000)).parts,
        askIfOff: false,
      ),
    );
    await transactions.addNew([payment(1, 2700000)]);
    expect((await splits.partsOf()).values.single, hasLength(2));
  });

  test('the export keeps its columns and adds the parts last', () async {
    final id = await transactions.add(payment(1, 2640000));
    await splits.saveSplit(id, rentAndWater(140000));
    final table = transactionsTable(
      await DriftExportRepository(db).transactions(),
    );
    expect(table.columns.last, 'Parts');
    expect(table.columns.indexOf('Source'), table.columns.length - 2);
    expect(table.rows.single.last, contains('Water: '));
    expect(table.rows.single.last, contains('1,400'));
  });
}
