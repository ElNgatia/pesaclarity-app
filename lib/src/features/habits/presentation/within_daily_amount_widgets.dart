import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../domain/habits/within_daily_amount.dart';
import '../../../domain/time/calendar.dart';
import '../../../shared/format/date_labels.dart';
import '../../../shared/widgets/amounts_hidden.dart';
import '../../../shared/widgets/app_sheet.dart';
import '../../../shared/widgets/figures.dart';
import '../../../shared/widgets/sections.dart';
import '../../../shared/widgets/states.dart';
import '../../../theme/layout.dart';
import '../../../theme/pesa_colors.dart';
import '../application/habits_providers.dart';
import 'habits_text.dart';

/// Under Safe to spend on Home: "🔥 4 days within your daily amount" and
/// the month's count. Opens the sheet. Hidden until a day has a kept
/// amount, or when turned off in Profile › Habits.
class WithinDailyAmountCard extends ConsumerWidget {
  const WithinDailyAmountCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(habitSettingsProvider).value;
    final within = ref.watch(withinDailyAmountProvider).value;
    if (settings == null || !settings.noSpendOnHome || within == null) {
      return const SizedBox.shrink();
    }
    _noteFreeze(context, ref, within);
    final t = Theme.of(context).textTheme;
    final colors = PesaColors.of(context);
    final run = within.runNow;
    final month = within.shownMonth;
    final count = HabitsText.withinOf(
      within.withinIn(month),
      within.judgedIn(month),
      month,
      thisMonth: month == within.today.yearMonth,
    );
    final freezes = within.freezesHeld;
    final sub = [
      count,
      if (run == 0) HabitsText.startRun,
      if (freezes > 0) HabitsText.freezesShort(freezes),
    ].join(' · ');
    return Padding(
      padding: const EdgeInsets.only(top: Layout.cardGap),
      child: Card(
        key: const Key('home-within'),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => showWithinDailyAmountSheet(context),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 8, 14),
            child: Row(
              children: [
                Expanded(
                  child: Semantics(
                    label:
                        '${HabitsText.withinSpoken(run)}. '
                        '${HabitsText.spokenFreezes(sub)}.',
                    button: true,
                    excludeSemantics: true,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Opacity(
                              opacity: run == 0 ? 0.35 : 1,
                              child: Text('🔥', style: t.titleMedium),
                            ),
                            const SizedBox(width: 4),
                            Expanded(
                              child: Text(
                                HabitsText.withinLine(run),
                                style: t.titleMedium,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 2),
                        Text(
                          sub,
                          style: t.bodyMedium!.copyWith(
                            color: colors.textMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                Icon(Icons.chevron_right, color: colors.textMuted),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The morning after a freeze was used, says so once: a note that can
/// only be dismissed, since there is nothing to undo.
void _noteFreeze(BuildContext context, WidgetRef ref, WithinDailyAmount w) {
  final freeze = w.latestFreeze;
  final noted = ref.watch(freezeNotedProvider);
  if (freeze == null || !noted.hasValue) return;
  if (freeze.on != w.today.addDays(-1) || noted.value == freeze.on) return;
  final messenger = ScaffoldMessenger.maybeOf(context);
  if (messenger == null) return;
  WidgetsBinding.instance.addPostFrameCallback((_) {
    if (ref.read(freezeNotedProvider).value == freeze.on) return;
    ref.read(freezeNotedProvider.notifier).markNoted(freeze.on);
    showNoteOn(messenger, HabitsText.freezeKept(freeze.run));
  });
}

/// Opens the days within the daily amount.
Future<void> showWithinDailyAmountSheet(BuildContext context) =>
    showAppSheet<void>(
      context: context,
      builder: (context) =>
          const AmountsHiddenScope(child: WithinDailyAmountSheet()),
    );

/// The run in large type, this week and last, the month with ticks, the
/// counts, a milestone once, and a quiet line when a run has ended.
class WithinDailyAmountSheet extends ConsumerStatefulWidget {
  const WithinDailyAmountSheet({super.key});

  @override
  ConsumerState<WithinDailyAmountSheet> createState() =>
      _WithinDailyAmountSheetState();
}

class _WithinDailyAmountSheetState
    extends ConsumerState<WithinDailyAmountSheet> {
  /// The milestone this opening shows, kept while the sheet is open
  /// although it is marked shown at once.
  int? _milestone;
  bool _checked = false;

  void _checkMilestone(WithinDailyAmount within, Set<int> shown) {
    if (_checked) return;
    _checked = true;
    final m = within.milestoneToShow(shown);
    if (m == null) return;
    _milestone = m;
    ref.read(withinMilestonesProvider.notifier).markShown(m);
  }

  @override
  Widget build(BuildContext context) {
    final within = ref.watch(withinDailyAmountProvider).value;
    final shown = ref.watch(withinMilestonesProvider).value;
    final t = Theme.of(context).textTheme;
    final colors = PesaColors.of(context);
    if (within == null) {
      return const SheetBody(
        title: HabitsText.withinTitle,
        subtitle: HabitsText.withinExplained,
        children: [],
      );
    }
    if (shown != null) _checkMilestone(within, shown);
    final run = within.runNow;
    final month = within.shownMonth;
    final ended = within.endedRun;
    final noSpend = ref.watch(noSpendDaysProvider).value;
    final today = within.today;
    return SheetBody(
      title: HabitsText.withinTitle,
      subtitle: HabitsText.withinExplained,
      children: [
        Center(child: StreakFigure(run)),
        const SizedBox(height: 4),
        const Center(child: Text(HabitsText.withinUnder)),
        if (within.freezesHeld > 0) ...[
          const SizedBox(height: 8),
          Center(
            child: Semantics(
              label: HabitsText.freezesSpoken(within.freezesHeld),
              excludeSemantics: true,
              child: Chip(
                key: const Key('within-freezes'),
                label: Text(HabitsText.freezesHeld(within.freezesHeld)),
              ),
            ),
          ),
        ],
        if (within.latestFreeze case final f?
            when f.on == today.addDays(-1)) ...[
          const SizedBox(height: 8),
          Text(
            HabitsText.freezeUsedDetail(
              weekdayName(f.on),
              shownMoney(
                context,
                within.days.firstWhere((d) => d.date == f.on).spentMinor -
                    (within.days.firstWhere((d) => d.date == f.on).dailyMinor ??
                        0),
              ),
            ),
            textAlign: TextAlign.center,
            style: t.bodySmall!.copyWith(color: colors.textMuted),
          ),
        ],
        if (_milestone case final m?) ...[
          const SizedBox(height: 12),
          Card(
            key: const Key('within-milestone'),
            child: ListTile(
              leading: const ExcludeSemantics(
                child: Text('🔥', style: TextStyle(fontSize: 26)),
              ),
              title: Text(HabitsText.milestone(m)),
              subtitle: Text(HabitsText.milestoneDetail(m)),
            ),
          ),
        ],
        if (ended != null) ...[
          const SizedBox(height: 12),
          Card(
            key: const Key('within-run-ended'),
            child: ListTile(
              leading: const ExcludeSemantics(
                child: Opacity(
                  opacity: 0.35,
                  child: Text('🔥', style: TextStyle(fontSize: 26)),
                ),
              ),
              title: Text(HabitsText.runEnded(ended.length, ended.on)),
              subtitle: Text(
                HabitsText.runEndedDetail(within.longestIn(today.yearMonth)),
              ),
            ),
          ),
        ],
        const SectionLabel(HabitsText.thisWeek),
        WeekStrip(days: within.weekOf(today), today: today),
        const SectionLabel(HabitsText.lastWeek),
        WeekStrip(days: within.weekOf(today.addDays(-7)), today: today),
        SectionLabel('${monthName(month)} ${month.year}'),
        MonthTicks(within: within, month: month),
        const SizedBox(height: Layout.cardGap),
        Card(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            child: Column(
              children: [
                LabelValueRow(
                  key: const Key('within-days'),
                  label: HabitsText.daysWithinIn(month),
                  value: HabitsText.ofJudged(
                    within.withinIn(month),
                    within.judgedIn(month),
                  ),
                ),
                const Divider(height: 1),
                LabelValueRow(
                  label: HabitsText.longestRun,
                  value: HabitsText.days(within.longestIn(month)),
                ),
                const Divider(height: 1),
                LabelValueRow(
                  key: const Key('within-run'),
                  label: HabitsText.runNow,
                  value: HabitsText.days(run),
                ),
                const Divider(height: 1),
                Semantics(
                  label: HabitsText.freezesSpoken(within.freezesHeld),
                  excludeSemantics: true,
                  child: LabelValueRow(
                    label: HabitsText.freezes,
                    detail: HabitsText.freezesDetail,
                    value: '❄️ ${within.freezesHeld}',
                  ),
                ),
              ],
            ),
          ),
        ),
        if (noSpend != null) ...[
          const SizedBox(height: Layout.cardGap),
          Card(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
              child: LabelValueRow(
                key: const Key('within-no-spend'),
                label: HabitsText.noSpendThisMonth,
                detail: HabitsText.noSpendDetail,
                value: '${noSpend.monthCount}',
              ),
            ),
          ),
        ],
        const SizedBox(height: 8),
        Text(
          HabitsText.withinFooter,
          style: t.bodySmall!.copyWith(color: colors.textMuted),
        ),
        const SizedBox(height: 16),
        FilledButton(
          onPressed: () => Navigator.pop(context),
          child: const Text(HabitsText.done),
        ),
      ],
    );
  }
}

/// The flame and the run in large type, faded at 0, read out in words.
class StreakFigure extends StatelessWidget {
  const StreakFigure(this.count, {super.key});

  final int count;

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.displaySmall!;
    return Semantics(
      label: HabitsText.withinSpoken(count),
      excludeSemantics: true,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Opacity(
            opacity: count == 0 ? 0.35 : 1,
            child: Text('🔥', style: style),
          ),
          const SizedBox(width: 6),
          Text('$count', style: style),
        ],
      ),
    );
  }
}

/// Monday to Sunday: 🔥 on days within, the plain amount spent on other
/// days, a ring on today.
class WeekStrip extends StatelessWidget {
  const WeekStrip({required this.days, required this.today, super.key});

  final List<WithinDay> days;
  final CalendarDate today;

  static const _names = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final colors = PesaColors.of(context);
    final scheme = Theme.of(context).colorScheme;
    (String, String) cell(WithinDay d) {
      if (d.date == today) return (HabitsText.today, 'today');
      if (d.date.isAfter(today)) return ('–', 'to come');
      if (d.isWithin) return (dayMark(d), 'within');
      if (d.frozen) return (dayMark(d), 'over, kept by a freeze');
      if (d.isOver) {
        final spent = shownMoney(context, d.spentMinor);
        return (spent, 'spent $spent');
      }
      return ('–', 'not counted');
    }

    // Larger text leaves too little room for seven columns: a row a day.
    if (MediaQuery.textScalerOf(context).scale(1) > 1) {
      return Card(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
          child: Column(
            children: [
              for (final (i, d) in days.indexed) ...[
                if (i > 0) const Divider(height: 1),
                Semantics(
                  label: '${_names[d.date.weekday - 1]}: ${cell(d).$2}',
                  excludeSemantics: true,
                  child: LabelValueRow(
                    label: _names[d.date.weekday - 1],
                    value: cell(d).$1,
                  ),
                ),
              ],
            ],
          ),
        ),
      );
    }
    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 6),
        child: Row(
          children: [
            for (final d in days)
              Expanded(
                child: Builder(
                  builder: (context) {
                    final (text, spoken) = cell(d);
                    final name = _names[d.date.weekday - 1];
                    final isToday = d.date == today;
                    return Semantics(
                      label: '$name: $spoken',
                      excludeSemantics: true,
                      child: Column(
                        children: [
                          Text(
                            name,
                            style: t.labelSmall!.copyWith(
                              color: colors.textMuted,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Container(
                            width: 40,
                            height: 40,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: isToday ? scheme.primary : colors.border,
                                width: isToday ? 2 : 1,
                              ),
                            ),
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Padding(
                                padding: const EdgeInsets.all(2),
                                child: Text(
                                  text,
                                  style: text.length > 2
                                      ? t.labelSmall
                                      : t.titleMedium,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// The mark on the week strip: 🔥 for a day within, ❄️ for a day over
/// that a freeze kept the run through.
String dayMark(WithinDay day) => day.frozen ? '❄️' : '🔥';

/// A month of days: a tick on days within, a dot on days over, blank for
/// days to come and days not counted.
class MonthTicks extends StatelessWidget {
  const MonthTicks({required this.within, required this.month, super.key});

  final WithinDailyAmount within;
  final YearMonth month;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final colors = PesaColors.of(context);
    final byDate = {for (final d in within.days) d.date: d};
    final first = month.firstDay;
    final count = first.daysUntil(month.next.firstDay);
    final today = within.today;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: GridView.count(
          crossAxisCount: 7,
          shrinkWrap: true,
          // Taller cells as the text grows, so the day and its mark fit.
          childAspectRatio: 1.1 / MediaQuery.textScalerOf(context).scale(1),
          physics: const NeverScrollableScrollPhysics(),
          children: [
            for (final d in const ['M', 'T', 'W', 'T', 'F', 'S', 'S'])
              ExcludeSemantics(
                child: Center(
                  child: Text(
                    d,
                    style: t.labelSmall!.copyWith(color: colors.textMuted),
                  ),
                ),
              ),
            for (var i = 1; i < first.weekday; i++) const SizedBox(),
            for (var i = 0; i < count; i++)
              Builder(
                builder: (context) {
                  final date = first.addDays(i);
                  final day = byDate[date];
                  final spoken = day == null || !day.judged
                      ? 'not counted'
                      : day.isWithin
                      ? 'within'
                      : day.frozen
                      ? 'over, kept by a freeze'
                      : 'over';
                  return Semantics(
                    label: '${date.day}: $spoken',
                    excludeSemantics: true,
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(
                          '${date.day}',
                          style: t.labelMedium!.copyWith(
                            color: date.isAfter(today)
                                ? colors.textMuted
                                : null,
                            fontWeight: date == today ? FontWeight.w700 : null,
                          ),
                        ),
                        SizedBox(
                          height: 16,
                          child: day == null || !day.judged
                              ? null
                              : day.frozen
                              ? const Text('❄️', style: TextStyle(fontSize: 11))
                              : day.isWithin
                              ? Icon(
                                  Icons.check,
                                  size: 16,
                                  color: colors.successText,
                                )
                              : Text(
                                  '·',
                                  style: t.labelSmall!.copyWith(
                                    color: colors.textMuted,
                                  ),
                                ),
                        ),
                      ],
                    ),
                  );
                },
              ),
          ],
        ),
      ),
    );
  }
}
