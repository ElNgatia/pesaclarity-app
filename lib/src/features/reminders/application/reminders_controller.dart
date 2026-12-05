import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/money/money.dart';
import '../../../core/money/money_format.dart';
import '../../../core/time/clock.dart';
import '../../../data/database/database_providers.dart';
import '../../../data/repositories/app_settings_repository.dart';
import '../../../data/repositories/categories_repository.dart';
import '../../../data/repositories/contracts_repository.dart';
import '../../../data/repositories/lending_repository.dart';
import '../../../data/repositories/plan_repository.dart';
import '../../../data/repositories/subscriptions_repository.dart';
import '../../../data/repositories/transactions_repository.dart';
import '../../../domain/budget/budget_alerts.dart';
import '../../../domain/habits/check_in_reminder.dart';
import '../../../domain/hours/hours.dart';
import '../../../domain/people/people.dart';
import '../../../domain/plan/month_plan.dart';
import '../../../domain/reminders/daily_amount_reminders.dart';
import '../../../domain/reminders/recurring_charges.dart';
import '../../../domain/reminders/reminder_schedule.dart';
import '../../../domain/reminders/reminder_settings.dart';
import '../../../domain/spaces/space.dart';
import '../../../domain/subscriptions/subscriptions.dart';
import '../../../domain/tax/tax_estimate.dart';
import '../../../domain/time/calendar.dart';
import '../../../domain/time/date_formats.dart';
import '../../habits/application/habits_providers.dart';
import '../../home/application/safe_to_spend_provider.dart';
import '../../income/application/income_providers.dart';
import '../../security/application/app_lock_controller.dart';
import '../../settings/application/week_start_provider.dart';
import '../../spaces/application/spaces_providers.dart';
import '../../tax/application/tax_providers.dart';
import '../data/reminder_notifications.dart';
import '../data/reminder_sources.dart';
import 'business_reminders.dart';

/// Whether reminder notifications may show amounts. False keeps amounts off
/// the lock screen, and follows the "Hide balances on open" setting.
final notificationAmountsVisibleProvider = Provider<bool>(
  (ref) => !ref.watch(
    appLockControllerProvider.select((s) => s.settings.hideBalancesOnOpen),
  ),
);

/// The saved reminder settings. Every change reschedules the reminders.
class RemindersController extends AsyncNotifier<ReminderSettings> {
  static const settingsKey = 'reminders.settings';

  @override
  Future<ReminderSettings> build() async {
    final json = await ref
        .read(appSettingsRepositoryProvider)
        .readJson(settingsKey);
    return json == null
        ? const ReminderSettings()
        : ReminderSettings.fromJson(json);
  }

  /// Turns reminders on or off. Turning them on asks for notification
  /// permission first; returns false, leaving them off, when it is refused.
  Future<bool> setEnabled(bool enabled) async {
    final notifications = ref.read(reminderNotificationsProvider);
    if (enabled && !await notifications.requestPermission()) return false;
    await change((s) => s.copyWith(enabled: enabled));
    return true;
  }

  /// Saves [update] applied to the current settings, then reschedules.
  Future<void> change(
    ReminderSettings Function(ReminderSettings) update,
  ) async {
    final current = state.value ?? await future;
    final next = update(current);
    await ref
        .read(appSettingsRepositoryProvider)
        .writeJson(settingsKey, next.toJson());
    state = AsyncData(next);
    await ref.read(reminderSyncProvider).sync();
  }
}

final remindersControllerProvider =
    AsyncNotifierProvider<RemindersController, ReminderSettings>(
      RemindersController.new,
    );

/// Keeps the scheduled notifications in step with the plan and the ledger:
/// on app start, whenever reminder settings change, and shortly after the
/// plan, categories or transactions change.
class ReminderSync {
  ReminderSync(this._ref);

  /// How long to wait after a data change, so a batch of new transactions
  /// reschedules once.
  static const settleDelay = Duration(seconds: 2);

  final Ref _ref;
  Timer? _timer;
  Future<void>? _running;
  bool _again = false;
  bool _enabled = false;
  bool _disposed = false;

  /// Reschedules after [settleDelay], unless reminders are off.
  void dataChanged() {
    if (!_enabled || _disposed) return;
    _timer?.cancel();
    _timer = Timer(settleDelay, sync);
  }

  /// Works out the reminders from today's data and replaces the scheduled
  /// ones. Calls made while one is running fold into a single rerun.
  Future<void> sync() async {
    _timer?.cancel();
    if (_disposed) return;
    if (_running != null) {
      _again = true;
      return _running;
    }
    _running = _syncLoop();
    try {
      await _running;
    } finally {
      _running = null;
    }
  }

  Future<void> _syncLoop() async {
    do {
      _again = false;
      try {
        await _syncOnce();
      } catch (error, stack) {
        debugPrint('Reminder scheduling failed: $error\n$stack');
      }
    } while (_again && !_disposed);
  }

