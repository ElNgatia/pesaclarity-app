import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/money/money.dart';
import '../../../core/money/money_format.dart';
import '../../../core/time/clock.dart';
import '../../../domain/hours/contract.dart';
import '../../../domain/hours/hours.dart';
import '../../../domain/time/calendar.dart';
import '../../../domain/time/date_formats.dart';
import '../../../routing/app_routes.dart';
import '../../../shared/adaptive/adaptive.dart';
import '../../../shared/widgets/app_sheet.dart';
import '../../../shared/widgets/choice_menu.dart';
import '../../../shared/widgets/form_fields.dart';
import '../../../shared/widgets/states.dart';
import '../../../theme/layout.dart';
import '../../../theme/pesa_colors.dart';
import '../application/contract_providers.dart';
import '../application/engagement_providers.dart';
import 'retainer_screen.dart';

/// Time: a contract's month as a grid of days and projects, with how many
/// days are worked against the contract, a quick "Log today" and "Fill the
/// month", and the month's invoice.
class TimeScreen extends ConsumerStatefulWidget {
  const TimeScreen({super.key});

  @override
  ConsumerState<TimeScreen> createState() => _TimeScreenState();
}

class _TimeScreenState extends ConsumerState<TimeScreen> {
  late YearMonth _month = YearMonth.local(ref.read(clockProvider)());
  int? _contract;

  @override
  Widget build(BuildContext context) {
    final loaded = ref.watch(contractsProvider);
    final contracts = loaded.value;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Time'),
        actions: [
          IconButton(
            key: const Key('time-hours'),
            tooltip: 'Hours logged',
            icon: const Icon(Icons.list_alt),
            onPressed: () => context.push(AppRoutes.hours),
          ),
          IconButton(
            key: const Key('time-charge'),
            tooltip: 'How you charge',
            icon: const Icon(Icons.tune),
            onPressed: () => context.push(AppRoutes.howYouCharge),
          ),
          IconButton(
            key: const Key('time-services'),
            tooltip: 'Your services',
            icon: const Icon(Icons.work_outline),
            onPressed: () => context.push(AppRoutes.services),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: contracts == null
          ? loaded.hasError
                ? ErrorView(
                    'Your contracts could not load.',
                    onRetry: () => ref.invalidate(contractsProvider),
                  )
                : const LoadingView()
          : contracts.isEmpty
          ? ListView(
              padding: const EdgeInsets.all(Layout.gutter),
              children: [
                const EmptyNote(
                  'Add a contract to log time by the day and invoice it at '
                  'month end.',
                ),
                const SizedBox(height: 12),
                FilledButton(
                  key: const Key('time-add-contract'),
                  onPressed: () => context.push(AppRoutes.contract('')),
                  child: const Text('Add a contract'),
                ),
                const _Jobs(),
              ],
            )
          : _body(
              contracts.where((c) => c.id == _contract).firstOrNull ??
                  contracts.first,
              contracts,
            ),
    );
  }

  Widget _body(Contract contract, List<Contract> contracts) {
    final month = ref
        .watch(contractMonthProvider((contract: contract.id!, month: _month)))
        .value;
    return ListView(
      padding: const EdgeInsets.fromLTRB(
        Layout.gutter,
        8,
        Layout.gutter,
        Layout.screenBottom,
      ),
      children: [
        Row(
          children: [
            IconButton(
              key: const Key('time-month-back'),
              tooltip: 'Month before',
              icon: const Icon(Icons.chevron_left),
              onPressed: () => setState(() => _month = _month.previous),
            ),
            Expanded(
              child: Text(
                '${monthName(_month)} ${_month.year}',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.titleLarge,
              ),
            ),
            IconButton(
              key: const Key('time-month-next'),
              tooltip: 'Month after',
              icon: const Icon(Icons.chevron_right),
              onPressed: () => setState(() => _month = _month.next),
            ),
          ],
        ),
        if (contracts.length > 1)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: ChoiceMenu<int>(
              key: const Key('time-contract'),
              name: 'Contract',
              options: [for (final c in contracts) (c.id!, c.client)],
              value: contract.id!,
              onChanged: (id) => setState(() => _contract = id),
            ),
          ),
        const SizedBox(height: 8),
        if (month == null)
          const LoadingView(inList: true)
        else ...[
          if (contract.isRetainer)
            RetainerSummary(
              month,
              onTap: () =>
                  context.push(AppRoutes.retainer(contract.id!, _month.key)),
            )
          else
            _Progress(month),
          const SizedBox(height: 12),
          if (month.contract.projects.every((p) => p.id == null))
            EmptyNote(
              'Add a project to ${clientName(contract.client)}\'s contract '
              'to log time on it.',
            )
          else ...[
            _Grid(month),
            const SizedBox(height: 12),
            FilledButton(
              key: const Key('time-log-today'),
              onPressed: () => _logToday(month),
              child: const Text('Log today'),
            ),
            const SizedBox(height: 8),
            OutlinedButton(
              key: const Key('time-fill'),
              onPressed: () => _fill(month),
              child: const Text('Fill the month'),
            ),
            const SizedBox(height: 4),
            Text(
              'Puts ${contract.hoursPerDay} h on empty working days, up to '
              'the days you choose. Tap a day to change it.',
              style: Theme.of(context).textTheme.bodySmall!
                  .copyWith(color: PesaColors.of(context).textMuted),
            ),
            const SizedBox(height: 12),
            ..._invoiceButtons(month),
          ],
          const SizedBox(height: 8),
          TextButton(
            key: const Key('time-edit-contract'),
            onPressed: () => context.push(AppRoutes.contract(contract.client)),
            child: const Text('Edit the contract'),
          ),
        ],
        const _Jobs(),
      ],
    );
  }

