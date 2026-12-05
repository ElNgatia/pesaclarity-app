import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/money/money.dart';
import '../../../core/money/money_format.dart';
import '../../../core/time/clock.dart';
import '../../../domain/documents/invoice.dart';
import '../../../domain/documents/invoice_payment.dart';
import '../../../domain/hours/contract.dart' show maskedNumber;
import '../../../domain/tax/tax_pack.dart' show BasisPoints;
import '../../../routing/app_routes.dart';
import '../../../shared/adaptive/adaptive.dart';
import '../../../shared/format/date_labels.dart';
import '../../../shared/widgets/app_sheet.dart';
import '../../../shared/widgets/figures.dart';
import '../../../shared/widgets/form_fields.dart';
import '../../../shared/widgets/marks.dart';
import '../../../shared/widgets/states.dart';
import '../../../theme/app_typography.dart';
import '../../../theme/layout.dart';
import '../../../theme/pesa_colors.dart';
import '../application/invoice_payments.dart';
import '../application/invoice_providers.dart';

String _money(int minor, String currency) =>
    formatMoney(Money(minor, currency: currency));

/// In whole units, as bank costs and money landed read: `KES 531,768`.
String _whole(int minor, String currency, {bool withCurrency = true}) =>
    formatMoney(
      Money(roundToWhole(minor, currency), currency: currency),
      withCurrency: withCurrency,
    );

/// Recording a payment on one invoice or several: the money that came,
/// and for money changed from another currency what arrived, the bank's
/// rate against the reference rate that day, and what the rate and fees
/// cost, kept apart from the business's spending.
class InvoicePaymentScreen extends ConsumerStatefulWidget {
  const InvoicePaymentScreen({
    required this.invoiceIds,
    this.transactionId,
    super.key,
  });

  final List<int> invoiceIds;

  /// The money in it came with; null to choose it, or to record a payment
  /// not in an account.
  final int? transactionId;

  @override
  ConsumerState<InvoicePaymentScreen> createState() =>
      _InvoicePaymentScreenState();
}

class _InvoicePaymentScreenState extends ConsumerState<InvoicePaymentScreen> {
  final _applied = TextEditingController();
  final _arrived = TextEditingController();
  final _rate = TextEditingController();
  final _received = TextEditingController();
  final _form = GlobalKey<FormState>();
  PaymentPlan? _filled;
  var _bankCharge = false;
  var _another = false;
  var _busy = false;

  String get _key =>
      paymentKey(widget.invoiceIds, transactionId: widget.transactionId);

  @override
  void dispose() {
    _applied.dispose();
    _arrived.dispose();
    _rate.dispose();
    _received.dispose();
    super.dispose();
  }

  String _plain(int minor, String currency) =>
      formatMoney(Money(minor, currency: currency), withCurrency: false);

  void _fill(PaymentPlan plan) {
    if (identical(_filled, plan)) return;
    final first = _filled == null;
    _filled = plan;
    if (!first) return;
    _applied.text = _plain(plan.leftMinor, plan.currency);
    _arrived.text = _plain(plan.leftMinor, plan.currency);
    _rate.text = plan.reference?.editable ?? '';
  }

  int _read(TextEditingController c, String currency, int fallback) =>
      AmountField.amountFrom(c.text, currency: currency) ?? fallback;

  FxBreakdown _breakdown(PaymentPlan plan) {
    final applied = plan.invoices.length == 1
        ? _read(_applied, plan.currency, plan.leftMinor)
        : plan.leftMinor;
    final arrived = _read(_arrived, plan.currency, applied);
    final received =
        plan.money?.record.amountMinor ??
        (_another ? _read(_received, plan.currency, arrived) : arrived);
    return FxBreakdown.of(
      invoiceCurrency: plan.currency,
      receivedCurrency: plan.receivedCurrency,
      invoicedMinor: applied,
      arrivedMinor: arrived,
      receivedMinor: received,
      reference: FxRate.tryParse(_rate.text) ?? plan.reference,
    );
  }

