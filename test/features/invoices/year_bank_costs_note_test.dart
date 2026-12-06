// The year's loss to bank rates shows in Insights, not only on the
// payment screen. Synthetic figures only.
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pesaclarity/src/domain/documents/invoice_payment.dart';
import 'package:pesaclarity/src/features/invoices/application/invoice_payments.dart';
import 'package:pesaclarity/src/features/invoices/presentation/year_bank_costs_note.dart';
import 'package:pesaclarity/src/theme/app_theme.dart';

Future<void> _pump(WidgetTester tester, YearBankCosts year) =>
    tester.pumpWidget(
      ProviderScope(
        overrides: [yearBankCostsProvider.overrideWith((ref) async => year)],
        child: MaterialApp(
          theme: AppTheme.light,
          home: const Scaffold(
            body: SingleChildScrollView(child: YearBankCostsSection()),
          ),
        ),
      ),
    );

void main() {
  testWidgets('shows what bank rates cost this year, with the nudge when '
      'it is over 1% of foreign income', (tester) async {
    await _pump(
      tester,
      const YearBankCosts(lostToRateMinor: 412000, foreignMinor: 20000000),
    );
    await tester.pump();
    expect(find.byKey(const Key('insights-bank-rates')), findsOneWidget);
    expect(find.textContaining('4,120'), findsOneWidget);
    expect(
      find.textContaining("account in your clients' currency"),
      findsOneWidget,
    );
  });

  testWidgets('stays out of the way when nothing was lost', (tester) async {
    await _pump(
      tester,
      const YearBankCosts(lostToRateMinor: 0, foreignMinor: 0),
    );
    await tester.pump();
    expect(find.byKey(const Key('insights-bank-rates')), findsNothing);
  });
}
