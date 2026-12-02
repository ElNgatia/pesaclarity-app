import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/time/clock.dart';
import '../../../domain/time/calendar.dart';
import '../../../shared/widgets/amounts_hidden.dart';
import '../../../shared/widgets/app_sheet.dart';
import '../../../shared/widgets/figures.dart';
import '../../../shared/widgets/sections.dart';
import '../../../shared/widgets/value_tile.dart';
import '../../../theme/layout.dart';
import '../../../theme/pesa_colors.dart';
import '../../habits/application/habits_providers.dart';
import '../application/insights_providers.dart';
import '../application/month_labels.dart';
import 'insights_filters.dart';

/// "‹ November 2026 ›": Insights' one time control. The arrows step a
/// month at a time; the title opens the time sheet for a longer range and
/// names that range while it is shown.
class MonthArrows extends ConsumerWidget {
  const MonthArrows({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final filter = ref.watch(insightsFilterProvider);
    final today = CalendarDate.local(ref.watch(clockProvider)());
    final shown = filter.time.shownMonth(today);
    final at = shown ?? filter.time.window(today).end.addDays(-1).yearMonth;
    String name(YearMonth m) => '${monthName(m)} ${m.year}';
    final notifier = ref.read(insightsFilterProvider.notifier);
    final canGoOn = at.compareTo(today.yearMonth) < 0;
    return Row(
      children: [
        IconButton(
          key: const Key('look-back-previous'),
          tooltip: name(at.previous),
          onPressed: () => notifier.stepMonth(-1, today),
          icon: const Icon(Icons.chevron_left),
        ),
        Expanded(
          child: Center(
            child: TextButton(
              key: const Key('insights-time'),
              onPressed: () => showAppSheet<void>(
                context: context,
                builder: (_) => const InsightsTimeSheet(),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                    child: Text(
                      shown == null
                          ? timeChipLabel(filter.time, today)
                          : name(shown),
                      key: const Key('look-back-month'),
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ),
                  const SizedBox(width: 2),
                  const Icon(Icons.expand_more, size: 20),
                ],
              ),
            ),
          ),
        ),
        IconButton(
          key: const Key('look-back-next'),
          tooltip: name(at.next),
          onPressed: canGoOn ? () => notifier.stepMonth(1, today) : null,
          icon: const Icon(Icons.chevron_right),
        ),
      ],
    );
  }
}

/// The month looked back on: days within the daily amount first, then
/// spent and money in against the month before, the average a day,
/// no-spend days, the top categories and the biggest payments. Shown when
/// the time is one calendar month.
class MonthLookBackSection extends ConsumerWidget {
  const MonthLookBackSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final back = ref.watch(monthLookBackProvider).value;
    if (back == null) return const SizedBox.shrink();
    final accounts = ref.watch(insightsAccountsProvider).value ?? const [];
    final picked = ref.watch(insightsFilterProvider).accountIds;
    String money(int minor) => shownMoney(context, minor, withCurrency: true);
    final month = back.month;
    final before = month.previous;
    final change = back.changeMinor;
    final signed = change == 0
        ? 'Same'
        // The plain amount: with the currency it would not fit beside its
        // label on a small phone. The subline names the currency.
        : '${shownMoney(context, change.abs())} '
              '${change > 0 ? 'more' : 'less'}';
    final pickedNames = picked == null
        ? null
        : [
            for (final a in accounts)
              if (picked.contains(a.id)) a.name,
          ].join(' and ');

