import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/money/money.dart';
import '../../../core/money/money_format.dart';
import '../../../domain/hours/engagement.dart';
import '../../../domain/tax/tax_pack.dart';
import '../../../domain/time/date_formats.dart';
import '../../../routing/app_routes.dart';
import '../../../shared/adaptive/adaptive.dart';
import '../../../shared/widgets/app_sheet.dart';
import '../../../shared/widgets/figures.dart';
import '../../../shared/widgets/form_fields.dart';
import '../../../shared/widgets/states.dart';
import '../../../theme/layout.dart';
import '../../../theme/pesa_colors.dart';
import '../application/engagement_providers.dart';
import 'terms_fields.dart';

String _plain(int minor, String currency) =>
    formatMoney(Money(minor, currency: currency), withCurrency: false);

/// A job priced as a whole: what is paid of its price, each milestone paid
/// or not, what is held back, and the next to mark done and invoice.
class JobScreen extends ConsumerWidget {
  const JobScreen({required this.jobId, super.key});

  final int jobId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final loaded = ref.watch(jobViewsProvider);
    final view = loaded.value?.where((v) => v.job.id == jobId).firstOrNull;
    return Scaffold(
      appBar: AppBar(title: Text(view?.job.name ?? 'Job')),
      body: view == null
          ? loaded.hasError || loaded.hasValue
                ? ErrorView(
                    'This job could not load.',
                    onRetry: () => ref.invalidate(engagementsProvider),
                  )
                : const LoadingView()
          : _JobBody(view),
    );
  }
}

class _JobBody extends ConsumerStatefulWidget {
  const _JobBody(this.view);

  final JobView view;

  @override
  ConsumerState<_JobBody> createState() => _JobBodyState();
}

class _JobBodyState extends ConsumerState<_JobBody> {
  var _busy = false;

