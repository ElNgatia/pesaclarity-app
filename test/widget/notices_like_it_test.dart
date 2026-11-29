import 'package:drift/drift.dart' show Value;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pesaclarity/src/core/time/clock.dart';
import 'package:pesaclarity/src/data/database/app_database.dart';
import 'package:pesaclarity/src/data/database/database_providers.dart';
import 'package:pesaclarity/src/data/repositories/review_inbox_repository.dart';
import 'package:pesaclarity/src/domain/accounts/mpesa_family.dart'
    show pochiAskReason;
import 'package:pesaclarity/src/domain/accounts/mpesa_lines.dart'
    show whichLineReason;
import 'package:pesaclarity/src/domain/reader/message_reading.dart';
import 'package:pesaclarity/src/domain/reader/rule_reader.dart';
import 'package:pesaclarity/src/features/review/application/review_draft.dart';
import 'package:pesaclarity/src/features/review/application/review_providers.dart';
import 'package:pesaclarity/src/routing/app_routes.dart';

import '../domain/fixtures.dart';
import '../features/balances/balances_harness.dart';
import '../helpers/test_app.dart';

// "It's not money" on a notice sets the others waiting in the same format
// aside, and later ones, kept where the person can add one that is money;
// a message about money is never taken for one.

/// A made-up offer, the same each time but for its short reference.
String _offer(int ref) =>
    'Dear Customer, enjoy double data this weekend. Dial *000# to buy a '
    'bundle. T&Cs apply. Ref $ref';

/// A payment in nearly the same words.
String _payment(int ref, String amount) =>
    'Dear Customer, enjoy double data this weekend. You have received '
    'Ksh$amount from AMANI WANJIRU 0700000000. Ref $ref';

const _outage =
    'Dear Customer, M-PESA services will be briefly unavailable tonight '
    'from 11 PM for planned maintenance.';

/// Made-up messages that show money in each way a bank or wallet prints
/// it, each with [n] where a later copy differs: none of them is a notice.
final _moneyForms = <String, String Function(int n)>{
  '/=': (n) => 'You have received 5,000/= from JOHN KAMAU on $n/11/26. Ref 12',
  'four digits': (n) =>
      'Your account has been credited with 50000 on $n/11. Ref 12',
  'KES:': (n) => 'Amount KES:500 received from JOHN KAMAU on $n/11. Ref 12',
  'after the number': (n) =>
      'You have received 500 KES from JOHN KAMAU on $n/11. Ref 12',
  'two spaces': (n) => 'KES  500 received from JOHN KAMAU on $n/11. Ref 12',
  'Kshs:': (n) => 'Kshs:1,500 deposited to your account on $n/11. Ref 12',
};