  /// "Make the invoice", one a currency when projects bill in more than
  /// one: an invoice is in one currency.
  List<Widget> _invoiceButtons(ContractMonth month) {
    final c = month.contract;
    final currencies = month.currenciesToBill;
    final name = monthName(_month);
    if (currencies.length <= 1) {
      final cur = currencies.firstOrNull;
      return [
        OutlinedButton(
          key: const Key('time-invoice'),
          onPressed: cur == null
              ? null
              : () => context.push(
                  AppRoutes.contractInvoice(
                    c.id!,
                    _month.key,
                    currency: cur == c.currency ? null : cur,
                  ),
                ),
          child: Text("Make $name's invoice"),
        ),
      ];
    }
    return [
      for (final (i, cur) in currencies.indexed) ...[
        if (i > 0) const SizedBox(height: 8),
        OutlinedButton(
          key: Key('time-invoice-$cur'),
          onPressed: () => context.push(
            AppRoutes.contractInvoice(
              c.id!,
              _month.key,
              currency: cur == c.currency ? null : cur,
            ),
          ),
          child: Text("Make $name's $cur invoice"),
        ),
      ],
    ];
  }

  Future<void> _fill(ContractMonth month) async {
    final project = month.lastProject;
    if (project == null) return;
    final actions = ref.read(contractActionsProvider);
    final c = month.contract;
    final last = await actions.lastTarget(c);
    if (!mounted) return;
    final target = await showAppSheet<int>(
      context: context,
      builder: (_) => _FillSheet(
        month: month,
        startMinutes:
            last ?? (c.minDays ?? weekdaysIn(month.month)) * c.dayMinutes,
      ),
    );
    if (target == null) return;
    final days = await actions.fill(month, project, targetMinutes: target);
    if (mounted) {
      showNote(
        context,
        days == 0
            ? 'Nothing filled: the month already has those days.'
            : '${days == 1 ? '1 day' : '$days days'} filled on ${project.name}.',
      );
    }
  }

  Future<void> _logToday(ContractMonth month) => showContractHoursSheet(
    context,
    month: month,
    day: CalendarDate.local(ref.read(clockProvider)()),
  );
}

