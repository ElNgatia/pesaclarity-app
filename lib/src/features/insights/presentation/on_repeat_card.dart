import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../domain/insights/spending_patterns.dart';
import '../../../domain/ledger/activity_feed.dart';
import '../../../domain/time/date_formats.dart';
import '../../../routing/app_routes.dart';
import '../../../shared/widgets/amounts_hidden.dart';
import '../../../shared/widgets/marks.dart';
import '../../../shared/widgets/sections.dart';
import '../../../theme/layout.dart';
import '../application/patterns_providers.dart';

/// "On repeat · November": last month's regular payees and creeping
/// habits, such as a subscription paid every month ("Still using?") or
/// rides up from 6 to 14. Each opens that month's spending in Activity.
class OnRepeatSection extends ConsumerWidget {
  const OnRepeatSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final found = ref.watch(onRepeatProvider).value;
    if (found == null || found.$2.isEmpty) return const SizedBox.shrink();
    final (month, payees) = found;
    final open = ActivityFilter(
      type: ActivityType.spending,
      from: month.firstDay,
      to: month.lastDay,
    );
    return Column(
      key: const Key('insights-on-repeat'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionTitle('On repeat · ${monthName(month)}'),
        Card(
          child: Column(
            children: [
              for (final (i, p) in payees.indexed) ...[
                if (i > 0) const Divider(height: 1),
                ListTile(
                  key: Key('on-repeat-$i'),
                  leading: InitialsBadge(initialsOf(p.name)),
                  title: Text(p.name),
                  subtitle: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(repeatLine(p)),
                      if (p.isRegular)
                        const Padding(
                          padding: EdgeInsets.only(top: 4),
                          child: Tag('Still using?', tone: Tone.warning),
                        ),
                    ],
                  ),
                  trailing: p.isRegular
                      ? null
                      : Text(shownMoney(context, p.totalMinor)),
                  onTap: () => context.go(AppRoutes.activityWith(open)),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: Layout.cardGap),
      ],
    );
  }
}

/// "Every month since March", "14 payments · up from 6" or "18 payments".
String repeatLine(RepeatPayee p) {
  if (p.monthlySince case final since?) {
    return 'Every month since ${monthName(since)}';
  }
  final times = '${p.count} payments';
  return p.isUp ? '$times · up from ${p.previousCount}' : times;
}
