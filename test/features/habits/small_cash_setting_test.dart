import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pesaclarity/src/data/repositories/app_settings_repository.dart';
import 'package:pesaclarity/src/domain/habits/habit_settings.dart';
import 'package:pesaclarity/src/domain/habits/no_spend_days.dart';
import 'package:pesaclarity/src/features/habits/application/habits_providers.dart';
import 'package:pesaclarity/src/features/reminders/application/reminders_controller.dart';

class _MemorySettings implements AppSettingsRepository {
  final values = <String, Map<String, Object?>>{};

  @override
  Future<Map<String, Object?>?> readJson(String key) async => values[key];

  @override
  Future<void> writeJson(String key, Map<String, Object?> value) async =>
      values[key] = value;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _NoSync extends ReminderSync {
  _NoSync(super.ref);

  @override
  Future<void> sync() async {}
}

void main() {
  ProviderContainer container(_MemorySettings settings) {
    final c = ProviderContainer(
      overrides: [
        appSettingsRepositoryProvider.overrideWithValue(settings),
        reminderSyncProvider.overrideWith(_NoSync.new),
      ],
    );
    addTearDown(c.dispose);
    return c;
  }

  test('small cash defaults to KES 100', () async {
    final c = container(_MemorySettings());
    expect(await c.read(smallCashMinorProvider.future), defaultSmallCashMinor);
  });

  test('a change is kept on the phone and read back', () async {
    final settings = _MemorySettings();
    final c = container(settings);
    final sub = c.listen(smallCashMinorProvider, (_, _) {});
    addTearDown(sub.close);
    await c.read(habitSettingsProvider.future);
    await c
        .read(habitSettingsProvider.notifier)
        .change((s) => s.copyWith(smallCashMinor: 0));
    expect(await c.read(smallCashMinorProvider.future), 0);
    expect(
      settings.values[HabitSettingsController.settingsKey]!['smallCashMinor'],
      0,
    );
    final again = container(settings);
    expect(await again.read(smallCashMinorProvider.future), 0);
  });

  test('a bad stored value falls back to the default', () {
    expect(
      HabitSettings.fromJson({'smallCashMinor': -5}).smallCashMinor,
      defaultSmallCashMinor,
    );
    expect(
      HabitSettings.fromJson({'smallCashMinor': 25000}).smallCashMinor,
      25000,
    );
  });
}