void main() {
  late AppDatabase db;
  late List<int> ids;

  Future<void> seed(List<String> bodies) async {
    ids = [
      for (final (i, body) in bodies.indexed)
        await db
            .into(db.reviewItems)
            .insert(
              ReviewItemsCompanion.insert(
                institutionId: 'mpesa',
                sender: 'MPESA',
                receivedAt: eat(2026, 11, 14, 8, i),
                messageHash: 'notice-$i',
                body: Value(body),
                reason: 'no rule matched',
              ),
            ),
    ];
  }

  List<String> bodies(List<ReviewItem> items) => [
    for (final item in items) item.body!,
  ];

  Future<List<String>> waiting(WidgetTester tester) async => bodies(
    (await tester.runAsync(() => DriftReviewInboxRepository(db).pending()))!,
  );

  Future<List<String>> setAside(WidgetTester tester) async => bodies(
    (await tester.runAsync(() => DriftReviewInboxRepository(db).setAside()))!,
  );

  Future<bool> arrives(
    ReviewInboxRepository inbox,
    String body,
    String hash, {
    String reason = 'no rule matched',
  }) => inbox.addIfNew(
    institutionId: 'mpesa',
    sender: 'MPESA',
    receivedAt: eat(2026, 11, 15, 9),
    messageHash: hash,
    body: body,
    reason: reason,
  );

  Future<void> notMoney(WidgetTester tester, int id) async {
    await pumpBalances(tester, db, AppRoutes.reviewMessage(id));
    await scrollTo(tester, find.byKey(const Key('review-dismiss')));
    await tester.tap(find.byKey(const Key('review-dismiss')));
    await settle(tester);
  }

  setUp(() => db = openTestDatabase());

  testAppWidgets('a notice sets the others in its format aside, and later '
      'ones, where they can be seen', (tester) async {
    await tester.runAsync(
      () => seed([
        for (var i = 0; i < 4; i++) _offer(100 + i),
        _payment(109, '500.00'),
        _outage,
      ]),
    );

    await notMoney(tester, ids.first);
    expect(
      find.text('Checked. Also set aside 3 more messages like it.'),
      findsOneWidget,
    );
    // The payment in nearly the same words, and another notice, still wait.
    expect(await waiting(tester), [_payment(109, '500.00'), _outage]);
    // The others are kept, newest first, with their text.
    expect(await setAside(tester), [_offer(103), _offer(102), _offer(101)]);

    // A later copy of the offer is kept set aside too, never dropped.
    final inbox = DriftReviewInboxRepository(db);
    expect(
      await tester.runAsync(() => arrives(inbox, _offer(201), 'later-offer')),
      isFalse,
    );
    await settle(tester);
    expect((await setAside(tester)).first, _offer(201));
    expect(await waiting(tester), [_payment(109, '500.00'), _outage]);

    // Messages to check shows them under their own heading.
    await pumpBalances(tester, db, AppRoutes.review);
    await scrollTo(tester, find.byKey(const Key('review-set-aside')));
    expect(find.text('Set aside as not money'), findsOneWidget);
    expect(find.textContaining('Ref 201'), findsOneWidget);
  });

  testAppWidgets('a message in a set-aside format still waits when it shows '
      'an amount', (tester) async {
    // The same words, differing only in their numbers: without the money
    // check the second would be set aside with the first.
    String credited(String amount, int ref) =>
        'Dear Customer, your account was credited with $amount from '
        'EXAMPLE EMPLOYER. Ref $ref';
    await tester.runAsync(() => seed([credited('500', 11)]));

    await notMoney(tester, ids.first);
    final inbox = DriftReviewInboxRepository(db);
    expect(
      await tester.runAsync(
        () => arrives(inbox, credited('50000', 12), 'later'),
      ),
      isTrue,
    );
    await settle(tester);
    expect(await waiting(tester), [credited('50000', 12)]);
    expect(await setAside(tester), isEmpty);
  });

  testAppWidgets('a message about money is cleared on its own', (tester) async {
    await tester.runAsync(
      () => seed([_payment(101, '250.00'), _payment(102, '250.00')]),
    );

    await notMoney(tester, ids.first);
    expect(find.text('Checked.'), findsOneWidget);
    expect(await waiting(tester), [_payment(102, '250.00')]);
  });

  group('money in any form is never set aside', () {
    for (final MapEntry(key: form, value: message) in _moneyForms.entries) {
      test(form, () async {
        final inbox = DriftReviewInboxRepository(db);
        await arrives(inbox, message(1), 'first');
        await inbox.setAsideNotice((await inbox.pending()).single);
        expect(await arrives(inbox, message(2), 'later'), isTrue);
        expect(bodies(await inbox.pending()), [message(2)]);
      });
    }

    test('a salary set aside one month still waits the next', () async {
      String salary(String month) =>
          'Dear Customer, your salary of 50,000/= from EXAMPLE EMPLOYER has '
          'been credited to A/C 0123***45 on 25/$month/2026. Ref 77$month';
      final inbox = DriftReviewInboxRepository(db);
      await arrives(inbox, salary('11'), 'nov');
      expect(await inbox.setAsideNotice((await inbox.pending()).single), 0);
      expect(await arrives(inbox, salary('12'), 'dec'), isTrue);
      expect(bodies(await inbox.pending()), [salary('12')]);
    });
  });

  test(
    'a payment waiting for its line or its Pochi is never set aside',
    () async {
      final inbox = DriftReviewInboxRepository(db);
      await arrives(inbox, _offer(1), 'offer');
      await inbox.setAsideNotice((await inbox.pending()).single);

      expect(
        await arrives(inbox, _offer(2), 'line', reason: whichLineReason),
        isTrue,
      );
      expect(
        await arrives(inbox, _offer(3), 'pochi', reason: pochiAskReason),
        isTrue,
      );
      expect(
        bodies(await inbox.pending()),
        unorderedEquals([_offer(2), _offer(3)]),
      );
      expect(await inbox.setAside(), isEmpty);
    },
  );

  test('adding one set aside as money brings the rest in its format '
      'back', () async {
    final container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        clockProvider.overrideWithValue(() => scenarioNow),
      ],
    );
    addTearDown(container.dispose);
    final inbox = container.read(reviewInboxRepositoryProvider);
    final review = container.read(reviewControllerProvider);
    await seed([for (var i = 0; i < 3; i++) _offer(100 + i), _outage]);
    final first = (await inbox.pending()).first;
    expect(await review.dismiss(first), 2);
    expect(bodies(await inbox.pending()), [_outage]);

    final copy = (await inbox.setAside()).first;
    final reading = const RuleMessageReader().read(copy.body!);
    final draft = ReviewDraft.fromReading(reading)
        .copyWith(kind: MessageKind.moneyIn, amountMinor: 50000);
    final done = await review.confirm(
      copy,
      draft,
      reading: reading,
      sameWay: false,
    );

    expect(done, (read: 0, back: 1));
    expect(await inbox.setAside(), isEmpty);
    expect(bodies(await inbox.pending()), [_offer(101), _outage]);
    // The format is forgotten: a later copy waits to be checked.
    expect(await arrives(inbox, _offer(300), 'later'), isTrue);
    expect((await db.select(db.transactions).get()).single.amountMinor, 50000);
  });
}
