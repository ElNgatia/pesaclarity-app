import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/money/money.dart';
import '../../../core/money/money_format.dart';
import '../../../core/time/clock.dart';
import '../../../domain/accounts/account_info.dart';
import '../../../domain/hours/contract.dart';
import '../../../domain/hours/hours.dart';
import '../../../domain/tax/tax_pack.dart';
import '../../../domain/time/calendar.dart';
import '../../../domain/time/date_formats.dart';
import '../../../shared/adaptive/adaptive.dart';
import '../../../shared/widgets/figures.dart';
import '../../../shared/widgets/selector_field.dart';
import '../../../shared/widgets/states.dart';
import '../../../theme/layout.dart';
import '../../../theme/pesa_colors.dart';
import '../../accounts/application/my_accounts_providers.dart';
import '../../invoices/application/invoice_providers.dart';
import '../../invoices/presentation/invoices_screen.dart';
import '../application/contract_providers.dart';

/// A contract's invoice for [month]: a line a project in the contract's
/// currency, withholding, what the business receives, and the account to
/// pay into. Once made, its hours lock.
class ContractInvoiceScreen extends ConsumerStatefulWidget {
  const ContractInvoiceScreen({
    required this.contractId,
    required this.month,
    super.key,
  });

  final int contractId;
  final YearMonth month;

  @override
  ConsumerState<ContractInvoiceScreen> createState() =>
      _ContractInvoiceScreenState();
}

class _ContractInvoiceScreenState extends ConsumerState<ContractInvoiceScreen> {
  int? _payInto;
  var _changed = false;
  var _busy = false;

  Future<void> _send(ContractMonth month, AccountInfo? payTo) async {
    setState(() => _busy = true);
    try {
      final id = await ref
          .read(contractActionsProvider)
          .invoice(month, payTo: payTo);
      final views = await ref.refresh(invoicesProvider.future);
      final view = views.where((v) => v.invoice.id == id).firstOrNull;
      if (!mounted) return;
      if (view != null) await showShareInvoiceSheet(context, view);
      if (mounted) context.pop();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = PesaColors.of(context);
    final loaded = ref.watch(
      contractMonthProvider((contract: widget.contractId, month: widget.month)),
    );
    final month = loaded.value;
    final number = ref.watch(nextInvoiceNumberProvider).value;
    return Scaffold(
      appBar: AppBar(
        title: Text(number == null ? 'Invoice' : 'Invoice $number'),
      ),
      body: month == null
          ? loaded.hasError || loaded.hasValue
                ? ErrorView(
                    'This invoice could not load.',
                    onRetry: () => ref.invalidate(contractsProvider),
                  )
                : const LoadingView()
          : _body(context, theme, colors, month),
    );
  }

  Widget _body(
    BuildContext context,
    ThemeData theme,
    PesaColors colors,
    ContractMonth month,
  ) {
    final c = month.contract;
    final bill = month.toBill;
    final accounts = ref.watch(namedAccountsProvider).value ?? const [];
    final payId = _changed ? _payInto : c.payIntoAccountId;
    final payTo = accounts.where((a) => a.id == payId).firstOrNull;
    final due = CalendarDate.local(ref.watch(clockProvider)())
        .addDays(c.dueDays);
    String plain(int minor) =>
        formatMoney(Money(minor, currency: c.currency), withCurrency: false);
    String money(int minor) => formatMoney(
      Money(minor, currency: c.currency),
      alwaysShowMinorUnits: true,
    );
    final muted = theme.textTheme.bodySmall!.copyWith(color: colors.textMuted);
    if (bill.lines.isEmpty) {
      return ListView(
        padding: const EdgeInsets.all(Layout.gutter),
        children: [
          EmptyNote(
            month.invoiced
                ? "${monthName(widget.month)}'s hours are on an invoice "
                      'already.'
                : 'Hours you log for ${monthName(widget.month)} show here.',
          ),
        ],
      );
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(
        Layout.gutter,
        8,
        Layout.gutter,
        Layout.screenBottom,
      ),
      children: [
        GroupedSection(
          children: [
            LabelValueRow(label: 'To', value: c.client),
            LabelValueRow(label: 'Due', value: shortDate(due)),
          ],
        ),
        const SizedBox(height: 12),
        GroupedSection(
          children: [
            for (final l in bill.lines)
              LabelValueRow(
                key: Key('contract-line-${l.project.id}'),
                label: l.project.name,
                detail: bill.detail(l, plain),
                value: plain(l.amountMinor),
              ),
            LabelValueRow(
              key: const Key('contract-total'),
              label: 'Total',
              strong: true,
              detail: c.pricing == ContractPricing.byDay
                  ? '${daysText(bill.billedMinutes, c.dayMinutes)} days · '
                        '${hoursText(bill.minutes)} h'
                  : '${hoursText(bill.minutes)} h',
              value: money(bill.totalMinor),
            ),
            if (bill.withheldMinor > 0)
              LabelValueRow(
                key: const Key('contract-withheld'),
                label: 'Withholding ${rateText(c.withholdingRate!)}',
                detail: 'Client pays this to KRA',
                value: '−${plain(bill.withheldMinor)}',
              ),
            LabelValueRow(
              key: const Key('contract-net'),
              label: 'You receive',
              strong: true,
              valueColor: colors.successText,
              value: money(bill.netMinor),
            ),
          ],
        ),
        const SizedBox(height: 12),
        SelectorField(
          key: const Key('contract-pay-to'),
          label: 'Pay to',
          value: payTo == null
              ? 'Your usual way to be paid'
              : payToMasked(payTo),
          detail: 'Printed in full on the PDF. Change',
          onTap: () async {
            final picked = await showOptionSheet<int>(
              context,
              title: 'Pay to',
              options: [
                (0, 'Your usual way to be paid'),
                for (final a in accounts) (a.id, payToMasked(a)),
              ],
              selected: payId ?? 0,
            );
            if (picked != null) {
              setState(() {
                _changed = true;
                _payInto = picked == 0 ? null : picked;
              });
            }
          },
        ),
        const SizedBox(height: 20),
        FilledButton(
          key: const Key('contract-send'),
          onPressed: _busy ? null : () => _send(month, payTo),
          child: const Text('Send PDF'),
        ),
        const SizedBox(height: 6),
        Text(
          'These ${hoursText(bill.minutes)} hours lock once sent, so they '
          "can't be billed twice.",
          textAlign: TextAlign.center,
          style: muted,
        ),
      ],
    );
  }
}
