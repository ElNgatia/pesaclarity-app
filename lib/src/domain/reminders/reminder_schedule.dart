import '../../core/money/money.dart';
import '../../core/money/money_format.dart';
import '../hours/contract.dart';
import '../plan/month_plan.dart';
import '../time/calendar.dart';
import 'recurring_charges.dart';
import 'reminder_payload.dart';
import 'reminder_settings.dart';

enum ReminderKind {
  bill,
  cardCharge,
  payday,
  safeToSpend,
  collect,
  tax,
  weeklyCheckIn,
  budget,
  dailyAmount,
  dailyAmountMilestone,
  retainerInvoice,
}

/// One local notification to show at [at].
class Reminder {
  const Reminder({
    required this.id,
    required this.kind,
    required this.at,
    required this.title,
    required this.body,
    this.target,
  });

  /// Stable within one schedule; the scheduler replaces all ids each time.
  final int id;
  final ReminderKind kind;

  /// The instant to show it, in UTC.
  final DateTime at;
  final String title;
  final String body;

  /// What it points at within its [kind], such as which bill; see
  /// [reminderPayload].
  final String? target;

  /// What a tap on it opens, as [parseReminderPayload] reads it.
  String get payload => reminderPayload(kind, target);

  @override
  String toString() => 'Reminder($id, ${kind.name}, $at, $title, $body)';
}

/// A dated line from the plan that a reminder can point at.
class DuePayment {
  DuePayment({
    required this.name,
    required this.amountMinor,
    required this.dueDate,
    String? currency,
  }) : currency = currency ?? BaseCurrency.code;

  final String name;
  final int amountMinor;
  final String currency;
  final CalendarDate dueDate;
}

/// Unpaid bills and expected paydays with a due date in [review]'s month.
///
/// Bills are lines in bill categories (see [MonthPlan.isBillCategory]) that
/// are not paid yet; paydays are income lines.
({List<DuePayment> bills, List<DuePayment> paydays}) duePaymentsIn(
  MonthReview review,
) {
  final plan = review.plan;
  final bills = <DuePayment>[];
  for (final category in review.categories) {
    for (final progress in category.lines) {
      final line = progress.line;
      final due = line.dueDate;
      if (due == null || progress.isPaid) continue;
      if (!plan.isBillCategory(line.categoryId)) continue;
      bills.add(
        DuePayment(
          name: line.name,
          amountMinor: progress.unpaidMinor,
          dueDate: due,
        ),
      );
    }
  }
  final paydays = [
    for (final line in plan.incomeLines)
      if (line.dueDate != null)
        DuePayment(
          name: line.name,
          amountMinor: line.amountMinor,
          dueDate: line.dueDate!,
        ),
  ];
  return (bills: bills, paydays: paydays);
}

