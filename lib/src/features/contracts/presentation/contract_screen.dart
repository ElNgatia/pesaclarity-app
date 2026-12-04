import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/money/money.dart';
import '../../../core/money/money_format.dart';
import '../../../domain/accounts/account_info.dart';
import '../../../domain/hours/contract.dart';
import '../../../domain/tax/tax_pack.dart';
import '../../../shared/adaptive/adaptive.dart';
import '../../../shared/widgets/form_fields.dart';
import '../../../shared/widgets/selector_field.dart';
import '../../../shared/widgets/states.dart';
import '../../../theme/layout.dart';
import '../../accounts/application/my_accounts_providers.dart';
import '../application/contract_providers.dart';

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
    text: _c?.withholdingRate == null
        ? '5'
        : rateText(_c!.withholdingRate!).replaceFirst('%', ''),
  );
  late final _dueDays = TextEditingController(text: '${_c?.dueDays ?? 15}');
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
    ]) {
      c.dispose();
    }
    for (final p in _projects) {
      p.name.dispose();
      p.rate.dispose();
    }
    super.dispose();
  }

  String? _whole(String? text, {bool optional = false, int max = 31}) {
    final t = (text ?? '').trim();
    if (t.isEmpty) return optional ? null : 'Enter a number.';
    final n = int.tryParse(t);
    if (n == null || n <= 0 || n > max) return 'Enter a number from 1 to $max.';
    return null;
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    final min = int.tryParse(_minDays.text.trim());
    final max = int.tryParse(_maxDays.text.trim());
    final percent = double.tryParse(_withholding.text.trim()) ?? 0;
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
              minDays: min,
              maxDays: max,
              withholdingRate: _withholds ? (percent * 100).round() : null,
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

  @override
  Widget build(BuildContext context) {
    final accounts = ref.watch(namedAccountsProvider).value ?? const [];
    final into = accounts.where((a) => a.id == _payInto).firstOrNull;
    const gap = SizedBox(height: 12);
    return Scaffold(
      appBar: AppBar(title: Text(_c == null ? 'New contract' : 'Contract')),
      body: Form(
        key: _form,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(
            Layout.gutter,
            8,
            Layout.gutter,
            Layout.screenBottom,
          ),
          children: [
            LabeledField(
              label: 'Client',
              child: TextFormField(
                key: const Key('contract-client'),
                controller: _client,
                textCapitalization: TextCapitalization.words,
                validator: (t) => (t ?? '').trim().isEmpty
                    ? 'Enter the client, such as Darkzel Solutions Ltd.'
                    : null,
              ),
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
                  options: [
                    for (final p in ContractPricing.values) (p, p.label),
                  ],
                  selected: _pricing,
                );
                if (picked != null) setState(() => _pricing = picked);
              },
            ),
            gap,
            LabeledField(
              label: 'Currency',
              child: TextFormField(
                key: const Key('contract-currency'),
                controller: _currency,
                textCapitalization: TextCapitalization.characters,
                onChanged: (_) => setState(() {}),
                validator: (t) =>
                    RegExp(r'^[A-Za-z]{3}$').hasMatch((t ?? '').trim())
                    ? null
                    : 'Enter a currency code, such as USD or KES.',
              ),
            ),
            gap,
            AmountField(
              key: const Key('contract-rate'),
              controller: _rate,
              currency: _code.length == 3 ? _code : null,
              label: _pricing == ContractPricing.byDay
                  ? 'Rate a day'
                  : 'Rate an hour',
            ),
            gap,
            LabeledField(
              label: 'Hours in a day',
              child: TextFormField(
                key: const Key('contract-hours-per-day'),
                controller: _hoursPerDay,
                keyboardType: TextInputType.number,
                validator: (t) => _whole(t, max: 24),
              ),
            ),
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
            gap,
            LabeledField(
              label: 'Fewest days a month (optional)',
              child: TextFormField(
                key: const Key('contract-min-days'),
                controller: _minDays,
                keyboardType: TextInputType.number,
                validator: (t) => _whole(t, optional: true),
              ),
            ),
            gap,
            LabeledField(
              label: 'Most days a month (optional)',
              child: TextFormField(
                key: const Key('contract-max-days'),
                controller: _maxDays,
                keyboardType: TextInputType.number,
                validator: (t) {
                  final bad = _whole(t, optional: true);
                  if (bad != null) return bad;
                  final min = int.tryParse(_minDays.text.trim());
                  final max = int.tryParse((t ?? '').trim());
                  return min != null && max != null && max < min
                      ? 'Enter at least the fewest days.'
                      : null;
                },
              ),
            ),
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
            GroupedSection(
              header: 'Invoice',
              children: [
                SwitchListTile.adaptive(
                  key: const Key('contract-withholds'),
                  value: _withholds,
                  onChanged: (on) => setState(() => _withholds = on),
                  title: const Text('Client deducts withholding tax'),
                ),
              ],
            ),
            if (_withholds) ...[
              gap,
              LabeledField(
                label: 'Withholding rate, %',
                child: TextFormField(
                  key: const Key('contract-withholding'),
                  controller: _withholding,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  validator: (t) {
                    final v = double.tryParse((t ?? '').trim());
                    return v == null || v <= 0 || v >= 100
                        ? 'Enter a rate, such as 5.'
                        : null;
                  },
                ),
              ),
            ],
            gap,
            SelectorField(
              label: 'Invoice every',
              value: InvoiceEvery.monthEnd.label,
              onTap: null,
            ),
            gap,
            LabeledField(
              label: 'Due, days after the invoice',
              child: TextFormField(
                key: const Key('contract-due-days'),
                controller: _dueDays,
                keyboardType: TextInputType.number,
                validator: (t) => _whole(t, max: 365),
              ),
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
                    for (final AccountInfo a in accounts)
                      (a.id, payToMasked(a)),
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
        ),
      ),
    );
  }
}
