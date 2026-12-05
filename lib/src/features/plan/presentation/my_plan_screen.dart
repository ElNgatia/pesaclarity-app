import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/money/money.dart';
import '../../../core/money/money_format.dart';
import '../../../core/time/clock.dart';
import '../../../domain/budget/my_plan.dart';
import '../../../domain/budget/until_next_money.dart';
import '../../../domain/enums.dart';
import '../../../domain/forecast/cash_flow_forecast.dart';
import '../../../domain/time/calendar.dart';
import '../../../domain/time/date_labels.dart';
import '../../../routing/app_routes.dart';
import '../../../shared/adaptive/adaptive.dart';
import '../../../shared/widgets/amounts_hidden.dart';
import '../../../shared/widgets/app_sheet.dart';
import '../../../shared/widgets/form_fields.dart';
import '../../../shared/widgets/hero_figure_card.dart';
import '../../../shared/widgets/states.dart';
import '../../../shared/widgets/value_tile.dart';
import '../../../theme/layout.dart';
import '../../income/application/income_providers.dart';
import '../../income/application/my_plan_providers.dart';
import '../application/budget_alert_providers.dart' show billsFocusProvider;
import '../application/plan_providers.dart' show planCategoriesProvider;

/// Plan › My plan: when money comes in, how long it must last, the daily
/// pace and what to protect first, with the daily amount they make.
class MyPlanScreen extends ConsumerWidget {
  const MyPlanScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final view = ref.watch(myPlanViewProvider);
    final settings = ref.watch(myPlanProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('My plan')),
      body: switch ((view, settings)) {
        (AsyncData(value: final v?), AsyncData(value: final s)) => _Body(v, s),
        (AsyncData(value: null), _) => const EmptyNote(
          'Add an account to make a plan.',
        ),
        (AsyncError(), _) || (_, AsyncError()) => ErrorView(
          'Your plan could not load.',
          onRetry: () {
            ref.invalidate(myPlanViewProvider);
            ref.invalidate(myPlanProvider);
          },
        ),
        _ => const LoadingView(),
      },
    );
  }
}

String _day(BuildContext context, CalendarDate date) => dayLabel(date);

/// [minor] in whole units, for a pace learnt as an average.
String _whole(BuildContext context, int minor) {
  final unit = Money.major(1).minorUnits;
  return shownMoney(context, (minor + unit ~/ 2) ~/ unit * unit);
}

/// A row's value with a chevron, so the row reads as one to tap.
Widget _value(String text) => Row(
  mainAxisSize: MainAxisSize.min,
  children: [Text(text), const Icon(Icons.chevron_right, size: 20)],
);

class _Body extends ConsumerWidget {
  const _Body(this.view, this.settings);

  final MyPlanView view;
  final MyPlanSettings settings;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final plan = view.plan;
    final money = view.moneyComesIn;
    final pace = settings.paceFrom(view.learntPace);
    final kinds =
        1 +
        settings.protectedCategoryIds.difference(view.billCategoryIds).length;