  Future<void> _run(Future<void> Function() action, String note) async {
    setState(() => _busy = true);
    try {
      await action();
      if (mounted) showNote(context, note);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _status(JobLine l) {
    final job = widget.view.job;
    final i = l.invoice;
    if (l.paid) {
      final on = i!.paidOn;
      return on == null
          ? 'Paid · ${i.invoice.number}'
          : 'Paid ${shortDate(on)} · ${i.invoice.number}';
    }
    if (i != null) {
      return 'Invoiced ${i.invoice.number} · due '
          '${shortDate(i.invoice.dueOn ?? i.invoice.issuedOn)}';
    }
    if (l.milestone == null) {
      final last = job.milestones.lastOrNull;
      return 'Due ${job.retentionDays} days after '
          '${last == null ? 'the last milestone' : last.name.toLowerCase()}';
    }
    if (l.done) return 'Done, not invoiced';
    return 'Mark done to invoice';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = PesaColors.of(context);
    final v = widget.view;
    final job = v.job;
    final cur = job.currency;
    final muted = theme.textTheme.bodyMedium!.copyWith(color: colors.textMuted);
    final changes = job.changes.length;
    final quoted = [
      'Quoted ${formatMoney(Money(job.quoteMinor, currency: cur))}',
      if (changes > 0)
        '${changes == 1 ? '1 change' : '$changes changes'} '
            '+${_plain(job.changesMinor, cur)}',
    ].join(' · ');
    final toInvoice = v.toInvoice.firstOrNull;
    final next = v.next;
    final actions = ref.read(engagementActionsProvider);
    return ListView(
      padding: const EdgeInsets.fromLTRB(
        Layout.gutter,
        8,
        Layout.gutter,
        Layout.screenBottom,
      ),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(Layout.cardPadding),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(quoted, key: const Key('job-quoted'), style: muted),
                Text(
                  formatMoney(Money(v.paidMinor, currency: cur)),
                  key: const Key('job-paid'),
                  style: theme.textTheme.headlineMedium,
                ),
                Text(
                  'paid of ${formatMoney(Money(job.totalMinor, currency: cur))}',
                  style: muted,
                ),
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: LinearProgressIndicator(
                    value: job.totalMinor == 0
                        ? 0
                        : (v.paidMinor / job.totalMinor).clamp(0, 1).toDouble(),
                    minHeight: 8,
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        GroupedSection(
          children: [
            for (final (i, l) in v.lines.indexed)
              LabelValueRow(
                key: Key('job-line-$i'),
                label: switch (l.milestone?.percent ??
                    (l.milestone == null ? job.retention : null)) {
                  final p? => '${l.name} ${rateText(p)}',
                  null => l.name,
                },
                detail: _status(l),
                valueColor: l.paid ? colors.successText : null,
                value: _plain(l.amountMinor, cur),
              ),
          ],
        ),
        const SizedBox(height: 20),
        if (toInvoice != null)
          FilledButton(
            key: const Key('job-invoice'),
            onPressed: _busy
                ? null
                : () => _run(
                    () => actions.markDone(v, toInvoice),
                    'Invoice made for ${toInvoice.name}.',
                  ),
            child: Text(
              '${toInvoice.name}: invoice ${_plain(toInvoice.amountMinor, cur)}',
            ),
          )
        else if (next != null) ...[
          FilledButton(
            key: const Key('job-mark-done'),
            onPressed: _busy
                ? null
                : () => _run(
                    () => actions.markDone(v, next),
                    '${next.name} done and invoiced.',
                  ),
            child: Text(
              '${next.name}: invoice ${_plain(next.amountMinor, cur)}',
            ),
          ),
          TextButton(
            key: const Key('job-done-later'),
            onPressed: _busy
                ? null
                : () => _run(
                    () => actions.markDone(v, next, invoice: false),
                    '${next.name} done. Invoice it when you are ready.',
                  ),
            child: const Text('Mark done, invoice later'),
          ),
        ],
        const SizedBox(height: 8),
        OutlinedButton.icon(
          key: const Key('job-add-change'),
          onPressed: () => showAppSheet<void>(
            context: context,
            builder: (_) => _ChangeSheet(job: job),
          ),
          icon: const Icon(Icons.add),
          label: const Text('A change to the job'),
        ),
        TextButton(
          key: const Key('job-edit'),
          onPressed: () => context.push(AppRoutes.jobForm(id: job.id)),
          child: const Text('Edit the job'),
        ),
      ],
    );
  }
}

/// Adds a change the client asked for to the job's price.
class _ChangeSheet extends ConsumerStatefulWidget {
  const _ChangeSheet({required this.job});

  final Engagement job;

  @override
  ConsumerState<_ChangeSheet> createState() => _ChangeSheetState();
}

class _ChangeSheetState extends ConsumerState<_ChangeSheet> {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _amount = TextEditingController();

  @override
  void dispose() {
    _name.dispose();
    _amount.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    final job = widget.job;
    await ref
        .read(engagementActionsProvider)
        .addChange(
          job,
          JobChange(
            name: _name.text.trim(),
            amountMinor: AmountField.amountFrom(
              _amount.text,
              currency: job.currency,
            )!,
          ),
        );
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) => Form(
    key: _form,
    child: SheetBody(
      title: 'A change to the job',
      subtitle: 'It adds to the price; milestones by share grow with it.',
      children: [
        LabeledField(
          label: 'What changed',
          child: TextFormField(
            key: const Key('change-name'),
            controller: _name,
            textCapitalization: TextCapitalization.sentences,
            validator: (t) => (t ?? '').trim().isEmpty
                ? 'Enter the change, such as a blog page.'
                : null,
          ),
        ),
        const SizedBox(height: 12),
        AmountField(
          key: const Key('change-amount'),
          controller: _amount,
          currency: widget.job.currency,
          label: 'It adds',
        ),
        const SizedBox(height: 16),
        FilledButton(
          key: const Key('change-save'),
          onPressed: _save,
          child: const Text('Add the change'),
        ),
      ],
    ),
  );
}

/// A job priced as a whole, new for [client] or [jobId]'s to edit.
class JobFormScreen extends ConsumerWidget {
  const JobFormScreen({required this.client, this.jobId, super.key});

  final String client;
  final int? jobId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final loaded = ref.watch(engagementsProvider);
    final jobs = loaded.value;
    if (jobs == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Job')),
        body: loaded.hasError
            ? ErrorView(
                'The job could not load.',
                onRetry: () => ref.invalidate(engagementsProvider),
              )
            : const LoadingView(),
      );
    }
    return JobForm(
      client: client,
      job: jobs.where((j) => j.id == jobId && jobId != null).firstOrNull,
    );
  }
}

