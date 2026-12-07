// Safe to spend with a bank whose balance nobody knows. Synthetic numbers
// shaped like an owner's report: M-Pesa about 300, the bank about 10,000
// in real life, cash 0, and Home showed safe to spend at -84.60.
import 'package:flutter_test/flutter_test.dart';
import 'package:pesaclarity/src/domain/budget/until_next_money.dart';
import 'package:pesaclarity/src/domain/enums.dart';
import 'package:pesaclarity/src/domain/ledger/balances.dart';
import 'package:pesaclarity/src/domain/ledger/ledger_entry.dart';
import 'package:pesaclarity/src/domain/ledger/on_hand.dart';
import 'package:pesaclarity/src/domain/time/calendar.dart';

import '../../helpers/journal_reads.dart';
import '../fixtures.dart';

const mpesa = 1;
const bank = 2;
const cash = 3;
const savings = 4;

final opened = eat(2026, 11, 1, 0);
final today = CalendarDate(2026, 11, 20);

AccountOpening account(
  int id,
  AccountType type, {
  int opening = 0,
  BalanceSource? source,
}) => AccountOpening(
  id: id,
  type: type,
  openingBalanceMinor: opening,
  openingDate: opened,
  openingSource: source,
);

final accounts = [
  account(mpesa, AccountType.mpesa),
  // A bank whose messages carry no balance, and nobody set one.
  account(bank, AccountType.bank, source: BalanceSource.unknown),
  account(cash, AccountType.cash),
  account(savings, AccountType.moneyMarket, opening: 11484),
];

var _id = 0;
LedgerEntry entry(
  int accountId,
  DateTime at,
  int amount,
  TransactionDirection direction, {
  int? balanceAfter,
  TransactionKind kind = TransactionKind.sent,
}) => LedgerEntry(
  id: ++_id,
  accountId: accountId,
  occurredAt: at,
  amountMinor: amount,
  direction: direction,
  kind: kind,
  balanceAfterMinor: balanceAfter,
);

/// M-Pesa's messages print its balance: 300 now. The bank's card payments
/// were read (384.60 out) but the salary it holds came before the app
/// started, so its entries add up to 384.60 below zero from an opening of 0.
List<LedgerEntry> scenario() => [
  entry(
    mpesa,
    eat(2026, 11, 3, 9),
    kes(500),
    TransactionDirection.inflow,
    kind: TransactionKind.received,
    balanceAfter: kes(500),
  ),
  entry(
    mpesa,
    eat(2026, 11, 10, 9),
    kes(200),
    TransactionDirection.outflow,
    balanceAfter: kes(300),
  ),
  entry(bank, eat(2026, 11, 5), 20000, TransactionDirection.outflow),
  entry(bank, eat(2026, 11, 12), 18460, TransactionDirection.outflow),
];

UntilNextMoney plan(OnHand onHand) => UntilNextMoney.calculate(
  today: today,
  basis: NextMoneyBasis.rolling,
  onHandAtStartMinor: onHand.totalMinor,
  billsMinor: 0,
  spentTodayMinor: 0,
  paceMinor: kes(100),
  usualTodayMinor: kes(100),
  historyDays: 19,
  balanceUnknown: !onHand.known,
);

void main() {
  test('a bank opened at 0 by the person is known, not unknown', () {
    final set = account(bank, AccountType.bank, source: BalanceSource.userSet);
    final onHand = OnHand.at(
      [set],
      const [],
      balances: journalOf([set], const []),
      today: today,
      rainyDayMinor: 0,
    );
    expect(onHand.known, isTrue);
    expect(onHand.totalMinor, 0);
  });

  test('a bank with no known balance reads below zero from its entries', () {
    final journal = journalOf(accounts, scenario());
    expect(
      journal.heldAt(accounts[1], at: today.startInstant),
      -38460,
      reason: 'the wrong figure the fix must not count',
    );
  });

  test('On hand does not count an unknown bank balance as 0 or below', () {
    final onHand = OnHand.at(
      accounts,
      scenario(),
      balances: journalOf(accounts, scenario()),
      today: today,
      rainyDayMinor: 0,
    );
    // Before: M-Pesa 300 + bank -384.60 + cash 0 = -84.60 on hand.
    expect(onHand.known, isFalse);
    expect(onHand.unknownAccountIds, {bank});
    expect(onHand.byAccount, {mpesa: kes(300), cash: 0});
  });

  test('safe to spend is unknown, not -84.60 below zero', () {
    final onHand = OnHand.at(
      accounts,
      scenario(),
      balances: journalOf(accounts, scenario()),
      today: today,
      rainyDayMinor: 0,
    );
    final safe = plan(onHand);
    expect(safe.balanceUnknown, isTrue);
    expect(safe.belowZero, isFalse);
    expect(safe.dailyMinor, 0);
  });

  test('once the bank balance is set, it counts', () {
    final entries = [
      ...scenario(),
      LedgerEntry(
        id: 99,
        accountId: bank,
        occurredAt: eat(2026, 11, 19, 8),
        amountMinor: kes(10000) + 38460,
        direction: TransactionDirection.inflow,
        kind: TransactionKind.correction,
        balanceAfterMinor: kes(10000),
      ),
    ];
    final onHand = OnHand.at(
      accounts,
      entries,
      balances: journalOf(accounts, entries),
      today: today,
      rainyDayMinor: 0,
    );
    expect(onHand.known, isTrue);
    expect(onHand.totalMinor, kes(10300));
    final safe = plan(onHand);
    expect(safe.belowZero, isFalse);
    expect(safe.dailyMinor, greaterThan(0));
  });
}