/// Works out every notification to schedule from [now] on.
///
/// Bills and card charges are reminded [ReminderSettings.leadDays] before
/// they are due, at [ReminderSettings.dueReminderMinuteOfDay]; when that time
/// has passed but the due date has not, the reminder moves to the next such
/// time up to the due date. Paydays are reminded on the day. The daily
/// safe-to-spend notification covers the next [dailyDays] days; only today's
/// carries an amount, since later days depend on spending not yet made.
///
/// With [showAmounts] false no notification text contains an amount, so the
/// lock screen shows none. At most [limit] reminders are returned, soonest
/// first.
List<Reminder> planReminders({
  required ReminderSettings settings,
  required DateTime now,
  List<DuePayment> bills = const [],
  List<DuePayment> paydays = const [],
  List<RecurringCharge> charges = const [],
  int? safeToSpendTodayMinor,
  String? currency,
  bool showAmounts = true,
  int dailyDays = 7,
  int limit = 60,
}) {
  currency ??= BaseCurrency.code;
  if (!settings.enabled) return const [];
  final today = CalendarDate.local(now);
  final drafts = <_Draft>[];

  DateTime atMinute(CalendarDate date, int minuteOfDay) =>
      date.startInstant.add(Duration(minutes: minuteOfDay));

  DateTime? dueReminderTime(CalendarDate due, int leadDays) {
    const minute = ReminderSettings.dueReminderMinuteOfDay;
    var date = due.addDays(-leadDays);
    if (date.isBefore(today)) date = today;
    var at = atMinute(date, minute);
    if (!at.isAfter(now)) {
      date = date.addDays(1);
      at = atMinute(date, minute);
    }
    return date.isAfter(due) ? null : at;
  }

  String amount(int minor, String code) =>
      formatMoney(Money(minor, currency: code));

  if (settings.bills) {
    for (final bill in bills) {
      final at = dueReminderTime(bill.dueDate, settings.leadDays);
      if (at == null) continue;
      final when = _whenDue(CalendarDate.local(at), bill.dueDate);
      drafts.add(
        _Draft(
          ReminderKind.bill,
          at,
          target: billReminderId(bill.dueDate, bill.name),
          '${bill.name} is due $when',
          showAmounts
              ? 'Pay ${amount(bill.amountMinor, bill.currency)} by '
                    '${formatShortDate(bill.dueDate)}.'
              : 'Due ${formatShortDate(bill.dueDate)}. Open your plan to see '
                    'the amount.',
        ),
      );
    }
  }

  if (settings.cardCharges) {
    for (final charge in charges) {
      final at = dueReminderTime(charge.nextDate, settings.leadDays);
      if (at == null) continue;
      final when = _whenDue(CalendarDate.local(at), charge.nextDate);
      drafts.add(
        _Draft(
          ReminderKind.cardCharge,
          at,
          '${charge.name} charges $when',
          showAmounts
              ? 'Expect about ${amount(charge.amountMinor, charge.currency)} '
                    'on ${formatShortDate(charge.nextDate)}, like last month.'
              : 'Expected on ${formatShortDate(charge.nextDate)}, like last '
                    'month.',
        ),
      );
    }
  }

  if (settings.payday) {
    for (final payday in paydays) {
      final at = dueReminderTime(payday.dueDate, 0);
      if (at == null) continue;
      drafts.add(
        _Draft(
          ReminderKind.payday,
          at,
          'Payday: ${payday.name}',
          'Split your pay now: bills and debts first, then savings.',
        ),
      );
    }
  }

  if (settings.dailySafeToSpend) {
    for (var offset = 0; offset < dailyDays; offset++) {
      final date = today.addDays(offset);
      final at = atMinute(date, settings.dailyMinuteOfDay);
      if (!at.isAfter(now)) continue;
      final figure = offset == 0 ? safeToSpendTodayMinor : null;
      drafts.add(
        _Draft(
          ReminderKind.safeToSpend,
          at,
          'Safe to spend today',
          showAmounts && figure != null
              ? '${amount(figure < 0 ? 0 : figure, currency)} for today.'
              : 'See what you can spend today.',
        ),
      );
    }
  }

  drafts.sort((a, b) {
    final byTime = a.at.compareTo(b.at);
    return byTime != 0 ? byTime : a.kind.index.compareTo(b.kind.index);
  });
  return [
    for (final (index, draft) in drafts.take(limit).indexed)
      Reminder(
        id: index + 1,
        kind: draft.kind,
        at: draft.at.toUtc(),
        title: draft.title,
        body: draft.body,
        target: draft.target,
      ),
  ];
}

class _Draft {
  const _Draft(this.kind, this.at, this.title, this.body, {this.target});

  final ReminderKind kind;
  final DateTime at;
  final String title;
  final String body;
  final String? target;
}

String _whenDue(CalendarDate on, CalendarDate due) {
  final days = on.daysUntil(due);
  return switch (days) {
    0 => 'today',
    1 => 'tomorrow',
    _ => 'in $days days',
  };
}