  Future<void> _syncOnce() async {
    final settings = await _ref.read(remindersControllerProvider.future);
    final notifications = _ref.read(reminderNotificationsProvider);
    final wasEnabled = _enabled;
    _enabled = settings.enabled;
    if (!settings.enabled) {
      if (wasEnabled) await notifications.cancelAll();
      return;
    }
    final reminders = await _plan(settings);
    if (_disposed) return;
    await notifications.replaceAll(reminders);
    await _budgetAlerts(settings, notifications);
  }

  /// Where the budget alerts sent this month are kept.
  static const sentBudgetAlertsKey = 'reminders.budgetAlertsSent';

  /// Shows each budget alert due now, once, and keeps a note of it.
  Future<void> _budgetAlerts(
    ReminderSettings settings,
    ReminderNotifications notifications,
  ) async {
    if (!settings.budgetAlerts) return;
    final today = CalendarDate.local(_ref.read(clockProvider)());
    final month = today.yearMonth;
    final review = MonthReview.of(
      await _ref.read(planRepositoryProvider).monthPlan(month),
      await _ref
          .read(transactionsRepositoryProvider)
          .categoryEntries(
            from: month.startInstant,
            to: today.addDays(1).startInstant,
          ),
    );
    final names = {
      for (final c
          in await _ref.read(categoriesRepositoryProvider).watchAll().first)
        c.id: c.name,
    };
    final store = _ref.read(appSettingsRepositoryProvider);
    final saved = await store.readJson(sentBudgetAlertsKey);
    final due = budgetAlertsToSend(
      alerts: budgetAlertsIn(
        review,
        settings: settings,
        today: today,
        names: names,
      ),
      sent: SentBudgetAlerts.fromJson(saved),
      settings: settings,
      month: month,
    );
    if (_disposed) return;
    final now = _ref.read(clockProvider)();
    for (final alert in due.send) {
      await notifications.show(
        Reminder(
          id: budgetAlertReminderId(alert.categoryId),
          kind: ReminderKind.budget,
          at: now.toUtc(),
          title: budgetAlertTitle(alert),
          body: budgetAlertBody(
            alert,
            showAmounts: settings.budgetAlertAmountsOnLockScreen,
          ),
        ),
      );
    }
    // Saving touches the settings table, which starts another sync: save
    // only a change, so that one finds nothing to do.
    final next = due.sent.toJson();
    if (jsonEncode(next) != jsonEncode(saved)) {
      await store.writeJson(sentBudgetAlertsKey, next);
    }
  }

  Future<List<Reminder>> _plan(ReminderSettings settings) async {
    final now = _ref.read(clockProvider)();
    final today = CalendarDate.local(now);
    final month = today.yearMonth;
    final plans = _ref.read(planRepositoryProvider);
    final entries = await _ref
        .read(transactionsRepositoryProvider)
        .categoryEntries(
          from: month.addMonths(-2).startInstant,
          to: today.addDays(1).startInstant,
        );

    final reviews = [
      MonthReview.of(await plans.monthPlan(month), entries),
      MonthReview.of(await plans.monthPlan(month.next), const []),
    ];
    final bills = <DuePayment>[];
    final paydays = <DuePayment>[];
    for (final review in reviews) {
      final due = duePaymentsIn(review);
      bills.addAll(due.bills);
      paydays.addAll(due.paydays);
    }

    // Tracked subscriptions are reminded at their own next date; suggested
    // charges only until they are tracked or marked as one-offs.
    final subscriptions = SubscriptionsOverview.of(
      saved: await _ref.read(subscriptionsRepositoryProvider).watchAll().first,
      entries: entries,
      today: today,
    );
    final billNames = {for (final b in bills) b.name.trim().toLowerCase()};
    final charges = [
      for (final line in subscriptions.lines)
        if (!billNames.contains(line.subscription.name.trim().toLowerCase()))
          RecurringCharge(
            name: line.subscription.name,
            payeeId: line.subscription.payeeId,
            amountMinor: line.amountMinor,
            currency: line.subscription.currency,
            lastDate: line.lastChargedOn ?? line.nextDate,
            nextDate: line.nextDate,
          ),
      for (final charge in subscriptions.suggestions)
        if (!billNames.contains(charge.name.trim().toLowerCase())) charge,
    ];

    int? safeToday;
    if (settings.dailySafeToSpend) {
      _ref.invalidate(safeToSpendTodayProvider);
      safeToday = (await _ref.read(safeToSpendTodayProvider.future))
          ?.leftTodayMinor;
    }

    final planned = planReminders(
      settings: settings,
      now: now,
      bills: bills,
      paydays: paydays,
      charges: charges,
      safeToSpendTodayMinor: safeToday,
      showAmounts: _ref.read(notificationAmountsVisibleProvider),
    );
    final collect = await _collect(now);
    final tax = await _tax(now);
    final checkIn = await _checkIn(now);
    final daily = await _dailyAmount(settings, now);
    final retainers = await _retainers(now);
    return [...planned, ?collect, ?tax, ?checkIn, ...daily, ...retainers];
  }

  /// When today's milestone notification was placed.
  static const milestoneAtKey = 'reminders.dailyMilestoneAt';

