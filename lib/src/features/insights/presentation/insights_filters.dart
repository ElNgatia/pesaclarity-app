import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/time/clock.dart';
import '../../../domain/insights/insights_filter.dart';
import '../../../domain/time/calendar.dart';
import '../../../shared/adaptive/adaptive.dart';
import '../../../shared/widgets/app_sheet.dart';
import '../../../theme/pesa_colors.dart';
import '../application/insights_providers.dart';
import '../application/month_labels.dart';

/// One compact row at the top of Insights: the time, the accounts, and
/// money out or in. Each chip opens its sheet.
class InsightsFilterBar extends ConsumerWidget {
  const InsightsFilterBar({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final filter = ref.watch(insightsFilterProvider);
    final today = CalendarDate.local(ref.watch(clockProvider)());
    final picked = filter.accountIds;
    final accounts = ref.watch(insightsAccountsProvider).value ?? const [];
    final accountLabel = switch (picked) {
      null => 'All accounts',
      final ids when ids.length == 1 =>
        accounts.where((a) => a.id == ids.single).firstOrNull?.name ??
            '1 account',
      final ids => '${ids.length} accounts',
    };
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        _FilterChip(
          key: const Key('insights-filter-time'),
          label: timeChipLabel(filter.time, today),
          on: filter.time != const InsightsFilter().time,
          onTap: () => showAppSheet<void>(
            context: context,
            builder: (_) => const InsightsTimeSheet(),
          ),
        ),
        _FilterChip(
          key: const Key('insights-filter-accounts'),
          label: accountLabel,
          on: picked != null,
          onTap: () => showAppSheet<void>(
            context: context,
            builder: (_) => const InsightsAccountsSheet(),
          ),
        ),
        _FilterChip(
          key: const Key('insights-filter-flow'),
          label: filter.moneyIn ? 'Money in' : 'Money out',
          on: filter.moneyIn,
          onTap: () => showAppSheet<void>(
            context: context,
            builder: (_) => const InsightsFlowSheet(),
          ),
        ),
      ],
    );
  }
}

class _FilterChip extends StatelessWidget {
  const _FilterChip({
    required this.label,
    required this.on,
    required this.onTap,
    super.key,
  });

  final String label;
  final bool on;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    // A chip changed from its default is drawn in the accent as links
    // read it, which keeps its contrast on dark as well as light.
    final accent = PesaColors.of(context).link;
    final color = on ? accent : null;
    return FilterChip(
      label: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            label,
            style: TextStyle(
              color: color,
              fontWeight: on ? FontWeight.w600 : null,
            ),
          ),
          const SizedBox(width: 2),
          Icon(Icons.expand_more, size: 18, color: color),
        ],
      ),
      tooltip: label,
      selected: on,
      showCheckmark: false,
      side: on ? BorderSide(color: accent, width: 1.5) : null,
      onSelected: (_) => onTap(),
    );
  }
}

/// A list of choices in a card: a check on the chosen ones.
class _Choices<T> extends StatelessWidget {
  const _Choices({
    required this.items,
    required this.isOn,
    required this.onTap,
    this.multi = false,
  });

  final List<(T, String, String?)> items;
  final bool Function(T value) isOn;
  final void Function(T value) onTap;
  final bool multi;

  @override
  Widget build(BuildContext context) {
    final primary = Theme.of(context).colorScheme.primary;
    final muted = PesaColors.of(context).textMuted;
    return Card(
      child: Column(
        children: [
          for (final (i, (value, title, sub)) in items.indexed) ...[
            if (i > 0) const Divider(height: 1),
            ListTile(
              key: Key('choice-$title'),
              title: Text(title),
              subtitle: sub == null ? null : Text(sub),
              selected: isOn(value),
              trailing: isOn(value)
                  ? Icon(multi ? Icons.check_box : Icons.check, color: primary)
                  : multi
                  ? Icon(Icons.check_box_outline_blank, color: muted)
                  : null,
              onTap: () => onTap(value),
            ),
          ],
        ],
      ),
    );
  }
}

Widget _muted(BuildContext context, String text) => Text(
  text,
  style: Theme.of(context).textTheme.bodySmall!
      .copyWith(color: PesaColors.of(context).textMuted),
);

/// Time: the presets and a custom range.
class InsightsTimeSheet extends ConsumerStatefulWidget {
  const InsightsTimeSheet({super.key});

  @override
  ConsumerState<InsightsTimeSheet> createState() => _InsightsTimeSheetState();
}

class _InsightsTimeSheetState extends ConsumerState<InsightsTimeSheet> {
  late InsightsTime _time = ref.read(insightsFilterProvider).time;

