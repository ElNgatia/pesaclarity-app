import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../data/repositories/goals_repository.dart';
import '../../../domain/goals/savings_goal.dart';
import '../../../domain/time/calendar.dart';

/// What the person does with a savings goal. Each is the repository's own
/// step (see [GoalsRepository]); the screens ask for it here, and reload
/// with `refreshGoals` after.
class GoalActions {
  GoalActions(this._ref);

  final Ref _ref;

  GoalsRepository get _repo => _ref.read(goalsRepositoryProvider);

  /// Adds a goal; its id.
  Future<int> add({
    required String name,
    required int targetMinor,
    int savedMinor = 0,
    CalendarDate? targetDate,
  }) => _repo.add(
    name: name,
    targetMinor: targetMinor,
    savedMinor: savedMinor,
    targetDate: targetDate,
  );

  /// Saves [goal]'s name, target, savings and date.
  Future<void> update(SavingsGoal goal) => _repo.update(goal);

  /// Keeps [goalId]'s money in savings pocket [pocketId], or in none.
  Future<void> setPocket(int goalId, int? pocketId) =>
      _repo.setPocket(goalId, pocketId);

  /// Deletes the goal.
  Future<void> remove(int goalId) => _repo.remove(goalId);
}

final goalActionsProvider = Provider<GoalActions>(GoalActions.new);
