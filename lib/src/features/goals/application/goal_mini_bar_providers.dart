import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../data/repositories/app_settings_repository.dart';

/// The goal whose bar above the tabs the person closed, or null when none
/// is. Kept in the space's settings. The bar stays away only while that
/// goal leads: a new goal out in front brings it back, and "Show above the
/// tabs" on Goals brings it back at once.
class GoalMiniBarHiddenController extends AsyncNotifier<int?> {
  static const settingsKey = 'goals.miniBarHidden';

  @override
  Future<int?> build() async {
    final json = await ref
        .watch(appSettingsRepositoryProvider)
        .readJson(settingsKey);
    return switch (json?['goalId']) {
      final int id => id,
      _ => null,
    };
  }

  Future<void> _save(int? goalId) async {
    await ref.read(appSettingsRepositoryProvider).writeJson(settingsKey, {
      'goalId': goalId,
    });
    state = AsyncData(goalId);
  }

  /// Closes the bar while [goalId] leads.
  Future<void> hide(int goalId) => _save(goalId);

  /// Shows the bar again.
  Future<void> show() => _save(null);
}

final goalMiniBarHiddenProvider =
    AsyncNotifierProvider<GoalMiniBarHiddenController, int?>(
      GoalMiniBarHiddenController.new,
    );