    final rows = back.moneyIn
        ? [
            LabelValueRow(
              label: 'Money in',
              detail: pickedNames,
              value: money(back.inMinor),
            ),
            LabelValueRow(label: 'Spent', value: money(back.spentMinor)),
            LabelValueRow(
              key: const Key('look-back-change'),
              label: 'Against ${monthName(before)}',
              detail: '${monthName(before)}: ${money(back.previousInMinor)}',
              value: signed,
            ),
            LabelValueRow(label: 'Kept', value: money(back.keptMinor)),
          ]
        : [
            LabelValueRow(
              key: const Key('look-back-spent'),
              label: 'Spent',
              value: money(back.spentMinor),
            ),
            LabelValueRow(label: 'Money in', value: money(back.inMinor)),
            LabelValueRow(
              key: const Key('look-back-change'),
              label: 'Against ${monthName(before)}',
              detail: '${monthName(before)}: ${money(back.previousSpentMinor)}',
              value: signed,
            ),
            if (back.averageADayMinor case final average?)
              LabelValueRow(
                key: const Key('look-back-average'),
                label: 'Average a day',
                value: money(average),
              ),
            LabelValueRow(
              key: const Key('look-back-no-spend'),
              label: 'No-spend days',
              value: '${back.noSpendDays}',
            ),
          ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const _WithinMonthCard(),
        _rowsCard(rows),
        const SizedBox(height: Layout.cardGap),
      ],
    );
  }
}

/// The month's biggest payments (or money in), under the charts. The
/// ring above already lists the top categories.
class MonthLookBackLists extends ConsumerWidget {
  const MonthLookBackLists({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final back = ref.watch(monthLookBackProvider).value;
    if (back == null) return const SizedBox.shrink();
    final names = ref.watch(categoryNamesProvider).value ?? const {};
    final t = Theme.of(context).textTheme;
    String money(int minor) => shownMoney(context, minor, withCurrency: true);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (back.biggest.isNotEmpty) ...[
          SectionTitle(back.moneyIn ? 'Biggest money in' : 'Biggest payments'),
          Card(
            child: Column(
              children: [
                for (final (i, p) in back.biggest.indexed) ...[
                  if (i > 0) const Divider(height: 1),
                  ValueTile(
                    title: Text(p.name),
                    subtitle: Text(
                      [
                        '${p.date.day} ${shortMonthName(p.date.yearMonth)}',
                        ?names[p.categoryId],
                      ].join(' · '),
                    ),
                    trailing: Text(money(p.amountMinor), style: t.titleSmall),
                  ),
                ],
              ],
            ),
          ),
        ],
      ],
    );
  }
}

Widget _rowsCard(List<Widget> rows) => Card(
  child: Padding(
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
    child: Column(
      children: [
        for (final (i, r) in rows.indexed) ...[
          if (i > 0) const Divider(height: 1),
          r,
        ],
      ],
    ),
  ),
);

/// "🔥 18 of 30 days within your daily amount", the longest run and the
/// month before. Hidden for a month with no day judged.
class _WithinMonthCard extends ConsumerWidget {
  const _WithinMonthCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final back = ref.watch(monthLookBackProvider).value;
    final within = ref.watch(withinDailyAmountProvider).value;
    if (back == null || within == null) return const SizedBox.shrink();
    final month = back.month;
    final judged = within.judgedIn(month);
    if (judged == 0) return const SizedBox.shrink();
    final count = within.withinIn(month);
    final longest = within.longestIn(month);
    final before = month.previous;
    final judgedBefore = within.judgedIn(before);
    final line = [
      'Longest run ${longest == 1 ? '1 day' : '$longest days'}',
      if (judgedBefore > 0)
        '${monthName(before)}: ${within.withinIn(before)} of $judgedBefore',
    ].join(' · ');
    final t = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: Layout.cardGap),
      child: Card(
        key: const Key('look-back-within'),
        child: Semantics(
          label:
              '$count of $judged days within your daily amount in '
              '${monthName(month)}. $line.',
          excludeSemantics: true,
          child: Padding(
            padding: const EdgeInsets.all(Layout.cardPadding),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '🔥 $count of $judged days within your daily amount',
                  style: t.titleMedium,
                ),
                const SizedBox(height: 2),
                Text(
                  line,
                  style: t.bodySmall!.copyWith(
                    color: PesaColors.of(context).textMuted,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
