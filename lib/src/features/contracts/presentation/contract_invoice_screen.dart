import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/money/money.dart';
import '../../../core/money/money_format.dart';
import '../../../domain/accounts/account_info.dart';
import '../../../domain/accounts/bank_details.dart';
import '../../../domain/hours/contract.dart';
import '../../../domain/hours/hours.dart';
import '../../../domain/tax/tax_pack.dart';
import '../../../domain/time/calendar.dart';
import '../../../domain/time/date_formats.dart';
import '../../../shared/adaptive/adaptive.dart';
import '../../../shared/widgets/app_sheet.dart';
import '../../../shared/widgets/figures.dart';
import '../../../shared/widgets/form_fields.dart';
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
    this.currency,
    super.key,
  });

  final int contractId;
  final YearMonth month;

  /// The currency it bills in; null for the contract's. Projects in
  /// another currency go on their own invoice.
  final String? currency;

  @override
  ConsumerState<ContractInvoiceScreen> createState() =>
      _ContractInvoiceScreenState();
}

class _ContractInvoiceScreenState extends ConsumerState<ContractInvoiceScreen> {
  int? _payInto;
  var _changed = false;
  var _busy = false;

  Future<void> _send(
    ContractMonth month,
    AccountInfo? payTo,
    BankDetails? bank,
  ) async {
    setState(() => _busy = true);
    try {
      final id = await ref
          .read(contractActionsProvider)
          .invoice(month, payTo: payTo, bank: bank, currency: widget.currency);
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
    final bill = month.toBillIn(widget.currency);
    final accounts = ref.watch(namedAccountsProvider).value ?? const [];
    final payId = _changed ? _payInto : c.payIntoAccountId;
    final payTo = accounts.where((a) => a.id == payId).firstOrNull;
    final bank = payTo == null
        ? null
        : ref.watch(bankDetailsProvider).value?[payTo.id];
    final draft = ref
        .read(contractActionsProvider)
        .draft(month, currency: widget.currency);
    final cur = draft.currency ?? c.currency;
    final hours = c.isRetainer ? month.retainer.usedMinutes : bill.minutes;
    String plain(int minor) =>
        formatMoney(Money(minor, currency: cur), withCurrency: false);
    String money(int minor) =>
        formatMoney(Money(minor, currency: cur), alwaysShowMinorUnits: true);
    final muted = theme.textTheme.bodySmall!.copyWith(color: colors.textMuted);
    if (draft.lines.isEmpty) {
      return ListView(
        padding: const EdgeInsets.all(Layout.gutter),
        children: [
          EmptyNote(
            month.invoiced || month.retainerInvoiced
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
            LabelValueRow(label: 'Due', value: shortDate(draft.dueOn!)),
          ],
        ),
        const SizedBox(height: 12),
        GroupedSection(
          children: [
            for (final (i, l) in draft.lines.indexed)
              LabelValueRow(
                key: Key('contract-line-$i'),
                label: l.name,
                detail: l.detail,
                value: plain(l.amountMinor),
              ),
            LabelValueRow(
              key: const Key('contract-total'),
              label: 'Total',
              strong: true,
              detail: c.pricing == ContractPricing.byDay
                  ? '${daysText(bill.billedMinutes, c.dayMinutes)} days · '
                        '${hoursText(hours)} h'
                  : '${hoursText(hours)} h',
              value: money(draft.totals.feesMinor),
            ),
            if (draft.totals.withheldMinor > 0)
              LabelValueRow(
                key: const Key('contract-withheld'),
                label: 'Withholding ${rateText(c.withholdingRate!)}',
                detail: 'Client pays this to KRA',
                value: '−${plain(draft.totals.withheldMinor)}',
              ),
            LabelValueRow(
              key: const Key('contract-net'),
              label: 'You receive',
              strong: true,
              valueColor: colors.successText,
              value: money(draft.totals.feesMinor - draft.totals.withheldMinor),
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
        if (payTo != null) ...[
          const SizedBox(height: 12),
          SelectorField(
            key: const Key('contract-bank'),
            label: 'Bank details (optional)',
            value: bank == null || bank.isEmpty
                ? 'Add bank, branch, SWIFT/BIC'
                : bank.lines.join(' · '),
            detail: 'For clients paying from abroad. Printed on the PDF.',
            onTap: () => showBankDetailsSheet(context, payTo, bank),
          ),
        ],
        const SizedBox(height: 20),
        FilledButton(
          key: const Key('contract-send'),
          onPressed: _busy ? null : () => _send(month, payTo, bank),
          child: const Text('Send PDF'),
        ),
        const SizedBox(height: 6),
        Text(
          'These ${hoursText(hours)} hours lock once sent, so they '
          "can't be billed twice.",
          textAlign: TextAlign.center,
          style: muted,
        ),
      ],
    );
  }
}

/// Edits [account]'s bank details, printed on invoices paid into it.
Future<void> showBankDetailsSheet(
  BuildContext context,
  AccountInfo account,
  BankDetails? bank,
) => showAppSheet<void>(
  context: context,
  builder: (_) => _BankDetailsForm(account: account, bank: bank),
);

class _BankDetailsForm extends ConsumerStatefulWidget {
  const _BankDetailsForm({required this.account, this.bank});

  final AccountInfo account;
  final BankDetails? bank;

  @override
  ConsumerState<_BankDetailsForm> createState() => _BankDetailsFormState();
}

class _BankDetailsFormState extends ConsumerState<_BankDetailsForm> {
  late final _fields = [
    for (final (key, label, value) in [
      ('bank-name', 'Bank name', widget.bank?.bankName),
      ('bank-branch', 'Branch', widget.bank?.branch),
      ('bank-swift', 'SWIFT/BIC', widget.bank?.swift),
      ('bank-holder', 'Account name', widget.bank?.accountName),
    ])
      (key, label, TextEditingController(text: value)),
  ];

  @override
  void dispose() {
    for (final (_, _, c) in _fields) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    String? at(int i) => _fields[i].$3.text.trim();
    await ref
        .read(contractActionsProvider)
        .saveBankDetails(
          widget.account.id,
          BankDetails.fromJson({
            'bankName': at(0),
            'branch': at(1),
            'swift': at(2),
            'accountName': at(3),
          }),
        );
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) => SheetBody(
    title: 'Bank details',
    subtitle: 'Printed on invoices paid into ${widget.account.name}.',
    children: [
      for (final (key, label, controller) in _fields) ...[
        LabeledField(
          label: label,
          child: TextField(key: Key(key), controller: controller),
        ),
        const SizedBox(height: 12),
      ],
      FilledButton(
        key: const Key('bank-save'),
        onPressed: _save,
        child: const Text('Save'),
      ),
    ],
  );
}
