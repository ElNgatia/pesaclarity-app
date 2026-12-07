import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/time/clock.dart';
import '../../../domain/time/calendar.dart';
import '../../../routing/app_routes.dart';
import '../../../shared/widgets/marks.dart';
import '../../../shared/widgets/pressable.dart';
import '../../../theme/layout.dart';
import '../../../theme/pesa_colors.dart';
import '../../insights/application/patterns_providers.dart';
import '../application/goal_mini_bar_providers.dart';
import 'goal_sheet.dart';

/// A slim bar just above the tabs with the goal furthest along and how far
/// it has come, as a player shows what is playing. Opens Goals; "Add"
/// opens the goal to put more in. Hidden when no goal is active, and when
/// the person closed it (the x, or a swipe) for the goal that leads now.
class GoalMiniBar extends ConsumerWidget {
  const GoalMiniBar({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final goal = ref.watch(leadGoalProvider).value;
    if (goal == null) return const SizedBox.shrink();
    final hidden = ref.watch(goalMiniBarHiddenProvider);
    // Until the setting has loaded, as when closed, so it does not flash.
    if (!hidden.hasValue || hidden.value == goal.id) {
      return const SizedBox.shrink();
    }
    void close() => ref.read(goalMiniBarHiddenProvider.notifier).hide(goal.id);
    final theme = Theme.of(context);
    final colors = PesaColors.of(context);
    final percent = (goal.progress * 100).floor();
    final large = MediaQuery.textScalerOf(context).scale(10) > 15;
    void add() => showGoalSheet(
      context,
      today: CalendarDate.local(ref.read(clockProvider)()),
      goal: goal,
    );
    return Dismissible(
      key: ValueKey('goal-mini-bar-${goal.id}'),
      onDismissed: (_) => close(),
      child: Padding(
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
                            // One line: at large text on a narrow phone the
                            // name ends in "..." rather than breaking a word.
                            maxLines: 1,
                            softWrap: false,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodyMedium,
                          ),
                        ),
                        // At large text "+ Add" becomes a round +.
                        if (large)
                          StepButton(
                            icon: Icons.add,
                            tooltip: 'Add to ${goal.name}',
                            onPressed: add,
                          )
                        else
                          AddButton(
                            tooltip: 'Add to ${goal.name}',
                            onPressed: add,
                          ),
                        IconButton(
                          key: const Key('goal-mini-bar-close'),
                          tooltip: 'Hide goal bar',
                          icon: const Icon(Icons.close, size: 20),
                          onPressed: close,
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
      ),
    );
  }
}

/// On Goals, while the person has closed [GoalMiniBar]: puts it back above
/// the tabs. Nothing otherwise.
class GoalMiniBarShowAgain extends ConsumerWidget {
  const GoalMiniBarShowAgain({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final goal = ref.watch(leadGoalProvider).value;
    final hidden = ref.watch(goalMiniBarHiddenProvider).value;
    if (goal == null || hidden != goal.id) return const SizedBox.shrink();
    return Align(
      alignment: Alignment.centerLeft,
      child: Padding(
        padding: const EdgeInsets.only(bottom: Layout.cardGap),
        child: PillButton(
          key: const Key('goal-mini-bar-show'),
          label: 'Show above the tabs',
          icon: Icons.flag_outlined,
          onPressed: () => ref.read(goalMiniBarHiddenProvider.notifier).show(),
        ),
      ),
    );
  }
}
