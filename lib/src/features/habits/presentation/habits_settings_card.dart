import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../domain/habits/habit_settings.dart';
import '../../../domain/habits/no_spend_days.dart';
import '../../../shared/widgets/choice_menu.dart';
import '../../../shared/widgets/form_fields.dart';
import '../../../shared/widgets/sections.dart';
import '../../../theme/pesa_colors.dart';
import '../../reminders/application/reminders_controller.dart';
import '../../settings/application/week_start_provider.dart';
import '../application/habits_providers.dart';
import 'habits_text.dart';

/// Profile › Habits: the no-spend card and the Sunday check-in on Home,
/// each with its own switch, and when the check-in notification comes.
class HabitsSettingsCard extends ConsumerWidget {
  const HabitsSettingsCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(habitSettingsProvider).value;
    final remindersOn =
        ref.watch(remindersControllerProvider).value?.enabled ?? false;
    final theme = Theme.of(context);
    void set(HabitSettings Function(HabitSettings) update) =>
        ref.read(habitSettingsProvider.notifier).change(update);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SectionLabel(HabitsText.habits),
        Card(
          child: Column(
            children: [
              SwitchListTile.adaptive(
                key: const Key('habits-no-spend'),
                title: const Text(HabitsText.noSpendSetting),
                subtitle: const Text(HabitsText.noSpendSettingDetail),
                value: settings?.noSpendOnHome ?? true,
                onChanged: settings == null
                    ? null
                    : (on) => set((s) => s.copyWith(noSpendOnHome: on)),
              ),
              const Divider(height: 1),
              _SmallCashTile(settings: settings, onChanged: set),
              const Divider(height: 1),
              SwitchListTile.adaptive(
                key: const Key('habits-check-in'),
                title: const Text(HabitsText.checkInSetting),
                subtitle: const Text(HabitsText.checkInSettingDetail),
                value: settings?.sundayCheckIn ?? true,
                onChanged: settings == null
                    ? null
                    : (on) => set((s) => s.copyWith(sundayCheckIn: on)),
              ),
              if (settings != null && settings.sundayCheckIn) ...[
                const Divider(height: 1),
                ChoiceTile<int?>(
                  title: const Text(HabitsText.notifyMe),
                  subtitle: remindersOn
                      ? null
                      : const Text(HabitsText.notifyNeedsReminders),
                  trailing: ChoiceMenu<int?>(
                    key: const Key('habits-notify'),
                    name: HabitsText.notifyMe,
                    options: [
                      for (final minute in HabitSettings.notifyChoices)
                        (
                          minute,
                          notifyLabel(
                            minute,
                            weekStartsOn: ref.watch(weekStartsOnProvider),
                          ),
                        ),
                    ],
                    value: settings.notifyMinuteOfDay,
                    itemKey: (minute) =>
                        Key('habits-notify-${minute ?? 'off'}'),
                    onChanged: (minute) =>
                        set((s) => s.copyWith(notifyMinuteOfDay: () => minute)),
                  ),
                ),
              ],
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
          child: Text(
            HabitsText.settingsFooter,
            style: theme.textTheme.bodySmall!.copyWith(
              color: PesaColors.of(context).textMuted,
            ),
          ),
        ),
      ],
    );
  }
}

/// Cash under the chosen amount does not break a no-spend day: Off, a few
/// amounts, or one the person types in whole KES.
class _SmallCashTile extends StatelessWidget {
  const _SmallCashTile({required this.settings, required this.onChanged});

  final HabitSettings? settings;
  final void Function(HabitSettings Function(HabitSettings)) onChanged;

  /// Stands for Custom… in the menu.
  static const _custom = -1;

  @override
  Widget build(BuildContext context) {
    final value = settings?.smallCashMinor ?? defaultSmallCashMinor;
    final choices = [
      ...HabitSettings.smallCashChoices,
      if (!HabitSettings.smallCashChoices.contains(value)) value,
    ]..sort();
    return ChoiceTile<int>(
      title: const Text(HabitsText.smallCashSetting),
      subtitle: Text(HabitsText.smallCashDetail(value)),
      trailing: ChoiceMenu<int>(
        key: const Key('habits-small-cash'),
        name: HabitsText.smallCashSetting,
        options: [
          for (final minor in choices)
            (minor, HabitsText.smallCashLabel(minor)),
          (_custom, HabitsText.smallCashCustom),
        ],
        value: value,
        itemKey: (minor) => Key('habits-small-cash-$minor'),
        onChanged: (minor) async {
          if (settings == null) return;
          final next = minor == _custom ? await _enter(context, value) : minor;
          if (next != null) onChanged((s) => s.copyWith(smallCashMinor: next));
        },
      ),
    );
  }

  Future<int?> _enter(BuildContext context, int current) {
    final controller = TextEditingController(
      text: current > 0 ? '${current ~/ 100}' : '',
    );
    final form = GlobalKey<FormState>();
    return showDialog<int>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text(HabitsText.smallCashSetting),
        content: Form(
          key: form,
          child: AmountField(
            key: const Key('habits-small-cash-amount'),
            controller: controller,
            label: HabitsText.smallCashEnter,
            allowZero: true,
            requireAmount: true,
            autofocus: true,
            validator: (minor) =>
                minor % 100 == 0 ? null : HabitsText.smallCashWhole,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text(HabitsText.cancel),
          ),
          TextButton(
            key: const Key('habits-small-cash-save'),
            onPressed: () {
              if (!form.currentState!.validate()) return;
              Navigator.pop(context, AmountField.amountFrom(controller.text));
            },
            child: const Text(HabitsText.save),
          ),
        ],
      ),
    );
  }
}
