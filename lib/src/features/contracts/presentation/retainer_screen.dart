import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/money/money.dart';
import '../../../core/money/money_format.dart';
import '../../../domain/hours/hours.dart';
import '../../../domain/time/calendar.dart';
import '../../../domain/time/date_formats.dart';
import '../../../routing/app_routes.dart';
import '../../../shared/adaptive/adaptive.dart';
import '../../../shared/widgets/figures.dart';
import '../../../shared/widgets/states.dart';
import '../../../theme/layout.dart';
import '../../../theme/pesa_colors.dart';
import '../application/contract_providers.dart';

/// `1st`, `2nd`, `23rd`, `11th`.
String ordinal(int n) {
  final teen = n % 100 >= 11 && n % 100 <= 13;
  final end = teen
      ? 'th'
      : switch (n % 10) {
          1 => 'st',
          2 => 'nd',
          3 => 'rd',
          _ => 'th',
        };
  return '$n$end';
}

/// A retainer's month at a glance: hours used of those covered, and any
/// over the cap.
class RetainerSummary extends StatelessWidget {
  const RetainerSummary(this.month, {this.onTap, super.key});

  final ContractMonth month;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = PesaColors.of(context);
    final c = month.contract;
    final bill = month.retainer;
    final rate = formatMoney(Money(c.rateMinor, currency: c.currency));
    final note = bill.overMinutes > 0
        ? '${hoursText(bill.overMinutes)} hours over the cap, billed at '
              '$rate an hour'
        : '${hoursText(bill.unusedMinutes)} hours left this month';
    final muted = theme.textTheme.bodyMedium!.copyWith(color: colors.textMuted);
    return Card(
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.all(Layout.cardPadding),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                '${clientShort(c.client)} · retainer · '
                '${monthName(month.month)}',
                style: muted,
              ),
              Text(
                '${hoursText(bill.usedMinutes)} of '
                '${hoursText(bill.allowanceMinutes)} hours',
                key: const Key('retainer-hours'),
                style: theme.textTheme.headlineMedium,
              ),
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: LinearProgressIndicator(
                  value: bill.allowanceMinutes == 0
                      ? 1
                      : (bill.usedMinutes / bill.allowanceMinutes)
                            .clamp(0, 1)
                            .toDouble(),
                  minHeight: 8,
                  borderRadius: BorderRadius.circular(4),
                ),
              ),
              Text(note, key: const Key('retainer-note'), style: muted),
            ],
          ),
        ),
      ),
    );
  }
}

/// A retainer's month: the fee, the hours it covers, the extra hours at
/// the contract's rate, the day it invoices, and its invoice to look over.
class RetainerScreen extends ConsumerWidget {
  const RetainerScreen({
    required this.contractId,
    required this.month,
    super.key,
  });

  final int contractId;
  final YearMonth month;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final loaded = ref.watch(
      contractMonthProvider((contract: contractId, month: month)),
    );
    final m = loaded.value;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          m == null
              ? 'Retainer'
              : '${clientShort(m.contract.client)} · '
                    'retainer',
        ),
      ),
      body: m == null
          ? loaded.hasError || loaded.hasValue
                ? ErrorView(
                    'This retainer could not load.',
                    onRetry: () => ref.invalidate(contractsProvider),
                  )
                : const LoadingView()
          : _body(context, m),
    );
  }

  Widget _body(BuildContext context, ContractMonth m) {
    final c = m.contract;
    final bill = m.retainer;
    String money(int minor) => formatMoney(Money(minor, currency: c.currency));
    String plain(int minor) =>
        formatMoney(Money(minor, currency: c.currency), withCurrency: false);
    return ListView(
      padding: const EdgeInsets.fromLTRB(
        Layout.gutter,
        8,
        Layout.gutter,
        Layout.screenBottom,
      ),
      children: [
        RetainerSummary(m),
        const SizedBox(height: 12),
        GroupedSection(
          children: [
            LabelValueRow(
              key: const Key('retainer-fee'),
              label: 'Monthly fee',
              value: money(bill.feeMinor),
            ),
            LabelValueRow(
              key: const Key('retainer-included'),
              label: 'Hours included',
              detail: bill.carriedMinutes > 0
                  ? '${hoursText(bill.carriedMinutes)} carried from '
                        '${monthName(m.month.previous)}'
                  : c.rollover.label,
              value: hoursText(bill.allowanceMinutes),
            ),
            if (bill.overMinutes > 0)
              LabelValueRow(
                key: const Key('retainer-extra'),
                label:
                    'Extra ${hoursText(bill.overMinutes)} h × '
                    '${plain(c.rateMinor)}',
                value: money(bill.overageMinor),
              ),
            LabelValueRow(
              key: const Key('retainer-day'),
              label: 'Invoices itself on',
              detail: 'A reminder that day. Nothing is sent by itself.',
              value: ordinal(c.invoiceDay),
            ),
          ],
        ),
        const SizedBox(height: 20),
        FilledButton(
          key: const Key('retainer-preview'),
          onPressed: m.retainerInvoiced
              ? null
              : () =>
                    context.push(AppRoutes.contractInvoice(c.id!, m.month.key)),
          child: Text(
            m.retainerInvoiced
                ? '${monthName(m.month)} is invoiced'
                : 'Preview ${monthName(m.month.next)} invoice',
          ),
        ),
        const SizedBox(height: 8),
        TextButton(
          key: const Key('retainer-edit'),
          onPressed: () => context.push(AppRoutes.contract(c.client)),
          child: const Text('Edit the contract'),
        ),
      ],
    );
  }
}