const _weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
const _months = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];

/// A date as reminders show it, such as `Sun 1 Nov`.
String formatShortDate(CalendarDate date) =>
    '${_weekdays[date.weekday - 1]} ${date.day} ${_months[date.month - 1]}';

/// The id of a business's daily "who is due" reminder, apart from the rest.
const collectReminderId = 1 << 30;

/// The daily nudge of customers to remind: at [hour]:[minute] local time,
/// today if that is still ahead of [now], else tomorrow. [due] lists who is
/// due then with what they owe; null when no one is.
Reminder? collectReminder({
  required DateTime now,
  required int hour,
  required int minute,
  required List<(String name, String amount)> Function(CalendarDate day) due,
  required bool showAmounts,
}) {
  final local = now.toLocal();
  var at = DateTime(local.year, local.month, local.day, hour, minute);
  if (!at.isAfter(local)) at = at.add(const Duration(days: 1));
  final people = due(CalendarDate(at.year, at.month, at.day));
  if (people.isEmpty) return null;
  const shown = 3;
  final names = [
    for (final (name, amount) in people.take(shown))
      showAmounts ? '$name $amount' : name,
  ].join(' · ');
  final more = people.length > shown ? ' · ${people.length - shown} more' : '';
  return Reminder(
    id: collectReminderId,
    kind: ReminderKind.collect,
    at: at.toUtc(),
    title: people.length == 1
        ? '1 customer to remind today'
        : '${people.length} customers to remind today',
    body: '$names$more',
  );
}

/// The id of a business's tax due reminder, apart from the rest.
const taxReminderId = collectReminderId + 1;

/// The id of a category's budget alert: one per category, so a later
/// alert replaces an earlier one.
int budgetAlertReminderId(int categoryId) =>
    (collectReminderId + 1000) + categoryId % 100000;

/// A reminder [daysBefore] days ahead of [due] at 9:00 local time that
/// [what] is due, with about [amount] when amounts show; null when that
/// time has passed.
Reminder? taxReminder({
  required DateTime now,
  required CalendarDate due,
  required String what,
  required String amount,
  required bool showAmounts,
  int daysBefore = 3,
}) {
  final day = due.addDays(-daysBefore);
  final at = DateTime(day.year, day.month, day.day, 9);
  if (!at.isAfter(now.toLocal())) return null;
  return Reminder(
    id: taxReminderId,
    kind: ReminderKind.tax,
    at: at.toUtc(),
    title: '$what is due ${formatShortDate(due)}',
    body: showAmounts
        ? 'About $amount, from your records. Pay it on KRA iTax or M-Pesa.'
        : 'An estimate from your records is on the Tax screen.',
  );
}

/// The id of a retainer's invoice-day reminder for contract [contractId].
int retainerReminderId(int contractId) =>
    collectReminderId + 100 + contractId % 800;

/// A reminder at 9:00 local time on each retainer's next invoice day that
/// its invoice is ready to look over and send; the app sends nothing by
/// itself. [retainers] are each contract's id, client and day of the month.
List<Reminder> retainerReminders({
  required DateTime now,
  required List<({int id, String client, int day})> retainers,
}) {
  final local = now.toLocal();
  final today = CalendarDate(local.year, local.month, local.day);
  DateTime nine(CalendarDate d) => DateTime(d.year, d.month, d.day, 9);
  Reminder at(({int id, String client, int day}) r) {
    var day = nextInvoiceDay(today, r.day);
    if (!nine(day).isAfter(local)) {
      day = nextInvoiceDay(today.addDays(1), r.day);
    }
    return Reminder(
      id: retainerReminderId(r.id),
      kind: ReminderKind.retainerInvoice,
      at: nine(day).toUtc(),
      title: "${r.client}'s retainer invoice",
      body: 'Look it over and send it.',
      target: '${r.id}',
    );
  }

  return [for (final r in retainers) at(r)];
}
