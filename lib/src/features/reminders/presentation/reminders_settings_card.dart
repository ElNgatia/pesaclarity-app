import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../domain/reminders/daily_amount_reminders.dart';
import '../../../domain/reminders/reminder_settings.dart';
import '../../../shared/adaptive/adaptive.dart';
import '../../../shared/widgets/choice_menu.dart';
import '../../../shared/widgets/sections.dart';
import '../../../shared/widgets/states.dart';
import '../application/reminders_controller.dart';
import 'budget_share.dart';

/// The Reminders section of Profile: what to be reminded about, how early,
/// and when the daily safe-to-spend notification shows.
class RemindersSettingsCard extends ConsumerWidget {
  const RemindersSettingsCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(remindersControllerProvider).value;
    final controller = ref.read(remindersControllerProvider.notifier);

    void set(ReminderSettings Function(ReminderSettings) update) =>
        controller.change(update);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SectionLabel('Reminders'),
        Card(
          child: Column(
            children: [
              SwitchListTile.adaptive(
                title: const Text('Reminders'),
                subtitle: const Text(
                  'Notifications from this phone before money is due',
                ),
                value: settings?.enabled ?? false,
                onChanged: settings == null
                    ? null
                    : (on) => _setEnabled(context, ref, on),
              ),
              if (settings != null && settings.enabled) ...[
                const Divider(height: 1),
                SwitchListTile.adaptive(
                  title: const Text('Bills'),
                  subtitle: const Text('Unpaid bills in your plan'),
                  value: settings.bills,
                  onChanged: (on) => set((s) => s.copyWith(bills: on)),
                ),
                const Divider(height: 1),
                SwitchListTile.adaptive(
                  title: const Text('Card charges'),
                  subtitle: const Text('Charges that repeat every month'),
                  value: settings.cardCharges,
                  onChanged: (on) => set((s) => s.copyWith(cardCharges: on)),
                ),
                const Divider(height: 1),
                SwitchListTile.adaptive(
                  title: const Text('Payday'),
                  subtitle: const Text('A nudge to split your pay'),
                  value: settings.payday,
                  onChanged: (on) => set((s) => s.copyWith(payday: on)),
                ),
                const Divider(height: 1),
                ChoiceTile<int>(
                  title: const Text('Remind me'),
                  trailing: ChoiceMenu<int>(
                    key: const Key('reminders-lead-days'),
                    name: 'Remind me',
                    options: [
                      for (final option in ReminderSettings.leadDayChoices)
                        (option, leadDaysLabel(option)),
                    ],
                    value: settings.leadDays,
                    itemKey: (days) => Key('lead-days-$days'),
                    onChanged: (days) => set((s) => s.copyWith(leadDays: days)),
                  ),
                ),
                const Divider(height: 1),
                SwitchListTile.adaptive(
                  title: const Text('Daily safe-to-spend'),
                  subtitle: const Text('What you can spend today'),
                  value: settings.dailySafeToSpend,
                  onChanged: (on) =>
                      set((s) => s.copyWith(dailySafeToSpend: on)),
                ),
                if (settings.dailySafeToSpend) ...[
                  const Divider(height: 1),
                  ListTile(
                    title: const Text('Daily at'),
                    trailing: Text(
                      _timeOf(settings.dailyMinuteOfDay).format(context),
                    ),
                    onTap: () =>
                        _pickTime(context, ref, settings.dailyMinuteOfDay),
                  ),
                ],
              ],
            ],
          ),
        ),
        if (settings != null && settings.enabled)
          _DailyAmountSection(settings.dailyAmount, set),
        if (settings != null) _BudgetAlertsSection(settings, set),
      ],
    );
  }

  Future<void> _setEnabled(BuildContext context, WidgetRef ref, bool on) async {
    final done = await ref
        .read(remindersControllerProvider.notifier)
        .setEnabled(on);
    if (!done && context.mounted) {
      showNote(
        context,
        'Allow notifications for Pesa Clarity in phone settings to get '
        'reminders.',
      );
    }
  }

  Future<void> _pickTime(
    BuildContext context,
    WidgetRef ref,
    int current,
  ) async {
    final picked = await pickTime(
      context,
      initialTime: _timeOf(current),
      helpText: 'Daily safe-to-spend at',
    );
    if (picked != null) {
      await ref
          .read(remindersControllerProvider.notifier)
          .change(
            (s) =>
                s.copyWith(dailyMinuteOfDay: picked.hour * 60 + picked.minute),
          );
    }
  }

  static TimeOfDay _timeOf(int minuteOfDay) =>
      TimeOfDay(hour: minuteOfDay ~/ 60, minute: minuteOfDay % 60);
}

/// Your daily amount: the morning amount, the evening reminder when it
/// helps, milestones, quiet hours and amounts on the lock screen. Each is
/// off until turned on.
class _DailyAmountSection extends StatelessWidget {
  const _DailyAmountSection(this.daily, this.set);

  final DailyAmountReminders daily;
  final void Function(ReminderSettings Function(ReminderSettings)) set;

  void _change(DailyAmountReminders Function(DailyAmountReminders) update) =>
      set((s) => s.copyWith(dailyAmount: update(s.dailyAmount)));

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    String time(int minute) =>
        RemindersSettingsCard._timeOf(minute).format(context);
    Future<void> pick(
      String help,
      int current,
      DailyAmountReminders Function(DailyAmountReminders, int) update,
    ) async {
      final picked = await pickTime(
        context,
        initialTime: RemindersSettingsCard._timeOf(current),
        helpText: help,
      );
      if (picked != null) {
        _change((d) => update(d, picked.hour * 60 + picked.minute));
      }
    }

