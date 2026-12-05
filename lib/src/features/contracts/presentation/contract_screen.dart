import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/money/money.dart';
import '../../../core/money/money_format.dart';
import '../../../domain/accounts/account_info.dart';
import '../../../domain/hours/contract.dart';
import '../../../shared/adaptive/adaptive.dart';
import '../../../shared/widgets/form_fields.dart';
import '../../../shared/widgets/selector_field.dart';
import '../../../shared/widgets/states.dart';
import '../../accounts/application/my_accounts_providers.dart';
import '../application/contract_providers.dart';
import 'terms_fields.dart';

/// A client's contract: how they pay for time, its projects, and how it is
/// invoiced. New, or the client's own to edit.
class ContractScreen extends ConsumerWidget {
  const ContractScreen({required this.client, super.key});

  final String client;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final loaded = ref.watch(contractsProvider);
    final contracts = loaded.value;
    if (contracts == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Contract')),
        body: loaded.hasError
            ? ErrorView(
                'The contract could not load.',
                onRetry: () => ref.invalidate(contractsProvider),
              )
            : const LoadingView(),
      );
    }
    final key = client.trim().toLowerCase();
    final existing = contracts
        .where((c) => c.client.trim().toLowerCase() == key)
        .firstOrNull;
    return ContractForm(client: client, contract: existing);
  }
}

/// The form [ContractScreen] shows.
class ContractForm extends ConsumerStatefulWidget {
  const ContractForm({required this.client, this.contract, super.key});

  final String client;
  final Contract? contract;

  @override
  ConsumerState<ContractForm> createState() => _ContractFormState();
}

class _ProjectRow {
  _ProjectRow(this.id, String name, String rate)
    : name = TextEditingController(text: name),
      rate = TextEditingController(text: rate);

  final int? id;
  final TextEditingController name;
  final TextEditingController rate;
}

class _ContractFormState extends ConsumerState<ContractForm> {
  final _form = GlobalKey<FormState>();
  late final Contract? _c = widget.contract;
  late final _client = TextEditingController(text: _c?.client ?? widget.client);
  late final _currency = TextEditingController(
    text: _c?.currency ?? BaseCurrency.code,
  );
  late final _rate = TextEditingController(
    text: _c == null ? '' : _plain(_c.rateMinor),
  );
  late final _hoursPerDay = TextEditingController(
    text: '${_c?.hoursPerDay ?? 8}',
  );
  late final _minDays = TextEditingController(text: _num(_c?.minDays));
  late final _maxDays = TextEditingController(text: _num(_c?.maxDays));
  late final _withholding = TextEditingController(
    text: percentText(_c?.withholdingRate),
  );
  late final _dueDays = TextEditingController(text: '${_c?.dueDays ?? 15}');
  late final _fee = TextEditingController(
    text: _c == null || _c.feeMinor == 0 ? '' : _plain(_c.feeMinor),
  );
  late final _included = TextEditingController(
    text: _c == null || _c.includedMinutes == 0
        ? ''
        : '${_c.includedMinutes ~/ 60}',
  );
  late final _invoiceDay = TextEditingController(
    text: '${_c?.invoiceDay ?? 1}',
  );
  late var _rollover = _c?.rollover ?? Rollover.none;
  late var _pricing = _c?.pricing ?? ContractPricing.byDay;
  late var _partDay = _c?.partDay ?? PartDay.exactHours;
  late var _withholds = _c == null || _c.withholdingRate != null;
  late int? _payInto = _c?.payIntoAccountId;
  late final List<_ProjectRow> _projects = [
    for (final p in _c?.projects ?? const <ContractProject>[])
      _ProjectRow(
        p.id,
        p.name,
        p.rateMinor == null ? '' : _plain(p.rateMinor!),
      ),
    if (_c == null || _c.projects.isEmpty) _ProjectRow(null, '', ''),
  ];
  var _saving = false;

  static String _num(int? n) => n == null ? '' : '$n';

  String get _code => _currency.text.trim().toUpperCase();

  String _plain(int minor) => formatMoney(
    Money(minor, currency: _c?.currency ?? BaseCurrency.code),
    withCurrency: false,
  ).replaceAll(',', '');