/// Jobs priced as a whole: what each has had paid, and a way to add one.
class _Jobs extends ConsumerWidget {
  const _Jobs();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final views = ref.watch(jobViewsProvider).value ?? const [];
    final colors = PesaColors.of(context);
    String money(int minor, String cur) =>
        formatMoney(Money(minor, currency: cur));
    return GroupedSection(
      header: 'Jobs by milestone',
      children: [
        for (final v in views)
          ListTile(
            key: Key('time-job-${v.job.id}'),
            title: Text(v.job.name),
            subtitle: Text(
              '${clientShort(v.job.client)} · '
              '${money(v.paidMinor, v.job.currency)} paid of '
              '${money(v.job.totalMinor, v.job.currency)}',
            ),
            trailing: Icon(Icons.chevron_right, color: colors.textMuted),
            onTap: () => context.push(AppRoutes.job(v.job.id!)),
          ),
        TextButton.icon(
          key: const Key('time-add-job'),
          onPressed: () => context.push(AppRoutes.jobForm()),
          icon: const Icon(Icons.add),
          label: const Text('Add a job by milestones'),
        ),
      ],
    );
  }
}

/// Days worked against the contract's days, with its minimum marked.
class _Progress extends StatelessWidget {
  const _Progress(this.month);

  final ContractMonth month;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = PesaColors.of(context);
    final c = month.contract;
    final billed = month.billedMinutes;
    final worked = daysShort(billed, c.dayMinutes);
    final range = c.daysText;
    final top = (c.maxDays ?? c.minDays ?? 0) * c.dayMinutes;
    final bill = month.toBill;
    final toBill = formatMoney(Money(bill.totalMinor, currency: c.currency))
        .replaceFirst(RegExp(r'\.\d+$'), '');
    final short = c.minDays == null ? null : c.minDays! * c.dayMinutes - billed;
    final note = [
      if (short != null && short > 0)
        '${daysShort(short, c.dayMinutes)} days short of your minimum'
      else if (short != null)
        'Minimum reached',
      if (bill.lines.isNotEmpty)
        '$toBill to bill'
      else if (month.invoiced)
        'Invoiced',
    ].join(' · ');
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(Layout.cardPadding),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '${clientShort(c.client)} · days worked',
              style: theme.textTheme.bodyMedium!.copyWith(
                color: colors.textMuted,
              ),
            ),
            Text(
              range == null ? worked : '$worked of $range',
              key: const Key('time-days'),
              style: theme.textTheme.headlineMedium,
            ),
            if (top > 0)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: SizedBox(
                  height: 8,
                  child: LayoutBuilder(
                    builder: (context, box) => Stack(
                      children: [
                        Positioned.fill(
                          child: LinearProgressIndicator(
                            value: (billed / top).clamp(0, 1).toDouble(),
                            borderRadius: BorderRadius.circular(4),
                          ),
                        ),
                        if (c.minDays != null && c.maxDays != null)
                          Positioned(
                            left: box.maxWidth * c.minDays! / c.maxDays! - 1,
                            top: 0,
                            bottom: 0,
                            width: 2,
                            child: ColoredBox(
                              color: theme.colorScheme.onSurface,
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            if (note.isNotEmpty)
              Text(
                note,
                key: const Key('time-note'),
                style: theme.textTheme.bodySmall!.copyWith(
                  color: colors.textMuted,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// The month's days down, projects across; tap a cell to set its hours.
class _Grid extends StatelessWidget {
  const _Grid(this.month);

  final ContractMonth month;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = PesaColors.of(context);
    final projects = [
      for (final p in month.contract.projects)
        if (p.id != null) p,
    ];
    final m = month.month;
    // Small print on the card: the darker muted colour, for 4.5:1.
    final muted = theme.textTheme.bodySmall!.copyWith(
      color: colors.mutedSmall(theme.colorScheme.onSurface),
    );
    // Every row the same height on both sides of the split, and columns
    // that widen with the text, so nothing is clipped up to 2x text.
    final scaler = MediaQuery.textScalerOf(context);
    final rowHeight = math.max(48.0, scaler.scale(20) + 16);
    final minWidth = math.max(56.0, scaler.scale(48));
    Widget cell(Widget child, {Color? color}) => Container(
      height: rowHeight,
      constraints: BoxConstraints(minWidth: minWidth),
      color: color,
      alignment: Alignment.center,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: child,
    );
    Text one(String text, {TextStyle? style}) =>
        Text(text, style: style, maxLines: 1, softWrap: false);
    final days = [for (var d = m.firstDay; m.contains(d); d = d.addDays(1)) d];
    Color? shadeOf(CalendarDate d) => d.weekday > DateTime.friday
        ? colors.border.withValues(alpha: .4)
        : null;
    Table table(List<TableRow> rows) => Table(
      defaultColumnWidth: const IntrinsicColumnWidth(),
      defaultVerticalAlignment: TableCellVerticalAlignment.middle,
      border: TableBorder(horizontalInside: BorderSide(color: colors.border)),
      children: rows,
    );
    // The day stays put on the left; the projects and the total scroll
    // across together, header and rows as one.
    final dayColumn = table([
      TableRow(children: [cell(one('Day', style: muted))]),
      for (final d in days)
        TableRow(
          children: [
            cell(
              one('${weekdayName(d).substring(0, 3)} ${d.day}'),
              color: shadeOf(d),
            ),
          ],
        ),
    ]);
    final rest = table([
      TableRow(
        children: [
          for (final p in projects) cell(one(p.name, style: muted)),
          cell(one('Hrs', style: muted)),
        ],
      ),
      for (final d in days)
        () {
          final shade = shadeOf(d);
          final total = month.minutesOn(d);
          return TableRow(
            children: [
              for (final p in projects)
                () {
                  final entries = month.cell(d, p.id!);
                  final minutes = entries.fold(0, (sum, e) => sum + e.minutes);
                  final locked = entries.any((e) => e.invoiceId != null);
                  final label =
                      '${p.name}, ${weekdayName(d)} ${shortDate(d)}: '
                      '${minutes == 0 ? 'no hours' : '${hoursText(minutes)} hours'}'
                      '${locked ? ', invoiced' : ''}';
                  return Semantics(
                    button: true,
                    label: label,
                    excludeSemantics: true,
                    child: InkWell(
                      key: Key('time-cell-${d.day}-${p.id}'),
                      onTap: () => locked
                          ? showNote(
                              context,
                              'These hours are on an invoice, so they '
                              "can't change.",
                            )
                          : showContractHoursSheet(
                              context,
                              month: month,
                              day: d,
                              project: p,
                            ),
                      child: cell(
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            one(minutes == 0 ? '' : hoursText(minutes)),
                            if (locked)
                              Icon(
                                Icons.lock_outline,
                                size: 14,
                                color: colors.textMuted,
                              ),
                          ],
                        ),
                        color: shade,
                      ),
                    ),
                  );
                }(),
              cell(
                one(
                  total == 0 ? '' : hoursText(total),
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                color: shade,
              ),
            ],
          );
        }(),
    ]);
    return Card(
      clipBehavior: Clip.antiAlias,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          DecoratedBox(
            decoration: BoxDecoration(
              border: Border(right: BorderSide(color: colors.border)),
            ),
            child: dayColumn,
          ),
          Expanded(
            child: SingleChildScrollView(
              key: const Key('time-grid-scroll'),
              scrollDirection: Axis.horizontal,
              child: rest,
            ),
          ),
        ],
      ),
    );
  }
}

/// Sets a project's hours on [day]: [project]'s, or one picked, starting
/// on the last project logged with a full day.
Future<void> showContractHoursSheet(
  BuildContext context, {
  required ContractMonth month,
  required CalendarDate day,
  ContractProject? project,
}) => showAppSheet<void>(
  context: context,
  builder: (_) => _HoursSheet(month: month, day: day, project: project),
);

class _HoursSheet extends ConsumerStatefulWidget {
  const _HoursSheet({required this.month, required this.day, this.project});

  final ContractMonth month;
  final CalendarDate day;
  final ContractProject? project;

  @override
  ConsumerState<_HoursSheet> createState() => _HoursSheetState();
}

class _HoursSheetState extends ConsumerState<_HoursSheet> {
  late ContractProject _project = widget.project ?? widget.month.lastProject!;
  late final _hours = TextEditingController(text: _start());
  final _form = GlobalKey<FormState>();

  String _start() {
    final now = widget.month.minutesOn(widget.day, project: _project.id);
    return hoursText(now > 0 ? now : widget.month.contract.dayMinutes);
  }

  @override
  void dispose() {
    _hours.dispose();
    super.dispose();
  }

  Future<void> _save(int minutes) async {
    final navigator = Navigator.of(context);
    final actions = ref.read(contractActionsProvider);
    if (widget.project == null) {
      // Log today adds to what the day has.
      if (minutes > 0) {
        await actions.logToday(widget.month.contract, _project, minutes);
      }
    } else {
      await actions.setHours(widget.month, _project, widget.day, minutes);
    }
    navigator.pop();
  }

  @override
  Widget build(BuildContext context) {
    final projects = [
      for (final p in widget.month.contract.projects)
        if (p.id != null) p,
    ];
    final day = '${weekdayName(widget.day)} ${shortDate(widget.day)}';
    return Form(
      key: _form,
      child: SheetBody(
        title: widget.project == null ? 'Log today' : _project.name,
        subtitle: day,
        children: [
          if (widget.project == null && projects.length > 1) ...[
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: ChoiceMenu<int>(
                key: const Key('time-sheet-project'),
                name: 'Project',
                options: [for (final p in projects) (p.id!, p.name)],
                value: _project.id!,
                onChanged: (id) => setState(
                  () => _project = projects.firstWhere((p) => p.id == id),
                ),
              ),
            ),
            const SizedBox(height: 12),
          ],
          LabeledField(
            label: 'Hours',
            child: TextFormField(
              key: const Key('time-sheet-hours'),
              controller: _hours,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              validator: (t) =>
                  (t ?? '').trim() == '0' || minutesFrom(t ?? '') != null
                  ? null
                  : 'Enter the hours, such as 8 or 3.5.',
            ),
          ),
          const SizedBox(height: 16),
          FilledButton(
            key: const Key('time-sheet-save'),
            onPressed: () {
              if (!_form.currentState!.validate()) return;
              _save(minutesFrom(_hours.text) ?? 0);
            },
            child: const Text('Save'),
          ),
          if (widget.project != null &&
              widget.month.minutesOn(widget.day, project: _project.id) > 0) ...[
            const SizedBox(height: 8),
            TextButton(
              key: const Key('time-sheet-clear'),
              onPressed: () => _save(0),
              child: const Text('Clear these hours'),
            ),
          ],
        ],
      ),
    );
  }
}

/// How many days "Fill the month" fills up to: the last target or the
/// contract's minimum to start, part days allowed, up to the month's
/// weekdays; 0 fills nothing.
class _FillSheet extends StatefulWidget {
  const _FillSheet({required this.month, required this.startMinutes});

  final ContractMonth month;
  final int startMinutes;

  @override
  State<_FillSheet> createState() => _FillSheetState();
}

class _FillSheetState extends State<_FillSheet> {
  late final _days = TextEditingController(
    text: daysText(widget.startMinutes, widget.month.contract.dayMinutes),
  );
  final _form = GlobalKey<FormState>();

  int get _most => weekdaysIn(widget.month.month);

  int? _minutes(String text) {
    final v = double.tryParse(text.trim().replaceAll(',', '.'));
    if (v == null || v < 0 || v > _most) return null;
    return (v * widget.month.contract.dayMinutes).round();
  }

  @override
  void dispose() {
    _days.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.month.contract;
    return Form(
      key: _form,
      child: SheetBody(
        title: 'Fill the month',
        subtitle:
            'Puts ${c.hoursPerDay} h on empty working days until the month '
            'has this many days. Days you logged stay as they are.',
        children: [
          LabeledField(
            label: 'Days to fill up to',
            child: TextFormField(
              key: const Key('time-fill-days'),
              controller: _days,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              validator: (t) => _minutes(t ?? '') == null
                  ? 'Enter days from 0 to $_most, such as 20 or 18.5.'
                  : null,
            ),
          ),
          const SizedBox(height: 16),
          FilledButton(
            key: const Key('time-fill-go'),
            onPressed: () {
              if (!_form.currentState!.validate()) return;
              Navigator.of(context).pop(_minutes(_days.text));
            },
            child: const Text('Fill'),
          ),
        ],
      ),
    );
  }
}