  Future<void> _save(PaymentPlan plan) async {
    if (!(_form.currentState?.validate() ?? true)) return;
    final b = _breakdown(plan);
    setState(() => _busy = true);
    try {
      await ref
          .read(invoicePaymentsControllerProvider)
          .record(
            plan,
            appliedMinor: b.invoicedMinor,
            arrivedMinor: b.arrivedMinor,
            receivedMinor: b.receivedMinor,
            reference: b.converted ? b.reference : null,
            bankCharge: _bankCharge && b.bankCostsMinor > 0,
          );
      if (!mounted) return;
      showNote(context, 'Payment recorded.');
      context.pop();
    } on Object {
      if (mounted) {
        showNote(
          context,
          'The payment was not saved. Try again.',
          problem: true,
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _otherInvoice(PaymentPlan plan) async {
    final picked = await pickInvoices(context, widget.invoiceIds);
    if (picked == null || picked.isEmpty || !mounted) return;
    context.pushReplacement(
      AppRoutes.invoicePayment(picked, transactionId: widget.transactionId),
    );
  }

  @override
  Widget build(BuildContext context) {
    final loaded = ref.watch(paymentPlanProvider(_key));
    final plan = loaded.value;
    if (plan != null) _fill(plan);
    return Scaffold(
      appBar: AppBar(title: const Text('Payment')),
      body: plan == null
          ? loaded.hasError
                ? ErrorView(
                    'This payment could not load.',
                    onRetry: () => ref.invalidate(paymentPlanProvider(_key)),
                  )
                : const LoadingView()
          : Form(key: _form, child: _body(context, plan)),
    );
  }

  Widget _body(BuildContext context, PaymentPlan plan) {
    final theme = Theme.of(context);
    final colors = PesaColors.of(context);
    final muted = theme.textTheme.bodyMedium!.copyWith(color: colors.textMuted);
    final cur = plan.currency;
    final money = plan.money;
    final b = _breakdown(plan);
    final single = plan.invoices.length == 1;
    final names = plan.invoices.map((v) => v.invoice.number).join(', ');
    final i = plan.invoices.first.invoice;
    final fullyPaid = b.invoicedMinor >= plan.leftMinor;
    final account = money?.account;
    final into = account == null
        ? null
        : [
            'Into ${account.name} ${account.currency}'
                '${account.reference == null ? '' : ' ${maskedNumber(account.reference!)}'}',
            shortDate(money!.money.on),
          ].join(' · ');
    final costs = b.bankCostsMinor;
    final year = plan.year;
    final yearLost =
        year.lostToRateMinor +
        (b.converted &&
                money?.record.occurredAt.year == ref.watch(clockProvider)().year
            ? b.lostToRateMinor
            : 0);
    final yearNote = YearBankCosts(
      lostToRateMinor: yearLost,
      foreignMinor: year.foreignMinor + (b.converted ? b.referenceMinor : 0),
    );
    final red = theme.colorScheme.error;
    return ListView(
      padding: const EdgeInsets.fromLTRB(
        Layout.gutter,
        8,
        Layout.gutter,
        Layout.screenBottom,
      ),
      children: [
        if (into != null) Text(into, style: muted),
        if (money != null)
          FigureText(
            _whole(b.receivedMinor, b.receivedCurrency),
            key: const Key('payment-received'),
            style: AppTypography.headlineFigure(theme.colorScheme.onSurface),
          ),
        Text(
          [
            'For $names · ${_money(plan.leftMinor, cur)}',
            if (b.converted) 'the bank changed it to ${b.receivedCurrency}',
          ].join(' · '),
          style: muted,
        ),
        if (money == null) ..._chooseMoney(context, plan),
        const SizedBox(height: 12),
        if (single)
          AmountField(
            key: const Key('payment-applied'),
            controller: _applied,
            label: 'How much of ${i.number} it pays',
            currency: cur,
            maxMinor: plan.leftMinor,
            onChanged: (_) => setState(() {}),
          ),
        AmountField(
          key: const Key('payment-arrived'),
          controller: _arrived,
          label: 'Arrived, less what banks on the way kept',
          currency: cur,
          maxMinor: b.invoicedMinor,
          onChanged: (_) => setState(() {}),
        ),
        if (b.converted)
          LabeledField(
            label: 'CBK rate that day',
            child: TextFormField(
              key: const Key('payment-reference'),
              controller: _rate,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: InputDecoration(
                prefixText: '${b.receivedCurrency} per $cur ',
              ),
              onChanged: (_) => setState(() {}),
              validator: (text) => FxRate.tryParse(text ?? '') == null
                  ? 'Enter a rate, such as 129.00.'
                  : null,
            ),
          ),
        const SizedBox(height: 12),
        GroupedSection(
          children: [
            LabelValueRow(
              key: const Key('payment-invoiced'),
              label: 'Invoiced',
              detail: i.totals.withheldMinor > 0
                  ? 'After ${_percent(i.withholdingRate)}withholding'
                  : null,
              value: _money(b.invoicedMinor, cur),
            ),
            LabelValueRow(
              key: const Key('payment-arrived-row'),
              label: 'Arrived',
              detail: b.invoicedMinor > b.arrivedMinor
                  ? 'A bank on the way kept '
                        '${_money(b.invoicedMinor - b.arrivedMinor, cur)}'
                  : null,
              value: _money(b.arrivedMinor, cur),
            ),
            if (b.converted) ...[
              LabelValueRow(
                key: const Key('payment-bank-rate'),
                label: 'Bank bought at',
                detail: 'Worked out from what landed',
                value: b.bankRate.shown,
              ),
              LabelValueRow(
                key: const Key('payment-reference-row'),
                label: 'CBK rate that day',
                value: b.reference.shown,
              ),
            ],
          ],
        ),
        if (costs != 0)
          GroupedSection(
            header: 'Bank costs, not business spending',
            children: [
              if (b.converted)
                LabelValueRow(
                  key: const Key('payment-lost-rate'),
                  label: 'Lost to the rate',
                  value:
                      '−${_whole(b.lostToRateMinor, b.receivedCurrency, withCurrency: false)}',
                  valueColor: red,
                ),
              LabelValueRow(
                key: const Key('payment-lost-fees'),
                label: 'Lost to fees',
                value:
                    '−${_whole(b.lostToFeesMinor, b.receivedCurrency, withCurrency: false)}',
                valueColor: red,
              ),
            ],
          ),
        if (costs > 0)
          SwitchListTile(
            key: const Key('payment-bank-charge'),
            contentPadding: EdgeInsets.zero,
            value: _bankCharge,
            onChanged: (v) => setState(() => _bankCharge = v),
            title: Text(
              'Count ${_whole(costs, b.receivedCurrency)} as a bank charge',
            ),
            subtitle: Text(
              'For tax the payment is ${_whole(b.referenceMinor, b.receivedCurrency)} '
              'at the CBK rate; the gap can be claimed as a bank charge.',
            ),
          ),
        if (yearNote.lostToRateMinor > 0) ...[
          const SizedBox(height: 12),
          Notice(
            key: const Key('payment-year'),
            lead: 'This year',
            [
              '${_whole(yearNote.lostToRateMinor, BaseCurrency.code)} lost to bank rates.',
              if (yearNote.meaningful)
                'A $cur account lets you change money when the rate suits '
                    'you.',
            ].join(' '),
          ),
        ],
        const SizedBox(height: 20),
        FilledButton(
          key: const Key('payment-save'),
          onPressed: _busy || (money == null && !_another)
              ? null
              : () => _save(plan),
          child: Text(
            !single
                ? 'Mark ${plan.invoices.length} invoices paid'
                : fullyPaid
                ? 'Mark ${i.number} paid'
                : 'Record part payment',
          ),
        ),
        if (money != null) ...[
          const SizedBox(height: 8),
          TextButton(
            key: const Key('payment-other-invoice'),
            onPressed: () => _otherInvoice(plan),
            child: const Text("It's for a different invoice"),
          ),
        ],
      ],
    );
  }

  List<Widget> _chooseMoney(BuildContext context, PaymentPlan plan) {
    final rows =
        ref
            .watch(moneyInForInvoiceProvider(plan.invoices.first.invoice.id))
            .value ??
        const <MoneyInRow>[];
    return [
      const SizedBox(height: 12),
      GroupedSection(
        header: rows.isEmpty
            ? 'No money in yet that looks like it'
            : 'The money that paid it',
        children: [
          for (final r in rows)
            LabelValueRow(
              key: Key('payment-money-${r.record.id}'),
              label: r.payer ?? r.account?.name ?? 'Money in',
              detail: [?r.account?.name, shortDate(r.money.on)].join(' · '),
              value: _money(r.record.amountMinor, r.record.currency),
              onTap: () => context.pushReplacement(
                AppRoutes.invoicePayment(
                  widget.invoiceIds,
                  transactionId: r.record.id,
                ),
              ),
            ),
          SwitchListTile(
            key: const Key('payment-another-way'),
            value: _another,
            onChanged: (v) => setState(() => _another = v),
            title: const Text('Paid another way'),
            subtitle: const Text('Cash, or an account the app does not read'),
          ),
        ],
      ),
      if (_another)
        AmountField(
          key: const Key('payment-received-field'),
          controller: _received,
          label: 'Received',
          currency: plan.currency,
          onChanged: (_) => setState(() {}),
        ),
    ];
  }
}

String _percent(BasisPoints? bp) => bp == null
    ? ''
    : bp % 100 == 0
    ? '${bp ~/ 100}% '
    : '${(bp / 100).toStringAsFixed(1)}% ';

/// Asks which open invoice or invoices a payment is for, starting from
/// [chosen]; null when the sheet is closed.
Future<List<int>?> pickInvoices(BuildContext context, Iterable<int> chosen) =>
    showAppSheet<List<int>>(
      context: context,
      builder: (_) => _PickInvoices(chosen: chosen.toSet()),
    );

/// Choose the invoice or invoices a payment is for.
class _PickInvoices extends ConsumerStatefulWidget {
  const _PickInvoices({required this.chosen});

  final Set<int> chosen;

  @override
  ConsumerState<_PickInvoices> createState() => _PickInvoicesState();
}

class _PickInvoicesState extends ConsumerState<_PickInvoices> {
  late final _chosen = {...widget.chosen};

  @override
  Widget build(BuildContext context) {
    final open = [
      for (final v
          in ref.watch(invoicesProvider).value ?? const <InvoiceView>[])
        if (v.status != InvoiceStatus.paid) v,
    ];
    return SheetBody(
      title: 'Which invoice is it for?',
      subtitle: 'Choose one, or several it pays together.',
      children: [
        for (final v in open)
          CheckboxListTile(
            key: Key('payment-pick-${v.invoice.number}'),
            contentPadding: EdgeInsets.zero,
            value: _chosen.contains(v.invoice.id),
            onChanged: (on) => setState(
              () => on ?? false
                  ? _chosen.add(v.invoice.id)
                  : _chosen.remove(v.invoice.id),
            ),
            title: Text('${v.invoice.number} · ${v.invoice.client}'),
            subtitle: Text(_money(v.leftMinor, v.invoice.currency)),
          ),
        const SizedBox(height: 12),
        FilledButton(
          key: const Key('payment-pick-done'),
          onPressed: _chosen.isEmpty
              ? null
              : () => Navigator.of(context).pop(_chosen.toList()),
          child: const Text('Use these'),
        ),
      ],
    );
  }
}