class _MilestoneRow {
  _MilestoneRow(this.from, String name, String share)
    : name = TextEditingController(text: name),
      share = TextEditingController(text: share);

  final Milestone? from;
  final TextEditingController name;
  final TextEditingController share;
}

/// The form [JobFormScreen] shows.
class JobForm extends ConsumerStatefulWidget {
  const JobForm({required this.client, this.job, super.key});

  final String client;
  final Engagement? job;

  @override
  ConsumerState<JobForm> createState() => _JobFormState();
}

class _JobFormState extends ConsumerState<JobForm> {
  final _form = GlobalKey<FormState>();
  late final Engagement? _j = widget.job;
  late final _client = TextEditingController(text: _j?.client ?? widget.client);
  late final _name = TextEditingController(text: _j?.name ?? '');
  late final _currency = TextEditingController(
    text: _j?.currency ?? BaseCurrency.code,
  );
  late final _quote = TextEditingController(
    text: _j == null
        ? ''
        : _plain(_j.quoteMinor, _j.currency).replaceAll(',', ''),
  );
  late final _retention = TextEditingController(
    text: percentText(_j?.retention, empty: '10'),
  );
  late final _retentionDays = TextEditingController(
    text: '${_j?.retentionDays ?? 60}',
  );
  late final _dueDays = TextEditingController(text: '${_j?.dueDays ?? 15}');
  late final _withholding = TextEditingController(
    text: percentText(_j?.withholdingRate),
  );
  late var _holds = _j?.retention != null;
  late var _withholds = _j?.withholdingRate != null;
  late final List<_MilestoneRow> _milestones = [
    for (final m in _j?.milestones ?? const <Milestone>[])
      _MilestoneRow(
        m,
        m.name,
        m.percent != null
            ? '${percentText(m.percent)}%'
            : _plain(m.amountMinor!, _j!.currency).replaceAll(',', ''),
      ),
    if (_j == null) ...[
      _MilestoneRow(null, 'Deposit', '30%'),
      _MilestoneRow(null, '', ''),
    ],
  ];
  var _saving = false;

  String get _code => _currency.text.trim().toUpperCase();

  @override
  void dispose() {
    for (final c in [
      _client,
      _name,
      _currency,
      _quote,
      _retention,
      _retentionDays,
      _dueDays,
      _withholding,
    ]) {
      c.dispose();
    }
    for (final m in _milestones) {
      m.name.dispose();
      m.share.dispose();
    }
    super.dispose();
  }

  /// A row's share as a milestone: `30%` a share, else an amount.
  Milestone? _milestone(_MilestoneRow r) {
    final name = r.name.text.trim();
    final share = r.share.text.trim();
    if (name.isEmpty) return null;
    final percent = share.endsWith('%') ? percentFrom(share) : null;
    final amount = percent == null
        ? AmountField.amountFrom(share, currency: _code)
        : null;
    if (percent == null && amount == null) return null;
    return Milestone(
      id: r.from?.id,
      name: name,
      percent: percent,
      amountMinor: amount,
      doneOn: r.from?.doneOn,
      invoiceId: r.from?.invoiceId,
    );
  }

  Engagement _job() => Engagement(
    id: _j?.id,
    client: _client.text.trim(),
    name: _name.text.trim(),
    currency: _code,
    quoteMinor: AmountField.amountFrom(_quote.text, currency: _code) ?? 0,
    milestones: [for (final r in _milestones) ?_milestone(r)],
    changes: _j?.changes ?? const [],
    retention: _holds ? percentFrom(_retention.text) : null,
    retentionDays: int.tryParse(_retentionDays.text.trim()) ?? 60,
    dueDays: int.tryParse(_dueDays.text.trim()) ?? 15,
    withholdingRate: _withholds ? percentFrom(_withholding.text) : null,
    retentionInvoiceId: _j?.retentionInvoiceId,
  );

