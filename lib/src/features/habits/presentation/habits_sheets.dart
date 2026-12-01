import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../domain/habits/week_check_in.dart';
import '../../../routing/app_routes.dart';
import '../../../shared/widgets/amounts_hidden.dart';
import '../../../shared/widgets/app_sheet.dart';
import '../../../theme/layout.dart';
import '../../../theme/pesa_colors.dart';
import '../../insights/application/insights_providers.dart';
import 'habits_text.dart';

/// Opens the Sunday check-in.
Future<void> showWeekCheckInSheet(BuildContext context, WeekCheckIn week) =>
    showAppSheet<void>(
      context: context,
      builder: (context) =>
          AmountsHiddenScope(child: WeekCheckInSheet(week: week)),
    );

/// The week in three plain lines: what changed, one thing that went well
/// and one suggestion for next week, worked out on the phone.
class WeekCheckInSheet extends ConsumerWidget {
  const WeekCheckInSheet({required this.week, super.key});

  final WeekCheckIn week;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final colors = PesaColors.of(context);
    final names = ref.watch(categoryNamesProvider).value ?? const {};
    String money(int minor) => shownMoney(context, minor);
    Widget line(String heading, String body, String key) => Padding(
      key: Key(key),
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            heading,
            style: theme.textTheme.bodySmall!.copyWith(color: colors.textMuted),
          ),
          const SizedBox(height: 2),
          Text(body, style: theme.textTheme.bodyLarge),
        ],
      ),
    );

    return SheetBody(
      title: HabitsText.weekTitle,
      subtitle: HabitsText.weekRange(week.start, week.end),
      children: [
        Card(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              line(
                HabitsText.whatChanged,
                HabitsText.changed(week, money, names),
                'check-in-changed',
              ),
              const Divider(height: 1),
              line(
                HabitsText.wentWell,
                HabitsText.wentWellLine(week, money, names),
                'check-in-went-well',
              ),
              const Divider(height: 1),
              line(
                HabitsText.nextWeek,
                HabitsText.nextWeekLine(week, money, names),
                'check-in-next-week',
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        Text(
          HabitsText.workedOut,
          style: theme.textTheme.bodySmall!.copyWith(color: colors.textMuted),
        ),
        const SizedBox(height: 16),
        Row(
          children: [
            Expanded(
              child: OutlinedButton(
                key: const Key('check-in-insights'),
                onPressed: () {
                  final router = GoRouter.of(context);
                  Navigator.pop(context);
                  router.go(AppRoutes.insights);
                },
                child: const Text(HabitsText.seeInsights),
              ),
            ),
            const SizedBox(width: Layout.cardGap),
            Expanded(
              child: FilledButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Done'),
              ),
            ),
          ],
        ),
      ],
    );
  }
}
