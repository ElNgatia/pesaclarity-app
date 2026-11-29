import 'package:flutter_test/flutter_test.dart';
import 'package:pesaclarity/src/domain/enums.dart';
import 'package:pesaclarity/src/domain/ledger/row_origin.dart';

void main() {
  RowOrigin of({
    TransactionSource source = TransactionSource.manual,
    TransactionKind? kind,
    AccountType account = AccountType.cash,
    bool savingsApp = false,
    bool savingsEntry = false,
    String? linkId,
    String? linkedSpaceId,
    bool business = false,
    bool quietSide = false,
    bool kept = false,
  }) => rowOrigin(
    RowFacts(
      source: source,
      kind: kind,
      accountType: account,
      onSavingsApp: savingsApp,
      savingsEntry: savingsEntry,
      linkId: linkId,
      linkedSpaceId: linkedSpaceId,
      businessRecord: business,
      quietSide: quietSide,
    ).withKeptToOthers(kept),
  );

  test('typed in by hand, read from a message, or from a statement', () {
    expect(of(), RowOrigin.byHand);
    expect(of(kind: TransactionKind.fulizaRepayment), RowOrigin.byHand);
    expect(of(source: TransactionSource.sms), RowOrigin.message);
    expect(of(source: TransactionSource.statement), RowOrigin.statement);
    expect(RowOrigin.byHand.isByHand, isTrue);
    expect(RowOrigin.message.isRead && RowOrigin.statement.isRead, isTrue);
    expect(
      RowOrigin.correction.isRead || RowOrigin.correction.isByHand,
      isFalse,
    );
  });

  test('what the app writes itself is never by hand', () {
    expect(of(kind: TransactionKind.correction), RowOrigin.correction);
    expect(of(linkId: 'switch:a:1:k'), RowOrigin.betweenSpaces);
    expect(of(linkedSpaceId: 'stall'), RowOrigin.betweenSpaces);
    for (final type in [
      AccountType.heldForSpace,
      AccountType.ownersAccount,
      AccountType.paidBySpace,
    ]) {
      expect(of(account: type), RowOrigin.betweenSpaces);
    }
    expect(of(account: AccountType.sacco), RowOrigin.savings);
    expect(of(savingsApp: true), RowOrigin.savings);
    expect(of(savingsEntry: true), RowOrigin.savings);
    expect(of(business: true), RowOrigin.business);
    expect(of(kind: TransactionKind.withdrawal), RowOrigin.agentCash);
    expect(of(kind: TransactionKind.deposit), RowOrigin.agentCash);
    expect(of(quietSide: true), RowOrigin.quietSide);
  });

  test('a message keeps its own kind; only the cash side is the agent '
      "side, and the app's rules win over the source", () {
    expect(
      of(source: TransactionSource.sms, kind: TransactionKind.withdrawal),
      RowOrigin.message,
    );
    expect(
      of(source: TransactionSource.sms, linkId: 'switch:a:1:k'),
      RowOrigin.betweenSpaces,
    );
    expect(
      of(source: TransactionSource.sms, business: true),
      RowOrigin.business,
    );
    expect(
      of(source: TransactionSource.sms, account: AccountType.sacco),
      RowOrigin.savings,
    );
  });

  test("a shared space's rule keeps someone else's row from this member", () {
    expect(of(kept: true), RowOrigin.someoneElses);
    expect(
      of(source: TransactionSource.sms, kept: true),
      RowOrigin.someoneElses,
    );
    // A correction stays a correction for everyone.
    expect(
      of(kind: TransactionKind.correction, kept: true),
      RowOrigin.correction,
    );
  });
}
