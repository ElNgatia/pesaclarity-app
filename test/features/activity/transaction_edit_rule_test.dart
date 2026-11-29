import 'package:flutter_test/flutter_test.dart';
import 'package:pesaclarity/src/data/database/app_database.dart';
import 'package:pesaclarity/src/domain/sharing/share_model.dart';
import 'package:pesaclarity/src/domain/sharing/share_rules.dart';
import 'package:pesaclarity/src/domain/spaces/space.dart';
import 'package:pesaclarity/src/features/activity/application/transaction_edit.dart';
import 'package:pesaclarity/src/features/sharing/application/share_providers.dart';

// Made-up members of a made-up Household.

void main() {
  TransactionRecord row({String? addedBy, String? recordedBy}) =>
      TransactionRecord(
        id: 1,
        accountId: 1,
        occurredAt: DateTime.utc(2026, 11, 19),
        amountMinor: 50000,
        direction: TransactionDirection.outflow,
        feeMinor: 0,
        currency: 'KES',
        source: TransactionSource.manual,
        addedBy: addedBy,
        recordedBy: recordedBy,
        hiddenFromTotals: false,
      );

  ShareOverview household(ShareRole myRole) => ShareOverview(
    shared: true,
    kind: SpaceKind.household,
    myId: 'me',
    members: [
      ShareMember(id: 'me', name: 'Jane', role: myRole),
      const ShareMember(id: 'brian', name: 'Brian', role: ShareRole.member),
    ],
  );

  SharePolicy others(ChangeLevel level) => SharePolicy(SpaceKind.household, {
    RuleArea.plan: ChangeLevel.anyone,
    RuleArea.accounts: ChangeLevel.anyone,
    RuleArea.others: level,
  });

  test('outside a shared space, nothing is kept from anyone', () {
    expect(
      keptFromMe(
        row(addedBy: 'brian'),
        const ShareOverview(shared: false, kind: SpaceKind.personal),
        SharePolicy.defaults(SpaceKind.personal),
      ),
      isFalse,
    );
  });

  test('my own rows, and what I typed in for someone, are mine to change', () {
    final me = household(ShareRole.member);
    final strict = others(ChangeLevel.restricted);
    expect(keptFromMe(row(addedBy: 'me'), me, strict), isFalse);
    expect(keptFromMe(row(), me, strict), isFalse);
    expect(
      keptFromMe(row(addedBy: 'brian', recordedBy: 'me'), me, strict),
      isFalse,
    );
  });

  test("someone else's rows follow the space's rule", () {
    final theirs = row(addedBy: 'brian');
    final member = household(ShareRole.member);
    expect(keptFromMe(theirs, member, others(ChangeLevel.anyone)), isFalse);
    // A change that needs approval waits for it, as every edit does.
    expect(keptFromMe(theirs, member, others(ChangeLevel.approval)), isFalse);
    expect(keptFromMe(theirs, member, others(ChangeLevel.restricted)), isTrue);
    expect(
      keptFromMe(
        theirs,
        household(ShareRole.owner),
        others(ChangeLevel.restricted),
      ),
      isFalse,
    );
    expect(
      keptFromMe(
        theirs,
        household(ShareRole.viewer),
        others(ChangeLevel.anyone),
      ),
      isTrue,
    );
  });
}