    return ListView(
      padding: const EdgeInsets.fromLTRB(
        Layout.gutter,
        8,
        Layout.gutter,
        Layout.screenBottom,
      ),
      children: [
        Card(
          child: Column(
            children: [
              ValueTile(
                key: const Key('my-plan-money'),
                title: const Text('Money comes in'),
                subtitle: Text(switch (money.source) {
                  MoneyComesInSource.planLine => '${money.name}',
                  MoneyComesInSource.rhythm => 'Learnt from messages',
                  MoneyComesInSource.rolling =>
                    'No fixed day: a week at a time',
                  MoneyComesInSource.none => 'Nothing expected soon',
                }),
                trailing: _value(
                  [
                    if (money.next case final next?) _day(context, next),
                    ?money.rhythm,
                  ].join(' · '),
                ),
                onTap: () {
                  if (money.source == MoneyComesInSource.planLine) {
                    // Payday is the date of an income line in Plan.
                    ref.read(billsFocusProvider.notifier).request();
                    context.go(AppRoutes.plan);
                  } else {
                    context.go(AppRoutes.incomeSources);
                  }
                },
              ),
              const Divider(height: 1),
              ValueTile(
                key: const Key('my-plan-until'),
                title: const Text('Make it last until'),
                subtitle: Text(
                  plan?.pickedLastDay ?? false
                      ? 'A date I pick'
                      : 'The day before money comes in',
                ),
                trailing: _value(
                  plan == null ? '' : _day(context, plan.lastDay),
                ),
                onTap: () => showAppSheet<void>(
                  context: context,
                  builder: (_) => const MyPlanUntilSheet(),
                ),
              ),
              const Divider(height: 1),
              ValueTile(
                key: const Key('my-plan-pace'),
                title: const Text('My daily pace'),
                subtitle: Text(
                  settings.ownPace == null
                      ? 'Learnt from my spending'
                      : 'Set by me',
                ),
                trailing: _value(_whole(context, dailyPaceMinor(pace))),
                onTap: () => showAppSheet<void>(
                  context: context,
                  builder: (_) => const MyPlanPaceSheet(),
                ),
              ),
              const Divider(height: 1),
              ValueTile(
                key: const Key('my-plan-protect'),
                title: const Text('Protect first'),
                subtitle: const Text('Set aside before the daily amount'),
                trailing: _value(kinds == 1 ? 'Bills' : '$kinds kinds'),
                onTap: () => showAppSheet<void>(
                  context: context,
                  builder: (_) => const MyPlanProtectSheet(),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: Layout.cardGap),
        if (plan != null) _Result(plan, paceMinor: dailyPaceMinor(pace)),
      ],
    );
  }
}

/// The daily amount the settings make.
class _Result extends StatelessWidget {
  const _Result(this.plan, {required this.paceMinor});

  final UntilNextMoney plan;
  final int paceMinor;

  @override
  Widget build(BuildContext context) {
    final protected = plan.billsMinor + plan.protectedMinor;
    final days = plan.days;
    final runsOut = plan.lastsUntil;
    return HeroFigureCard(
      key: const Key('my-plan-result'),
      label: 'You can spend a day',
      figure: shownMoney(context, plan.dailyMinor, withCurrency: true),
      caption: [
        '$days ${days == 1 ? 'day' : 'days'} to '
            '${_day(context, plan.lastDay)}, after '
            '${shownMoney(context, protected, withCurrency: true)} protected.',
        if (paceMinor > plan.dailyMinor &&
            runsOut != null &&
            runsOut.isBefore(plan.lastDay))
          "At your pace you'd run out on ${_day(context, runsOut)}.",
      ].join('\n'),
    );
  }
}

/// Make it last until: the day before money comes in, or a picked day.
class MyPlanUntilSheet extends ConsumerWidget {
  const MyPlanUntilSheet({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(myPlanProvider).value ?? const MyPlanSettings();
    final today = CalendarDate.local(ref.watch(clockProvider)());
    final picked = settings.lastDayOn(today);
    Future<void> save(MyPlanSettings next) async {
      await ref.read(myPlanProvider.notifier).save(next);
      if (context.mounted) Navigator.of(context).maybePop();
    }

    return SheetBody(
      title: 'Make it last until',
      subtitle: 'The plan spreads your money over these days.',
      children: [
        RadioGroup<PlanEnd>(
          groupValue: picked == null ? PlanEnd.beforeMoney : PlanEnd.pickedDate,
          onChanged: (end) async {
            if (end == PlanEnd.beforeMoney) {
              await save(settings.copyWith(end: PlanEnd.beforeMoney));
              return;
            }
            final chosen = await pickDay(
              context,
              initial: picked ?? today.addDays(7),
              first: today,
              last: today.addDays(365),
            );
            if (chosen == null) return;
            await save(
              settings.copyWith(end: PlanEnd.pickedDate, endDate: chosen),
            );
          },
          child: Column(
            children: [
              const RadioListTile<PlanEnd>(
                key: Key('my-plan-until-before'),
                value: PlanEnd.beforeMoney,
                title: Text('The day before money comes in'),
              ),
              RadioListTile<PlanEnd>(
                key: const Key('my-plan-until-date'),
                value: PlanEnd.pickedDate,
                title: const Text('A date I pick'),
                subtitle: picked == null ? null : Text(_day(context, picked)),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// My daily pace: learnt from spending, or set by the person.
class MyPlanPaceSheet extends ConsumerStatefulWidget {
  const MyPlanPaceSheet({super.key});

  @override
  ConsumerState<MyPlanPaceSheet> createState() => _MyPlanPaceSheetState();
}

class _MyPlanPaceSheetState extends ConsumerState<MyPlanPaceSheet> {
  final _form = GlobalKey<FormState>();
  late final MyPlanSettings _settings =
      ref.read(myPlanProvider).value ?? const MyPlanSettings();
  late PaceSource _source = _settings.ownPace == null
      ? PaceSource.learnt
      : PaceSource.own;
  late final _amount = TextEditingController(
    text: _settings.ownPaceMinor == null
        ? ''
        : formatMoney(Money(_settings.ownPaceMinor!), withCurrency: false),
  );

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    final own = _source == PaceSource.own
        ? AmountField.amountFrom(_amount.text)
        : _settings.ownPaceMinor;
    await ref
        .read(myPlanProvider.notifier)
        .save(
          MyPlanSettings(
            end: _settings.end,
            endDate: _settings.endDate,
            pace: _source,
            ownPaceMinor: own,
            protectedCategoryIds: _settings.protectedCategoryIds,
          ),
        );
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final learnt =
        ref.watch(myPlanViewProvider).value?.learntPace ??
        const SpendingPace(weekdayMinor: 0, weekendMinor: 0);
    final unit = Money.major(1).minorUnits;
    return SheetBody(
      title: 'My daily pace',
      subtitle: 'What you usually spend in a day, outside bills.',
      children: [
        Form(
          key: _form,
          child: RadioGroup<PaceSource>(
            groupValue: _source,
            onChanged: (value) => setState(() => _source = value!),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                RadioListTile<PaceSource>(
                  key: const Key('my-plan-pace-learnt'),
                  value: PaceSource.learnt,
                  title: const Text('Learnt from my spending'),
                  subtitle: Text(
                    'Weekdays ${_whole(context, learnt.weekdayMinor)} · '
                    'weekends ${_whole(context, learnt.weekendMinor)}',
                  ),
                  secondary: Text(_whole(context, dailyPaceMinor(learnt))),
                ),
                const RadioListTile<PaceSource>(
                  key: Key('my-plan-pace-own'),
                  value: PaceSource.own,
                  title: Text('Set my own'),
                  subtitle: Text('Runway and month-end use this'),
                ),
                if (_source == PaceSource.own)
                  AmountField(
                    key: const Key('my-plan-pace-amount'),
                    controller: _amount,
                    label: 'A day',
                    hint: '2,000',
                    validator: (minor) => minor % unit == 0
                        ? null
                        : 'Enter whole shillings, such as 2,000.',
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        FilledButton(
          key: const Key('my-plan-pace-save'),
          onPressed: _save,
          child: const Text('Save'),
        ),
      ],
    );
  }
}

/// Protect first: categories whose usual spend is set aside first.
class MyPlanProtectSheet extends ConsumerStatefulWidget {
  const MyPlanProtectSheet({super.key});

  @override
  ConsumerState<MyPlanProtectSheet> createState() => _MyPlanProtectSheetState();
}

class _MyPlanProtectSheetState extends ConsumerState<MyPlanProtectSheet> {
  /// Chips shown before "More".
  static const _shown = 8;

  late final MyPlanSettings _settings =
      ref.read(myPlanProvider).value ?? const MyPlanSettings();
  late final Set<int> _picked = {..._settings.protectedCategoryIds};
  bool _more = false;

  Future<void> _save() async {
    await ref
        .read(myPlanProvider.notifier)
        .save(_settings.copyWith(protectedCategoryIds: {..._picked}));
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final view = ref.watch(myPlanViewProvider).value;
    final usual = view?.usualDaily ?? const <int, int>{};
    final bills = view?.billCategoryIds ?? const <int>{};
    final categories = [
      for (final c
          in ref.watch(planCategoriesProvider).value ?? const <Never>[])
        if (c.type == CategoryType.expense &&
            c.parentId == null &&
            !bills.contains(c.id))
          c,
    ]..sort((a, b) => (usual[b.id] ?? 0).compareTo(usual[a.id] ?? 0));
    final shown = _more
        ? categories
        : [
            for (final (i, c) in categories.indexed)
              if (i < _shown || _picked.contains(c.id)) c,
          ];
    final plan = view?.plan;
    final picked = _picked.difference(bills);
    final protected = plan == null
        ? null
        : plan.billsMinor + protectedDailyMinor(usual, picked) * plan.days;

    return SheetBody(
      title: 'Protect first',
      subtitle:
          'Set aside before your daily amount is worked out. Bills in Plan '
          'are always protected.',
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            const FilterChip(
              key: Key('my-plan-protect-bills'),
              label: Text('Bills'),
              selected: true,
              onSelected: null,
            ),
            for (final c in shown)
              FilterChip(
                key: Key('my-plan-protect-${c.id}'),
                label: Text(c.name),
                selected: _picked.contains(c.id),
                onSelected: (on) => setState(
                  () => on ? _picked.add(c.id) : _picked.remove(c.id),
                ),
              ),
            if (!_more && shown.length < categories.length)
              ActionChip(
                avatar: const Icon(Icons.add),
                label: const Text('More'),
                onPressed: () => setState(() => _more = true),
              ),
          ],
        ),
        if (plan != null && protected != null) ...[
          const SizedBox(height: 16),
          ValueTile(
            key: const Key('my-plan-protected'),
            contentPadding: EdgeInsets.zero,
            title: Text('Protected to ${_day(context, plan.lastDay)}'),
            subtitle: Text(
              picked.isEmpty
                  ? 'Bills in Plan'
                  : 'Bills, and the rest at your usual amount',
            ),
            trailing: Text(shownMoney(context, protected, withCurrency: true)),
          ),
        ],
        const SizedBox(height: 16),
        FilledButton(
          key: const Key('my-plan-protect-save'),
          onPressed: _save,
          child: const Text('Save'),
        ),
      ],
    );
  }
}
