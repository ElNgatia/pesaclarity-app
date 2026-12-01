import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/time/clock.dart';
import '../../../domain/forecast/cash_flow_forecast.dart';
import '../../../domain/ledger/activity_feed.dart';
import '../../../domain/time/calendar.dart';
import '../../../routing/app_routes.dart';
import '../../../shared/widgets/amounts_hidden.dart';
import '../../../shared/widgets/figures.dart';
import '../../../theme/layout.dart';
import '../../../theme/pesa_colors.dart';
import '../../balances/application/balances_providers.dart';
import '../../balances/presentation/balance_warning.dart';
import '../../balances/presentation/on_hand_sheet.dart';
import '../../currency/application/currency_controller.dart';
import '../../goals/presentation/goals_aside_text.dart';
import '../../spaces/application/money_between_spaces_providers.dart';
import '../application/cash_flow_forecast_provider.dart';
import '../application/home_safe_provider.dart';

/// Every other amount: a plain number in the base currency.
String _plain(BuildContext context, int minor) => shownMoney(context, minor);

/// Insights › Your month: On hand or what is left this month, the runway
/// at this pace and the month-end forecast. Safe to spend stays on Home and
/// the health index on Insights.
class MoreThisMonthScreen extends ConsumerWidget {
  const MoreThisMonthScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final today = CalendarDate.local(ref.watch(clockProvider)());
    final safe = ref.watch(homeSafeProvider);
    final safeToSpend = safe.monthly;
    final untilNext = safe.untilNext;
    final forecast = ref.watch(cashFlowForecastProvider).value;
    // How much of On hand is another space's (decision 0027).
    final heldBy = untilNext == null
        ? null
        : ref.watch(moneyBetweenSpacesProvider).value?.heldBySpace;
    final held = heldBy == null || heldBy.isEmpty
        ? null
        : heldLine(
            heldBy,
            ref.watch(spaceNamesProvider),
            (minor) => shownMoney(context, minor, withCurrency: true),
          );
    // What goals kept aside take off On hand (see GoalsAside).
    final onHandParts = ref.watch(onHandProvider).value;
    final goalsWanted = onHandParts?.goalsWantedMinor ?? 0;
    final goalsAside = onHandParts?.goalsAsideMinor ?? 0;
    final goalsNote = goalsWanted <= 0
        ? null
        : goalsAside < goalsWanted
        ? GoalsAsideText.stillAside(
            _plain(context, goalsAside),
            _plain(context, goalsWanted),
          )
        : GoalsAsideText.setAsideLine(_plain(context, goalsWanted));
    final currency = ref.watch(currencyControllerProvider).value;
    final now = ref.watch(clockProvider)();
    // The second currency under the main figure, when there is a rate.
    String? second(int minor) {
      final money = currency?.inSecondary(minor, now);
      if (money == null) return null;
      final shown = shownMoney(
        context,
        money.minorUnits,
        currency: money.currency,
        withCurrency: true,
      );
      return '≈ $shown';
    }

    void openActivity(ActivityFilter filter) =>
        context.go(AppRoutes.activityWith(filter));
    final thisMonth = ActivityFilter(from: today.yearMonth.firstDay, to: today);
    final paceWindow = ActivityFilter(
      type: ActivityType.spending,
      from: today.addDays(-paceWindowDays),
      to: today,
    );

    return Scaffold(
      appBar: AppBar(
        title: const Text('Your month'),
        actions: const [AmountsEye(), SizedBox(width: 8)],
      ),
      body: AmountsHiddenScope(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
          children: [
            const BalanceWarningLine(),
            const SizedBox(height: 12),
            FigureRow(
              children: [
                if (untilNext != null)
                  FigureTile(
                    key: const Key('home-on-hand'),
                    label: 'On hand',
                    value: _plain(context, untilNext.onHandMinor),
                    note: held == null && goalsNote == null
                        ? second(untilNext.onHandMinor)
                        : [?held, ?goalsNote].join(' · '),
                    belowZero: untilNext.onHandMinor < 0,
                    onTap: () => showOnHandSheet(context),
                  )
                else if (safeToSpend == null)
                  FigureTile(
                    label: 'Left this month',
                    value: 'Soon',
                    note: 'Shows once Plan has a day-to-day budget',
                    onTap: () => context.go(AppRoutes.plan),
                  )
                else
                  FigureTile(
                    label: safeToSpend.payCycle
                        ? 'Left this pay cycle'
                        : 'Left this month',
                    value: _plain(context, safeToSpend.leftThisMonthMinor),
                    belowZero: safeToSpend.leftThisMonthMinor < 0,
                    onTap: () => openActivity(
                      ActivityFilter(
                        from: safeToSpend.periodFirst ?? thisMonth.from,
                        to: today,
                        type: ActivityType.dayToDay,
                      ),
                    ),
                  ),
                if (_runwayLabel(forecast) case final runway?)
                  FigureTile(
                    label: 'Runway at this pace',
                    value: runway,
                    onTap: () => openActivity(paceWindow),
                  )
                else
                  const FigureTile(
                    label: 'Runway at this pace',
                    value: 'Soon',
                    note: 'Shows after two weeks of records',
                  ),
              ],
            ),
            if (untilNext == null && safeToSpend == null)
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton(
                  key: const Key('month-open-plan'),
                  onPressed: () => context.go(AppRoutes.plan),
                  child: const Text('Open Plan'),
                ),
              ),
            if (forecast != null) ...[
              const SizedBox(height: 12),
              _ForecastCard(forecast, onTap: () => openActivity(paceWindow)),
            ],
          ],
        ),
      ),
    );
  }
}

/// How long the money lasts at this pace, or null until there is a pace.
String? _runwayLabel(CashFlowForecast? forecast) {
  final days = forecast?.runwayDays;
  if (days == null) return null;
  if (days <= 0) return 'Today';
  return days == 1 ? '1 day' : '$days days';
}

/// The cash-flow forecast: when the money runs out at this pace, and any
/// known charge the balance would not cover.
class _ForecastCard extends StatelessWidget {
  const _ForecastCard(this.forecast, {required this.onTap});

  final CashFlowForecast forecast;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = PesaColors.of(context);
    String money(int minor) =>
        shownMoney(context, minor, currency: forecast.currency);
    String when(CalendarDate date) =>
        date == forecast.today ? 'today' : 'on the ${ordinalDay(date.day)}';

    final zero = forecast.zeroDate;
    final title = zero != null
        ? 'At this pace you hit zero ${when(zero)}.'
        : 'At this pace you end the month with '
              '${money(forecast.monthEndBalanceMinor)}.';
    // Every upcoming payment that may not go through, one line each.
    final warnings = [
      for (final c in forecast.failingCharges)
        'Your ${c.name} payment of ${money(c.amountMinor)} ${when(c.date)} '
            'may not go through. You would be ${money(c.shortMinor)} short.',
    ];

    return Card(
      child: InkWell(
        key: const Key('home-forecast'),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(Layout.cardPadding),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                zero != null ? Icons.trending_down : Icons.trending_flat,
                color: zero != null ? colors.warning : colors.successText,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: theme.textTheme.bodyLarge),
                    for (final warning in warnings) ...[
                      const SizedBox(height: 8),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Padding(
                            padding: const EdgeInsets.only(top: 1),
                            child: Icon(
                              Icons.warning_amber_rounded,
                              size: 18,
                              color: colors.warning,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              warning,
                              style: theme.textTheme.bodyMedium!.copyWith(
                                color: colors.warning,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
              Icon(Icons.chevron_right, color: colors.textMuted),
            ],
          ),
        ),
      ),
    );
  }
}
