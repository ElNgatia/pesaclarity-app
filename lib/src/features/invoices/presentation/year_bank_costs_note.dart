import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/money/money.dart';
import '../../../core/money/money_format.dart';
import '../../../domain/documents/invoice_payment.dart';
import '../../../shared/widgets/marks.dart';
import '../../../shared/widgets/sections.dart';
import '../../../theme/layout.dart';
import '../application/invoice_payments.dart';

/// "This year: KES 4,120 lost to bank rates and KES 650 to fees.", with a nudge toward an
/// account in the clients' currency when the rates cost more than 1% of
/// foreign income ([YearBankCosts.meaningful]). [currency] names that
/// currency when it is known.
class YearBankCostsNote extends StatelessWidget {
  const YearBankCostsNote(this.year, {this.currency, super.key});

  final YearBankCosts year;
  final String? currency;

  @override
  Widget build(BuildContext context) {
    String whole(int minor) => formatMoney(
      Money(
        roundToWhole(minor, BaseCurrency.code),
        currency: BaseCurrency.code,
      ),
    );
    return Notice(
      key: const Key('payment-year'),
      lead: 'This year',
      [
        '${whole(year.lostToRateMinor)} lost to bank rates'
            '${year.lostToFeesMinor > 0 ? ' and ${whole(year.lostToFeesMinor)} to fees' : ''}.',
        if (year.meaningful)
          '${currency == null ? "An account in your clients' currency" : 'A $currency account'} '
              'lets you change money when the rate suits you.',
      ].join(' '),
    );
  }
}

/// Insights: what this year's foreign payments lost to bank rates, once
/// any did.
class YearBankCostsSection extends ConsumerWidget {
  const YearBankCostsSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final year = ref.watch(yearBankCostsProvider).value;
    if (year == null || year.lostToRateMinor <= 0) {
      return const SizedBox.shrink();
    }
    return Column(
      key: const Key('insights-bank-rates'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SectionTitle('Bank rates'),
        YearBankCostsNote(year),
        const SizedBox(height: Layout.cardGap),
      ],
    );
  }
}