  /// Shares must make the whole price when every milestone is a share.
  String? _sharesError() {
    final job = _job();
    if (job.milestones.isEmpty) return 'Add a milestone, such as a deposit.';
    if (job.milestones.any((m) => m.percent == null)) return null;
    final named = sharesNamed(job);
    return named == 10000
        ? null
        : 'The shares make ${rateText(named)}, with what is held back. Make '
              'them 100%.';
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    setState(() => _saving = true);
    final router = GoRouter.of(context);
    try {
      final id = await ref.read(engagementActionsProvider).save(_job());
      if (_j == null) {
        unawaited(router.pushReplacement(AppRoutes.job(id)));
      } else if (router.canPop()) {
        router.pop();
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    const gap = SizedBox(height: 12);
    return TermsForm(
      title: _j == null ? 'New job' : 'Job',
      formKey: _form,
      children: [
        ClientField(
          fieldKey: const Key('job-client'),
          controller: _client,
          example: 'Wanjiru Crafts',
        ),
        gap,
        LabeledField(
          label: 'The job',
          child: TextFormField(
            key: const Key('job-name'),
            controller: _name,
            textCapitalization: TextCapitalization.sentences,
            validator: (t) => (t ?? '').trim().isEmpty
                ? 'Enter the job, such as Shop website.'
                : null,
          ),
        ),
        gap,
        CurrencyField(
          fieldKey: const Key('job-currency'),
          controller: _currency,
          onChanged: (_) => setState(() {}),
        ),
        gap,
        AmountField(
          key: const Key('job-quote'),
          controller: _quote,
          currency: _code.length == 3 ? _code : null,
          label: 'Quoted',
        ),
        GroupedSection(
          header: 'Milestones',
          footer:
              'A share such as 30%, or an amount. Shares are of the '
              'quote and any changes.',
          children: [
            for (final (i, m) in _milestones.indexed)
              Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    LabeledField(
                      label: 'Milestone ${i + 1}',
                      child: TextFormField(
                        key: Key('job-milestone-$i'),
                        controller: m.name,
                        textCapitalization: TextCapitalization.sentences,
                      ),
                    ),
                    const SizedBox(height: 8),
                    LabeledField(
                      label: 'Share or amount',
                      child: TextFormField(
                        key: Key('job-milestone-share-$i'),
                        controller: m.share,
                        validator: (t) =>
                            m.name.text.trim().isNotEmpty &&
                                _milestone(m) == null
                            ? 'Enter a share such as 30%, or an amount.'
                            : i == 0
                            ? _sharesError()
                            : null,
                      ),
                    ),
                  ],
                ),
              ),
            TextButton.icon(
              key: const Key('job-add-milestone'),
              onPressed: () =>
                  setState(() => _milestones.add(_MilestoneRow(null, '', ''))),
              icon: const Icon(Icons.add),
              label: const Text('Add a milestone'),
            ),
          ],
        ),
        GroupedSection(
          header: 'Held back',
          children: [
            SwitchListTile.adaptive(
              key: const Key('job-holds'),
              value: _holds,
              onChanged: (on) => setState(() => _holds = on),
              title: const Text('The client holds some back'),
              subtitle: const Text('Paid a while after the last milestone'),
            ),
          ],
        ),
        if (_holds) ...[
          gap,
          LabeledField(
            label: 'Held back, %',
            child: TextFormField(
              key: const Key('job-retention'),
              controller: _retention,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              validator: (t) => switch (percentFrom(t ?? '')) {
                final p? when p > 0 && p < 10000 => null,
                _ => 'Enter a share, such as 10.',
              },
            ),
          ),
          gap,
          WholeField(
            fieldKey: const Key('job-retention-days'),
            label: 'Due, days after the last milestone',
            controller: _retentionDays,
            max: 730,
          ),
        ],
        WithholdingFields(
          keyPrefix: 'job',
          withholds: _withholds,
          onChanged: (on) => setState(() => _withholds = on),
          rate: _withholding,
        ),
        gap,
        WholeField(
          fieldKey: const Key('job-due-days'),
          label: 'Due, days after each invoice',
          controller: _dueDays,
          max: 365,
        ),
        const SizedBox(height: 20),
        FilledButton(
          key: const Key('job-save'),
          onPressed: _saving ? null : _save,
          child: const Text('Save job'),
        ),
      ],
    );
  }
}
