import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../data/repositories/app_settings_repository.dart';
import '../../../domain/budget/my_plan.dart';

/// My plan: how long the plan lasts, the daily pace and what is protected
/// first. Kept on the phone with the open space.
class MyPlanController extends AsyncNotifier<MyPlanSettings> {
  static const settingsKey = 'plan.myPlan';

  @override
  Future<MyPlanSettings> build() async => MyPlanSettings.fromJson(
    await ref.watch(appSettingsRepositoryProvider).readJson(settingsKey),
  );

  /// Saves [settings]; a failed write throws and changes nothing.
  Future<void> save(MyPlanSettings settings) async {
    await ref
        .read(appSettingsRepositoryProvider)
        .writeJson(settingsKey, settings.toJson());
    state = AsyncData(settings);
  }
}

final myPlanProvider = AsyncNotifierProvider<MyPlanController, MyPlanSettings>(
  MyPlanController.new,
);
