import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/time/clock.dart';
import '../../../domain/ledger/activity_feed.dart';
import '../../../domain/plan/upcoming_bills.dart';
import '../../../domain/time/calendar.dart';
import '../../../domain/time/date_formats.dart';
import '../../../routing/app_routes.dart';
import '../../../shared/widgets/amounts_hidden.dart';
import '../../../shared/widgets/pressable.dart';
import '../../../shared/widgets/progress_ring.dart';
import '../../../shared/widgets/sections.dart';
import '../../../theme/layout.dart';
import '../../../theme/pesa_colors.dart';
import '../../insights/application/patterns_providers.dart';
import '../application/upcoming_bills_provider.dart';

/// "Your week": on the first day of a week, one card in Home's stack with
/// what the week just gone cost against usual. Its ring is full until the
/// card is opened, then empty. Opens the week's spending in Activity.
class YourWeekCard extends ConsumerWidget {
  const YourWeekCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final week = ref.watch(yourWeekProvider).value;
    if (week == null) return const SizedBox.shrink();
    final seen = ref.watch(yourWeekSeenProvider).value == week.start;
    final colors = PesaColors.of(context);
    final subtitle = [
      'Spent ${shownMoney(context, week.spentMinor)}',
      ?week.vsUsualLabel,
    ].join(' · ');
    return Padding(
      padding: const EdgeInsets.only(bottom: Layout.cardGap),
      child: Pressable(
        child: Card(
          child: ListTile(
            key: const Key('home-your-week'),
            leading: ProgressRing(
              key: Key('home-your-week-ring-${seen ? 'seen' : 'new'}'),
              value: seen ? 0 : 1,
              size: 40,
              strokeWidth: 4,
              color: Theme.of(context).colorScheme.primary,
              trackColor: colors.border,
              semanticsLabel: seen ? null : 'New',
              child: Icon(
                Icons.calendar_view_week_outlined,
                size: 18,
                color: Theme.of(context).colorScheme.onSurface,
              ),
            ),
            title: const Text('Your week'),
            subtitle: Text(subtitle),
            trailing: Icon(Icons.chevron_right, color: colors.textMuted),
            onTap: () {
              ref.read(yourWeekSeenProvider.notifier).seen(week.start);
              context.go(
                AppRoutes.activityWith(
                  ActivityFilter(
                    type: ActivityType.spending,
                    from: week.start,
                    to: week.end,
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

/// Days ahead "Bills this week" counts.
const _billDays = 7;

/// "For you": a shelf of small cards made from the person's own money, such
/// as the bills due this week, the dearest day of the week and the goal
/// furthest along. Hidden when there is nothing to show.
class ForYouShelf extends ConsumerWidget {
  const ForYouShelf({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final today = CalendarDate.local(ref.watch(clockProvider)());
    final bills = [
      for (final b
          in ref.watch(upcomingBillsProvider).value ?? const <UpcomingBill>[])
        if (b.dueDate case final due? when today.daysUntil(due) < _billDays) b,
    ];
    final weekday = ref.watch(dearestWeekdayProvider).value;
    final goal = ref.watch(leadGoalProvider).value;
    final items = [
      if (bills.isNotEmpty)
        _ShelfItem(
          key: const Key('for-you-bills'),
          icon: Icons.receipt_long_outlined,
          title: 'Bills this week',
          line:
              '${bills.length} due · ${shownMoney(context, bills.fold<int>(0, (s, b) => s + b.amountMinor))}',
          onTap: () => context.go(AppRoutes.plan),
        ),
      if (weekday != null)
        _ShelfItem(
          key: const Key('for-you-weekday'),
          icon: Icons.calendar_today_outlined,
          title: '${_dayName(weekday.dearest)}s',
          line: 'Cost ${weekday.timesLabel} a ${_dayName(weekday.cheapest)}',
          onTap: () => context.go(AppRoutes.insights),
        ),
      if (goal != null)
        _ShelfItem(
          key: const Key('for-you-goal'),
          icon: Icons.flag_outlined,
          title: goal.name,
          line: '${(goal.progress * 100).floor()}% there',
          onTap: () => context.go(AppRoutes.goals),
        ),
    ];
    if (items.isEmpty) return const SizedBox.shrink();
    // Wider cards at larger text, so words are not broken.
    final width =
        156 * MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 1.7);
    return Column(
      key: const Key('home-for-you'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SectionLabel('For you'),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          clipBehavior: Clip.none,
          child: IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final (i, item) in items.indexed) ...[
                  if (i > 0) const SizedBox(width: 10),
                  SizedBox(width: width, child: item),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: Layout.cardGap),
      ],
    );
  }
}

/// `Friday` for [weekday], [DateTime.monday] to [DateTime.sunday].
String _dayName(int weekday) =>
    weekdayName(CalendarDate(2024, 1, 1).addDays(weekday - 1));

class _ShelfItem extends StatelessWidget {
  const _ShelfItem({
    required this.icon,
    required this.title,
    required this.line,
    required this.onTap,
    super.key,
  });

  final IconData icon;
  final String title;
  final String line;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Pressable(
      child: Card(
        margin: EdgeInsets.zero,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(icon, size: 22, color: theme.colorScheme.onSurface),
                const SizedBox(height: 10),
                Text(title, style: theme.textTheme.titleSmall),
                const SizedBox(height: 2),
                Text(
                  line,
                  style: theme.textTheme.bodySmall!.copyWith(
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
