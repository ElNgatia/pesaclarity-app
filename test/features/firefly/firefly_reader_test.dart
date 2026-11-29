import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pesaclarity/src/core/money/exchange_rates.dart';
import 'package:pesaclarity/src/data/database/app_database.dart';
import 'package:pesaclarity/src/data/repositories/rate_history_repository.dart';
import 'package:pesaclarity/src/domain/firefly/firefly_mapping.dart';
import 'package:pesaclarity/src/domain/spaces/space.dart';
import 'package:pesaclarity/src/domain/time/calendar.dart';
import 'package:pesaclarity/src/features/firefly/data/firefly_space_reader.dart';

import 'firefly_month.dart';

/// Every own account's opening plus what the parts move must end where the
/// journal does: then Firefly III ends where Pesa Clarity does.
Map<String, (int, int)> _mismatches(FireflySpaceSnapshot s) {
  final moved = fireflyDeltas([for (final p in s.parts.values) ...p]);
  final keys = {...s.openings.keys, ...moved.keys, ...s.balances.keys};
  return {
    for (final key in keys)
      if ((s.openings[key] ?? 0) + (moved[key] ?? 0) != (s.balances[key] ?? 0))
        key: ((s.openings[key] ?? 0) + (moved[key] ?? 0), s.balances[key] ?? 0),
  };
}

void main() {
  late FireflyMonth month;

  setUp(() async {
    month = await FireflyMonth.create();
    await month.firstHalf();
    await month.startSending();
    await month.secondHalf();
  });

  tearDown(() => month.close());

  Future<FireflySpaceSnapshot> read({bool business = false}) =>
      readFireflySpace(
        business ? month.businessDb : month.personalDb,
        space: business ? month.business : month.personal,
        from: fireflyFrom,
      );

  test('the parts and openings end at the journal balances', () async {
    final home = await read();
    expect(_mismatches(home), isEmpty);
    expect(_mismatches(await read(business: true)), isEmpty);

    // M-Pesa opens with what it held on 1 January: 4,000 less the 1,000
    // spent in December.
    expect(home.openings['money:${month.mpesa}'], 300000);
    // Nothing before Send from is sent.
    final ids = home.parts.keys.toSet();
    expect(ids, hasLength(greaterThan(5)));
  });

  test('after an edit, a delete and a move it still adds up', () async {
    await month.changes();
    final home = await read();
    final shop = await read(business: true);
    expect(_mismatches(home), isEmpty);
    expect(_mismatches(shop), isEmpty);

    // The sale switched to the business (decision 0027) leaves a balance
    // record on Personal's M-Pesa: sent once, from Held for the business
    // into M-Pesa, never as income. The business sends the sale, on the
    // owner's account there.
    expect(home.parts.containsKey(month.sale), isFalse);
    final [record] = [
      for (final MapEntry(:key, :value) in home.parts.entries)
        if (key < 0) ...value,
    ];
    expect(record.type, FireflyPartType.deposit);
    expect(record.amountMinor, 65000);
    expect(record.source.kind, FireflyAccountKind.liability);
    expect(record.source.liabilityType, 'debt');
    expect(record.destination.key, 'money:${month.mpesa}');
    final held = home.balances[record.source.key];
    expect(held, 65000, reason: 'Personal holds the sale for the business');

    final switched = [for (final p in shop.parts.values) ...p].where(
      (p) => p.destination.bookKey?.startsWith('ownersAccount:') ?? false,
    );
    expect(switched.single.type, FireflyPartType.deposit);
    expect(switched.single.amountMinor, 65000);
    expect(shop.balances[switched.single.destination.key], 65000);
  });

  test('fees, Fuliza and transfers become the expected parts', () async {
    final home = await read();
    final all = [for (final p in home.parts.values) ...p];
    // The paired own transfer is one transfer, from KCB to M-Pesa, plus its
    // fee as its own withdrawal to Fees.
    final transfer = all.firstWhere(
      (p) =>
          p.type == FireflyPartType.transfer &&
          p.source.key == 'money:${month.kcb}' &&
          p.destination.key == 'money:${month.mpesa}',
    );
    expect(transfer.amountMinor, 1000000);
    expect(
      all.where(
        (p) =>
            p.suffix == 'fee' &&
            p.destination.name == fireflyFees &&
            p.amountMinor == 5000,
      ),
      hasLength(1),
    );
    // Shillings to dollars: one transfer with the dollars as its foreign
    // amount.
    final fx = all.firstWhere((p) => p.foreignCurrency == 'USD');
    expect(fx.amountMinor, 1305000);
    expect(fx.foreignAmountMinor, 10000);
    // The Fuliza draw comes from the Fuliza liability; its fee adds to
    // what is owed.
    final draw = all.firstWhere(
      (p) => p.source.key == 'fuliza:${month.mpesa}' && p.suffix.isEmpty,
    );
    expect(draw.type, FireflyPartType.deposit);
    expect(draw.amountMinor, 80000);
    // Money in from someone not named yet.
    final unnamed = all.firstWhere(
      (p) => p.source.name == notNamedYet && p.amountMinor == 70000,
    );
    expect(unnamed.tags, contains(fireflyToNameTag));
    expect(unnamed.tags, containsAll([fireflyTag, month.personal.name]));
  });

  test('a card payment in dollars on a shilling account ends at the '
      "journal's balance", () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    await DriftRateHistoryRepository(db).keep(
      CalendarDate(2026, 1, 10),
      ExchangeRates(
        base: 'KES',
        rates: const {'KES': 1, 'USD': 1 / 130},
        fetchedAt: eat(2026, 1, 10, 7),
      ),
    );
    final kcb = await db
        .into(db.accounts)
        .insert(
          AccountsCompanion.insert(
            name: 'KCB',
            type: AccountType.bank,
            openingDate: eat(2026, 1, 1, 0),
            openingBalanceMinor: const Value(2000000),
          ),
        );
    var n = 0;
    TransactionsCompanion tx(
      DateTime at,
      int amount,
      String currency,
      int? balance,
    ) => TransactionsCompanion.insert(
      accountId: kcb,
      occurredAt: at,
      amountMinor: amount,
      currency: Value(currency),
      direction: TransactionDirection.outflow,
      kind: const Value(TransactionKind.bank),
      source: TransactionSource.sms,
      dedupeKey: Value('k${n++}'),
      balanceAfterMinor: Value(balance),
    );
    await db.batch(
      (b) => b.insertAll(db.transactions, [
        tx(eat(2026, 1, 9), 50000, 'KES', 1950000),
        // USD 10.00, KES 1,300 at the day's rate.
        tx(eat(2026, 1, 10), 1000, 'USD', null),
        tx(eat(2026, 1, 11), 20000, 'KES', 1800000),
      ]),
    );
    final snapshot = await readFireflySpace(
      db,
      space: const Space(id: 'cards', name: 'Cards', kind: SpaceKind.household),
      from: fireflyFrom,
    );
    expect(_mismatches(snapshot), isEmpty);
    expect(snapshot.balances['money:$kcb'], 1800000);
  });
}
