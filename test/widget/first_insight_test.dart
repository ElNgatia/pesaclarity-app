import 'package:flutter_test/flutter_test.dart';
import 'package:pesaclarity/src/core/time/clock.dart';
import 'package:pesaclarity/src/features/sms/data/sms_source.dart';

import '../helpers/fake_sms_source.dart';
import '../helpers/sms_samples.dart';
import '../helpers/test_app.dart';

const _home = 'Safe to spend today';

void main() {
  Future<void> scan(WidgetTester tester, FakeSmsSource sms) async {
    await pumpApp(
      tester,
      db: openTestDatabase(),
      sms: sms,
      // Monday 26 October 2026, 18:00 EAT, the day the sample messages came.
      overrides: [
        clockProvider.overrideWithValue(() => DateTime.utc(2026, 10, 26, 15)),
      ],
    );
    await getStarted(tester);
    await tapText(tester, 'M-Pesa');
    await tapText(tester, 'Scan my messages');
    await tapText(tester, 'Allow access to messages');
  }

  testAppWidgets('after a scan that finds transactions, shows the first '
      'insight before Home', (tester) async {
    final sms = FakeSmsSource(
      inbox: [mpesaSent(), mpesaTill()],
      current: SmsAccess.granted,
    );
    addTearDown(sms.close);
    await scan(tester, sms);
    expect(find.text('Found 2 transactions'), findsOneWidget);

    await tapText(tester, 'Continue');
    expect(find.text('Everything so far'), findsOneWidget);
    expect(find.text('From the 2 transactions found.'), findsOneWidget);
    expect(find.text('Money in'), findsOneWidget);
    // 1,500 sent and 350 paid, plus the 15 transaction cost.
    expect(find.text('1,865'), findsOneWidget);
    expect(find.text('Leakages'), findsOneWidget);
    expect(find.text('15'), findsOneWidget);
    // No Fuliza message among them: Fuliza is not named (its fees would
    // be in Leakages).
    expect(find.textContaining('Fuliza'), findsNothing);
    await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
    await expectLater(tester, meetsGuideline(textContrastGuideline));

    await tester.scrollUntilVisible(find.text('Go to Home'), 200);
    await tapText(tester, 'Go to Home');
    expect(find.text(_home), findsOneWidget);
  });

  testAppWidgets('the first insight counts what the scan found: not the '
      'cash side of a withdrawal', (tester) async {
    final sms = FakeSmsSource(
      inbox: [
        mpesaTill(),
        mpesaSms(
          'TJQ0000001 Confirmed.on 26/10/26 at 11:00 AMWithdraw Ksh2,000.00 '
          'from 123456 - EXAMPLE AGENT SHOP NAIROBI New M-PESA balance is '
          'Ksh5,000.00. Transaction cost, Ksh29.00.',
          DateTime.utc(2026, 10, 26, 8, 0, 5),
        ),
      ],
      current: SmsAccess.granted,
    );
    addTearDown(sms.close);
    await scan(tester, sms);
    expect(find.text('Found 2 transactions'), findsOneWidget);

    await tapText(tester, 'Continue');
    expect(find.text('From the 2 transactions found.'), findsOneWidget);
  });

  testAppWidgets('a scan that finds nothing goes straight to Home', (
    tester,
  ) async {
    final sms = FakeSmsSource(current: SmsAccess.granted);
    addTearDown(sms.close);
    await scan(tester, sms);
    expect(find.text('No transactions found yet'), findsOneWidget);

    await tapText(tester, 'Continue');
    expect(find.text(_home), findsOneWidget);
    expect(find.text('Everything so far'), findsNothing);
  });
}