  @override
  void dispose() {
    for (final c in [
      _client,
      _currency,
      _rate,
      _hoursPerDay,
      _minDays,
      _maxDays,
      _withholding,
      _dueDays,
      _fee,
      _included,
      _invoiceDay,
    ]) {
      c.dispose();
    }
    for (final p in _projects) {
      p.name.dispose();
      p.rate.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    final min = int.tryParse(_minDays.text.trim());
    final max = int.tryParse(_maxDays.text.trim());
    final retainer = _pricing == ContractPricing.retainer;
    setState(() => _saving = true);
    final router = GoRouter.of(context);
    try {
      await ref
          .read(contractActionsProvider)
          .save(
            Contract(
              id: _c?.id,
              client: _client.text.trim(),
              currency: _code,
              pricing: _pricing,
              rateMinor: AmountField.amountFrom(_rate.text, currency: _code)!,
              hoursPerDay: int.parse(_hoursPerDay.text.trim()),
              partDay: _partDay,
              minDays: retainer ? null : min,
              maxDays: retainer ? null : max,
              withholdingRate: _withholds
                  ? percentFrom(_withholding.text)
                  : null,
              feeMinor: retainer
                  ? AmountField.amountFrom(_fee.text, currency: _code) ?? 0
                  : 0,
              includedMinutes: retainer
                  ? int.parse(_included.text.trim()) * 60
                  : 0,
              rollover: _rollover,
              invoiceDay: retainer ? int.parse(_invoiceDay.text.trim()) : 1,
              dueDays: int.parse(_dueDays.text.trim()),
              payIntoAccountId: _payInto,
              projects: [
                for (final p in _projects)
                  if (p.name.text.trim().isNotEmpty)
                    ContractProject(
                      id: p.id,
                      name: p.name.text.trim(),
                      rateMinor: switch (AmountField.amountFrom(
                        p.rate.text,
                        currency: _code,
                      )) {
                        null || 0 => null,
                        final r => r,
                      },
                      currency: _code,
                    ),
              ],
            ),
          );
      if (router.canPop()) router.pop();
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  /// A retainer's fee, hours, what unused hours do and its invoice day.
  List<Widget> _retainerFields(Widget gap) => [
    gap,
    AmountField(
      key: const Key('contract-fee'),
      controller: _fee,
      currency: _code.length == 3 ? _code : null,
      label: 'Monthly fee',
    ),
    gap,
    WholeField(
      fieldKey: const Key('contract-included'),
      label: 'Hours included a month',
      controller: _included,
      max: 744,
    ),
    gap,
    SelectorField(
      key: const Key('contract-rollover'),
      label: 'Unused hours',
      value: _rollover.label,
      onTap: () async {
        final picked = await showOptionSheet(
          context,
          title: 'Unused hours',
          options: [for (final r in Rollover.values) (r, r.label)],
          selected: _rollover,
        );
        if (picked != null) setState(() => _rollover = picked);
      },
    ),
    gap,
    WholeField(
      fieldKey: const Key('contract-invoice-day'),
      label: 'Invoices itself on, day of the month',
      controller: _invoiceDay,
      max: 28,
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final accounts = ref.watch(namedAccountsProvider).value ?? const [];
    final into = accounts.where((a) => a.id == _payInto).firstOrNull;
    const gap = SizedBox(height: 12);
    return TermsForm(
      title: _c == null ? 'New contract' : 'Contract',
      formKey: _form,
      children: [
        ClientField(
          fieldKey: const Key('contract-client'),
          controller: _client,
          example: 'Darkzel Solutions Ltd',
        ),
        gap,
        SelectorField(
          key: const Key('contract-pricing'),
          label: 'Paid by',
          value: _pricing.label,
          onTap: () async {
            final picked = await showOptionSheet(
              context,
              title: 'Paid by',
              options: [for (final p in ContractPricing.values) (p, p.label)],
              selected: _pricing,
            );
            if (picked != null) setState(() => _pricing = picked);
          },
        ),
        gap,
        CurrencyField(
          fieldKey: const Key('contract-currency'),
          controller: _currency,
          onChanged: (_) => setState(() {}),
        ),
        gap,
        AmountField(
          key: const Key('contract-rate'),
          controller: _rate,
          currency: _code.length == 3 ? _code : null,
          label: switch (_pricing) {
            ContractPricing.byDay => 'Rate a day',
            ContractPricing.byHour => 'Rate an hour',
            ContractPricing.retainer => 'Extra hours, a rate an hour',
          },
        ),
        if (_pricing == ContractPricing.retainer)
          ..._retainerFields(gap)
        else ...[
          gap,
          WholeField(
            fieldKey: const Key('contract-hours-per-day'),
            label: 'Hours in a day',
            controller: _hoursPerDay,
            max: 24,
          ),
        ],
        if (_pricing == ContractPricing.byDay) ...[
          gap,
          SelectorField(
            key: const Key('contract-part-day'),
            label: 'A part day',
            value: _partDay.label,
            onTap: () async {
              final picked = await showOptionSheet(
                context,
                title: 'A part day',
                options: [for (final p in PartDay.values) (p, p.label)],
                selected: _partDay,
              );
              if (picked != null) setState(() => _partDay = picked);
            },
          ),
        ],
        if (_pricing != ContractPricing.retainer) ...[
          gap,
          WholeField(
            fieldKey: const Key('contract-min-days'),
            label: 'Fewest days a month (optional)',
            controller: _minDays,
            optional: true,
          ),
          gap,
          WholeField(
            fieldKey: const Key('contract-max-days'),
            label: 'Most days a month (optional)',
            controller: _maxDays,
            optional: true,
            validator: (t) {
              final min = int.tryParse(_minDays.text.trim());
              final max = int.tryParse((t ?? '').trim());
              return min != null && max != null && max < min
                  ? 'Enter at least the fewest days.'
                  : null;
            },
          ),
        ],
        GroupedSection(
          header: 'Projects',
          children: [
            for (final (i, p) in _projects.indexed)
              Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    LabeledField(
                      label: 'Project ${i + 1}',
                      child: TextFormField(
                        key: Key('contract-project-$i'),
                        controller: p.name,
                        textCapitalization: TextCapitalization.sentences,
                      ),
                    ),
                    const SizedBox(height: 8),
                    AmountField(
                      key: Key('contract-project-rate-$i'),
                      controller: p.rate,
                      currency: _code.length == 3 ? _code : null,
                      label: 'Its own rate (optional)',
                      allowZero: true,
                    ),
                  ],
                ),
              ),
            TextButton.icon(
              key: const Key('contract-add-project'),
              onPressed: () =>
                  setState(() => _projects.add(_ProjectRow(null, '', ''))),
              icon: const Icon(Icons.add),
              label: const Text('Add a project'),
            ),
          ],
        ),
        WithholdingFields(
          keyPrefix: 'contract',
          withholds: _withholds,
          onChanged: (on) => setState(() => _withholds = on),
          rate: _withholding,
        ),
        if (_pricing != ContractPricing.retainer) ...[
          gap,
          SelectorField(
            label: 'Invoice every',
            value: InvoiceEvery.monthEnd.label,
            onTap: null,
          ),
        ],
        gap,
        WholeField(
          fieldKey: const Key('contract-due-days'),
          label: 'Due, days after the invoice',
          controller: _dueDays,
          max: 365,
        ),
        gap,
        SelectorField(
          key: const Key('contract-pay-into'),
          label: 'Paid into, printed on the invoice',
          value: into == null ? 'Choose an account' : payToMasked(into),
          onTap: () async {
            final picked = await showOptionSheet<int>(
              context,
              title: 'Paid into',
              options: [
                (0, 'None'),
                for (final AccountInfo a in accounts) (a.id, payToMasked(a)),
              ],
              selected: _payInto ?? 0,
            );
            if (picked != null) {
              setState(() => _payInto = picked == 0 ? null : picked);
            }
          },
        ),
        const SizedBox(height: 20),
        FilledButton(
          key: const Key('contract-save'),
          onPressed: _saving ? null : _save,
          child: const Text('Save contract'),
        ),
      ],
    );
  }
}