    Widget at(String key, String help, int minute, void Function() onTap) =>
        ListTile(
          key: Key(key),
          contentPadding: const EdgeInsets.only(left: 32, right: 16),
          title: const Text('At'),
          trailing: Text(time(minute), style: theme.textTheme.titleSmall),
          onTap: onTap,
        );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SectionLabel('Your daily amount'),
        Card(
          child: Column(
            children: [
              SwitchListTile.adaptive(
                key: const Key('daily-morning'),
                title: const Text('Morning'),
                subtitle: const Text("Today's amount"),
                value: daily.morning,
                onChanged: (on) => _change((d) => d.copyWith(morning: on)),
              ),
              if (daily.morning)
                at(
                  'daily-morning-at',
                  'Morning at',
                  daily.morningMinute,
                  () => pick(
                    'Morning at',
                    daily.morningMinute,
                    (d, m) => d.copyWith(morningMinute: m),
                  ),
                ),
              const Divider(height: 1),
              SwitchListTile.adaptive(
                key: const Key('daily-evening'),
                title: const Text('Evening, when it helps'),
                subtitle: const Text('Only on days near or over the amount'),
                value: daily.evening,
                onChanged: (on) => _change((d) => d.copyWith(evening: on)),
              ),
              if (daily.evening || daily.everyEvening)
                at(
                  'daily-evening-at',
                  'Evening at',
                  daily.eveningMinute,
                  () => pick(
                    'Evening at',
                    daily.eveningMinute,
                    (d, m) => d.copyWith(eveningMinute: m),
                  ),
                ),
              const Divider(height: 1),
              SwitchListTile.adaptive(
                key: const Key('daily-every-evening'),
                title: const Text('Every evening'),
                subtitle: const Text('Also on days that are fine'),
                value: daily.everyEvening,
                onChanged: (on) => _change((d) => d.copyWith(everyEvening: on)),
              ),
              const Divider(height: 1),
              SwitchListTile.adaptive(
                key: const Key('daily-milestones'),
                title: const Text('Milestones'),
                subtitle: const Text('7, 14, 30 and 100 days in a row'),
                value: daily.milestones,
                onChanged: (on) => _change((d) => d.copyWith(milestones: on)),
              ),
            ],
          ),
        ),
        const SectionLabel('Quiet and private'),
        Card(
          child: Column(
            children: [
              ListTile(
                key: const Key('daily-quiet'),
                title: const Text('Quiet hours'),
                trailing: Text(
                  '${time(daily.quietFrom)} – ${time(daily.quietTo)}',
                  style: theme.textTheme.titleSmall,
                ),
                onTap: () async {
                  await pick(
                    'Quiet from',
                    daily.quietFrom,
                    (d, m) => d.copyWith(quietFrom: m),
                  );
                  if (!context.mounted) return;
                  await pick(
                    'Quiet until',
                    daily.quietTo,
                    (d, m) => d.copyWith(quietTo: m),
                  );
                },
              ),
              const Divider(height: 1),
              SwitchListTile.adaptive(
                key: const Key('daily-amounts-lock-screen'),
                title: const Text('Amounts on lock screen'),
                subtitle: const Text('Off: "$privateDailyAmountText"'),
                value: daily.amountsOnLockScreen,
                onChanged: (on) =>
                    _change((d) => d.copyWith(amountsOnLockScreen: on)),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
          child: Text(
            'All made on this phone; nothing comes from a server. Do not '
            'disturb is respected.',
            style: theme.textTheme.bodySmall,
          ),
        ),
      ],
    );
  }
}

/// Budget alerts: when a Plan category nears its plan. The card in Plan and
/// on Home follows this switch; notifications also need Reminders on.
class _BudgetAlertsSection extends StatelessWidget {
  const _BudgetAlertsSection(this.settings, this.set);

  final ReminderSettings settings;
  final void Function(ReminderSettings Function(ReminderSettings)) set;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final percent = settings.budgetAlertPercent;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SectionLabel('Budget alerts'),
        Card(
          child: Column(
            children: [
              SwitchListTile.adaptive(
                key: const Key('budget-alerts'),
                title: const Text('Budget alerts'),
                subtitle: const Text('When a Plan category nears its plan'),
                value: settings.budgetAlerts,
                onChanged: (on) => set((s) => s.copyWith(budgetAlerts: on)),
              ),
              if (settings.budgetAlerts) ...[
                const Divider(height: 1),
                ChoiceTile<int>(
                  title: const Text('Warn me at'),
                  trailing: shareMenu(
                    context,
                    key: const Key('budget-alert-share'),
                    options: shareChoices(percent),
                    value: percent,
                    shownAs: (p) => '$p%',
                    onChanged: (p) =>
                        set((s) => s.copyWith(budgetAlertPercent: p)),
                  ),
                ),
                const Divider(height: 1),
                SwitchListTile.adaptive(
                  title: const Text('Again when over'),
                  subtitle: const Text('One more alert when it passes 100%'),
                  value: settings.budgetAlertAgainWhenOver,
                  onChanged: (on) =>
                      set((s) => s.copyWith(budgetAlertAgainWhenOver: on)),
                ),
                const Divider(height: 1),
                SwitchListTile.adaptive(
                  key: const Key('budget-alert-amounts'),
                  title: const Text('Amounts on lock screen'),
                  subtitle: const Text(
                    'Off: names the category and the share only',
                  ),
                  value: settings.budgetAlertAmountsOnLockScreen,
                  onChanged: (on) => set(
                    (s) => s.copyWith(budgetAlertAmountsOnLockScreen: on),
                  ),
                ),
              ],
            ],
          ),
        ),
        if (settings.budgetAlerts)
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
            child: Text(
              'A category can have its own share: tap it in Plan.',
              style: theme.textTheme.bodySmall,
            ),
          ),
      ],
    );
  }
}
