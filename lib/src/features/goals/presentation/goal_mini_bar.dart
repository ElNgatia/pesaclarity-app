import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/time/clock.dart';
import '../../../domain/time/calendar.dart';
import '../../../routing/app_routes.dart';
import '../../../shared/widgets/marks.dart';
import '../../../shared/widgets/pressable.dart';
import '../../../theme/pesa_colors.dart';
import '../../insights/application/patterns_providers.dart';
import 'goal_sheet.dart';

/// A slim bar just above the tabs with the goal furthest along and how far
/// it has come, as a player shows what is playing. Opens Goals; "Add"
/// opens the goal to put more in. Hidden when no goal is active.
class GoalMiniBar extends ConsumerWidget {
  const GoalMiniBar({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final goal = ref.watch(leadGoalProvider).value;
    if (goal == null) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final colors = PesaColors.of(context);
    final percent = (goal.progress * 100).floor();
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Pressable(
        child: Material(
          key: const Key('goal-mini-bar'),
          color: colors.floating,
          elevation: colors.floatingElevation,
          shadowColor: colors.shadow,
          borderRadius: BorderRadius.circular(16),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () => context.go(AppRoutes.goals),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 6, 6, 6),
                  child: Row(
                    children: [
                      Icon(
                        Icons.flag_outlined,
                        size: 20,
                        color: theme.colorScheme.onSurface,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          'Goal · ${goal.name} · $percent%',
                          style: theme.textTheme.bodyMedium,
                        ),
                      ),
                      AddButton(
                        tooltip: 'Add to ${goal.name}',
                        onPressed: () => showGoalSheet(
                          context,
                          today: CalendarDate.local(ref.read(clockProvider)()),
                          goal: goal,
                        ),
                      ),
                    ],
                  ),
                ),
                LinearProgressIndicator(
                  value: goal.progress,
                  minHeight: 3,
                  color: theme.colorScheme.primary,
                  backgroundColor: colors.border,
                  semanticsLabel: '${goal.name} progress',
                  semanticsValue: '$percent%',
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
