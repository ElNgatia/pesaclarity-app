import 'package:flutter_test/flutter_test.dart';
import 'package:pesaclarity/src/domain/enums.dart';
import 'package:pesaclarity/src/domain/goals/net_worth.dart';
import 'package:pesaclarity/src/domain/ledger/balances.dart';

import '../../helpers/journal_reads.dart';
import '../fixtures.dart';

void main() {
  final mpesa = AccountOpening(
    id: 1,
    type: AccountType.mpesa,
    openingBalanceMinor: kes(10000),
    openingDate: eat(2026, 9, 1),
  );
  final mmf = AccountOpening(
    id: 2,
    type: AccountType.moneyMarket,
    openingBalanceMinor: kes(50000),
    openingDate: eat(2026, 9, 1),
  );
  final dollars = AccountOpening(
    id: 3,
    type: AccountType.bank,
    currency: 'USD',
    openingBalanceMinor: 100000,
    openingDate: eat(2026, 9, 1),
  );

  test('assets less debts, and the change since the month began', () {
    final entries = [
      inflow(at: eat(2026, 9, 25), amount: kes(80000)),
      // October: salary in, a debt repayment out.
      inflow(at: eat(2026, 10, 25), amount: kes(80000)),
      entry(at: eat(2026, 10, 26, 9), amount: kes(20000)),
    ];
    final worth = NetWorth.at(
      now: eat(2026, 10, 26),
      accounts: [mpesa, mmf, dollars],
      balances: journalOf([mpesa, mmf, dollars], entries),
      debtsOwedMinor: kes(100000),
      debtsRepaidThisMonthMinor: kes(20000),
      debtsTakenThisMonthMinor: 0,
      lentOutstandingMinor: kes(3000),
      lentOutstandingAtMonthStartMinor: kes(5000),
    );
    // 10,000 + 80,000 + 80,000 - 20,000 + 50,000 + 3,000 lent.
    expect(worth.assetsMinor, kes(203000));
    expect(worth.debtsMinor, kes(100000));
    expect(worth.valueMinor, kes(103000));
    // At 1 Oct: 140,000 in accounts + 5,000 lent - 120,000 owed.
    expect(worth.startOfMonthMinor, kes(25000));
    expect(worth.changeThisMonthMinor, kes(78000));
  });

  test('entries after now are left out', () {
    final worth = NetWorth.at(
      now: eat(2026, 10, 26),
      accounts: [mpesa],
      balances: journalOf(
        [mpesa],
        [inflow(at: eat(2026, 10, 27), amount: kes(1000))],
      ),
      debtsOwedMinor: 0,
      debtsRepaidThisMonthMinor: 0,
      debtsTakenThisMonthMinor: 0,
      lentOutstandingMinor: 0,
      lentOutstandingAtMonthStartMinor: 0,
    );
    expect(worth.valueMinor, kes(10000));
    expect(worth.changeThisMonthMinor, 0);
  });

  test('a loan taken this month is not a gain', () {
    final month = [
      // 10 November: a bank loan of KES 50,000 lands in M-Pesa.
      inflow(
        at: eat(2026, 11, 10),
        amount: kes(50000),
        payeeId: 9,
        categoryId: 30,
        categoryType: CategoryType.debt,
      ),
      // 15 November: KES 5,000 of it is paid back.
      entry(
        at: eat(2026, 11, 15),
        amount: kes(5000),
        kind: TransactionKind.loanRepayment,
        payeeId: 9,
        categoryId: 30,
        categoryType: CategoryType.debt,
      ),
    ];
    final worth = NetWorth.at(
      now: eat(2026, 11, 20),
      accounts: [mpesa],
      balances: journalOf([mpesa], month),
      // KES 45,000 is still owed on it.
      debtsOwedMinor: kes(45000),
      debtsRepaidThisMonthMinor: kes(5000),
      debtsTakenThisMonthMinor: borrowedInto([mpesa], month),
      lentOutstandingMinor: 0,
      lentOutstandingAtMonthStartMinor: 0,
    );
    // KES 55,000 in M-Pesa and KES 45,000 owed: KES 10,000, as on the 1st.
    expect(worth.assetsMinor, kes(55000));
    expect(worth.valueMinor, kes(10000));
    expect(worth.startOfMonthMinor, kes(10000));
    expect(worth.changeThisMonthMinor, 0);
  });

  test('borrowed money: loans that came in, not Fuliza, repayments or '
      'other money', () {
    final entries = [
      inflow(
        at: eat(2026, 11, 10),
        amount: kes(50000),
        categoryId: 30,
        categoryType: CategoryType.debt,
      ),
      // Fuliza owed comes off the M-Pesa balance instead.
      inflow(
        at: eat(2026, 11, 11),
        amount: kes(700),
        kind: TransactionKind.fulizaDraw,
      ),
      // A salary, and a loan repayment.
      inflow(
        at: eat(2026, 11, 12),
        amount: kes(80000),
        categoryType: CategoryType.income,
      ),
      entry(
        at: eat(2026, 11, 13),
        amount: kes(5000),
        categoryId: 30,
        categoryType: CategoryType.debt,
      ),
      // A loan before the account's opening balance, which holds it.
      inflow(
        at: eat(2026, 8, 20),
        amount: kes(9000),
        categoryId: 30,
        categoryType: CategoryType.debt,
      ),
      // A loan in dollars is not counted in shillings.
      inflow(
        at: eat(2026, 11, 14),
        amount: 20000,
        accountId: 3,
        currency: 'USD',
        categoryId: 30,
        categoryType: CategoryType.debt,
      ),
    ];
    expect(borrowedInto([mpesa, mmf, dollars], entries), kes(50000));
  });
}