  @override
  Widget build(BuildContext context) {
    final today = CalendarDate.local(ref.watch(clockProvider)());
    String range(InsightsTime t) {
      final w = t.window(today);
      final last = w.end.addDays(-1);
      final to = today.isBefore(last) ? 'today' : longDate(last);
      return '${longDate(w.start)} – $to';
    }

    final presets = [
      for (final (kind, title) in const [
        (InsightsTimeKind.thisWeek, 'This week'),
        (InsightsTimeKind.thisMonth, 'This month'),
        (InsightsTimeKind.lastMonth, 'Last month'),
        (InsightsTimeKind.last3Months, 'Last 3 months'),
        (InsightsTimeKind.thisYear, 'This year'),
      ])
        (
          InsightsTime.preset(kind),
          title,
          kind == InsightsTimeKind.lastMonth
              ? timeNames(InsightsTime.preset(kind), today).current
              : range(InsightsTime.preset(kind)),
        ),
    ];
    final custom = _time.kind == InsightsTimeKind.custom;
    return SheetBody(
      title: 'Time',
      subtitle: 'Insights and the Report follow this.',
      children: [
        _Choices<InsightsTime>(
          items: presets,
          isOn: (t) => t == _time,
          onTap: (t) => setState(() => _time = t),
        ),
        const SizedBox(height: 12),
        Card(
          child: ListTile(
            key: const Key('insights-custom-range'),
            leading: const Icon(Icons.date_range_outlined),
            title: const Text('Custom range'),
            subtitle: Text(
              custom ? range(_time) : 'Pick a start and an end date',
            ),
            selected: custom,
            trailing: Icon(
              Icons.chevron_right,
              color: PesaColors.of(context).textMuted,
            ),
            onTap: () => _pickRange(today),
          ),
        ),
        const SizedBox(height: 8),
        _muted(context, 'The arrows on Insights step a month at a time.'),
        const SizedBox(height: 16),
        FilledButton(
          key: const Key('insights-time-show'),
          onPressed: () {
            ref.read(insightsFilterProvider.notifier).setTime(_time);
            Navigator.pop(context);
          },
          child: Text('Show ${_label(today)}'),
        ),
      ],
    );
  }

  String _label(CalendarDate today) {
    final name = timeNames(_time, today).current;
    return name.startsWith('This') ? name.toLowerCase() : name;
  }

  Future<void> _pickRange(CalendarDate today) async {
    final w = _time.window(today);
    final last = w.end.addDays(-1);
    DateTime day(CalendarDate d) => DateTime(d.year, d.month, d.day);
    final picked = await pickDateRange(
      context,
      firstDate: DateTime(today.year - 10),
      lastDate: day(today),
      initialDateRange: DateTimeRange(
        start: day(w.start.isAfter(today) ? today : w.start),
        end: day(last.isAfter(today) ? today : last),
      ),
    );
    if (picked == null || !mounted) return;
    setState(
      () => _time = InsightsTime.custom(
        CalendarDate(picked.start.year, picked.start.month, picked.start.day),
        CalendarDate(picked.end.year, picked.end.month, picked.end.day),
      ),
    );
  }
}

/// Accounts: all, or one or several.
class InsightsAccountsSheet extends ConsumerStatefulWidget {
  const InsightsAccountsSheet({super.key});

  @override
  ConsumerState<InsightsAccountsSheet> createState() =>
      _InsightsAccountsSheetState();
}

class _InsightsAccountsSheetState extends ConsumerState<InsightsAccountsSheet> {
  late Set<int> _picked = {...?ref.read(insightsFilterProvider).accountIds};

  @override
  Widget build(BuildContext context) {
    final accounts = ref.watch(insightsAccountsProvider).value ?? const [];
    final all = _picked.isEmpty;
    return SheetBody(
      title: 'Accounts',
      subtitle: 'Pick one or several.',
      children: [
        _Choices<int?>(
          multi: true,
          items: [
            (null, 'All accounts', null),
            for (final a in accounts) (a.id, a.name, null),
          ],
          isOn: (id) => id == null ? all : _picked.contains(id),
          onTap: (id) => setState(() {
            if (id == null) {
              _picked = {};
            } else if (!_picked.remove(id)) {
              _picked.add(id);
            }
          }),
        ),
        const SizedBox(height: 8),
        _muted(
          context,
          'Moves between the accounts picked are left out, as on Home. A '
          'move to an account not picked shows as money out.',
        ),
        const SizedBox(height: 16),
        FilledButton(
          key: const Key('insights-accounts-show'),
          onPressed: () {
            ref
                .read(insightsFilterProvider.notifier)
                .setAccounts(all ? null : _picked);
            Navigator.pop(context);
          },
          child: Text(
            all
                ? 'Show all accounts'
                : 'Show ${_picked.length} '
                      '${_picked.length == 1 ? 'account' : 'accounts'}',
          ),
        ),
      ],
    );
  }
}

/// Money out or money in.
class InsightsFlowSheet extends ConsumerStatefulWidget {
  const InsightsFlowSheet({super.key});

  @override
  ConsumerState<InsightsFlowSheet> createState() => _InsightsFlowSheetState();
}

class _InsightsFlowSheetState extends ConsumerState<InsightsFlowSheet> {
  late MoneyFlow _flow = ref.read(insightsFilterProvider).flow;

  @override
  Widget build(BuildContext context) => SheetBody(
    title: 'Show',
    children: [
      _Choices<MoneyFlow>(
        items: const [
          (
            MoneyFlow.moneyOut,
            'Money out',
            'Spending by category, payee and day',
          ),
          (MoneyFlow.moneyIn, 'Money in', 'Income by source, payer and day'),
        ],
        isOn: (f) => f == _flow,
        onTap: (f) => setState(() => _flow = f),
      ),
      const SizedBox(height: 8),
      _muted(
        context,
        'Totals, charts and findings switch together. Own transfers, '
        'Fuliza and lending stay out either way.',
      ),
      const SizedBox(height: 16),
      FilledButton(
        key: const Key('insights-flow-show'),
        onPressed: () {
          ref.read(insightsFilterProvider.notifier).setFlow(_flow);
          Navigator.pop(context);
        },
        child: Text(
          _flow == MoneyFlow.moneyIn ? 'Show money in' : 'Show money out',
        ),
      ),
    ],
  );
}