  /// The daily amount's morning, evening and milestone reminders, in a
  /// personal space, when turned on. See [dailyAmountReminders].
  Future<List<Reminder>> _dailyAmount(
    ReminderSettings settings,
    DateTime now,
  ) async {
    final daily = settings.dailyAmount;
    if (!settings.enabled || !daily.anyOn) return const [];
    if (_ref.read(activeSpaceProvider).kind != SpaceKind.personal) {
      return const [];
    }
    _ref
      ..invalidate(untilNextMoneyProvider)
      ..invalidate(withinDailyAmountProvider);
    final untilNext = await _ref.read(untilNextMoneyProvider.future);
    final within = await _ref.read(withinDailyAmountProvider.future);
    final store = _ref.read(appSettingsRepositoryProvider);
    final placed = (await store.readJson(milestoneAtKey))?['at'];
    final reminders = dailyAmountReminders(
      settings: daily,
      now: now,
      dailyMinor: untilNext?.dailyMinor,
      spentTodayMinor: untilNext?.spentTodayMinor ?? 0,
      runNow: within?.runNow ?? 0,
      freezesHeld: within?.freezesHeld ?? 0,
      milestoneAt: placed is int
          ? DateTime.fromMillisecondsSinceEpoch(placed, isUtc: true)
          : null,
    );
    for (final r in reminders) {
      if (r.kind == ReminderKind.dailyAmountMilestone) {
        await store.writeJson(milestoneAtKey, {
          'at': r.at.millisecondsSinceEpoch,
        });
      }
    }
    return reminders;
  }

  /// The Sunday check-in, in a personal space, when it is on (Profile ›
  /// Habits). Nothing private: no amounts and no categories.
  Future<Reminder?> _checkIn(DateTime now) async {
    if (_ref.read(activeSpaceProvider).kind != SpaceKind.personal) return null;
    return checkInReminder(
      now: now,
      settings: await _ref.read(habitSettingsProvider.future),
      weekStartsOn: await _ref.read(weekStartControllerProvider.future),
    );
  }

  /// A few days before a business's next tax date, when it may owe some.
  Future<Reminder?> _tax(DateTime now) async {
    if (_ref.read(activeSpaceProvider).kind != SpaceKind.business) return null;
    final TaxView view;
    try {
      view = await _ref.read(taxViewProvider.future);
    } on Object {
      return null;
    }
    final (due, what, owed) = switch (view.kind) {
      TaxKind.turnover => (
        view.lastMonth.due,
        'Turnover Tax for ${monthName(view.lastMonth.month)}',
        view.lastMonth.leftMinor,
      ),
      TaxKind.incomeTax => (
        view.income.nextInstalment,
        'An income tax instalment',
        view.income.leftMinor,
      ),
      TaxKind.belowTurnover => (null, '', 0),
    };
    if (due == null || owed <= 0) return null;
    return taxReminder(
      now: now,
      due: due,
      what: what,
      amount: formatMoney(Money(owed), withCurrency: false),
      showAmounts: _ref.read(notificationAmountsVisibleProvider),
    );
  }

  /// Each retainer's invoice day, in a business.
  Future<List<Reminder>> _retainers(DateTime now) async {
    if (_ref.read(activeSpaceProvider).kind != SpaceKind.business) {
      return const [];
    }
    return retainerReminders(
      now: now,
      retainers: [
        for (final c in await _ref.read(contractsRepositoryProvider).all())
          if (c.isRetainer)
            (id: c.id!, client: clientShort(c.client), day: c.invoiceDay),
      ],
    );
  }

  /// A business's daily nudge of who to remind, when it is on.
  Future<Reminder?> _collect(DateTime now) async {
    if (_ref.read(activeSpaceProvider).kind != SpaceKind.business) return null;
    final setup = await _ref.read(reminderSetupProvider.future);
    if (!setup.nudge) return null;
    final loans = await _ref.read(lendingRepositoryProvider).lent();
    return collectReminder(
      now: now,
      hour: setup.nudgeHour,
      minute: setup.nudgeMinute,
      showAmounts: _ref.read(notificationAmountsVisibleProvider),
      due: (day) => [
        for (final c in dueCustomers(
          customersFrom(loans, today: day),
          today: day,
        ))
          (c.name, formatMoney(Money(c.owedMinor), withCurrency: false)),
      ],
    );
  }

  void dispose() {
    _disposed = true;
    _timer?.cancel();
  }
}

/// The running [ReminderSync]. Reading it starts a first sync and watches
/// the database for changes; the app shell keeps it alive.
final reminderSyncProvider = Provider<ReminderSync>((ref) {
  final sync = ReminderSync(ref);
  final changes = reminderSourcesChanged(ref.watch(appDatabaseProvider))
      .listen((_) => sync.dataChanged());
  ref.listen(notificationAmountsVisibleProvider, (_, _) => sync.sync());
  ref.onDispose(() {
    changes.cancel();
    sync.dispose();
  });
  Future.microtask(sync.sync);
  return sync;
});
