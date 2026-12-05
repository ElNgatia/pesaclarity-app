import 'dart:convert';

import '../../../data/repositories/plan_repository.dart';
import '../../../data/repositories/transactions_repository.dart';
import '../../../domain/books/journal_balances.dart';
import '../../../domain/enums.dart';
import '../../../domain/plan/month_plan.dart';
import '../../../domain/plan/month_snapshot.dart';
import '../../../domain/plan/plan_inputs.dart';
import '../../../domain/time/calendar.dart';

/// Freezes every month that has ended since the last snapshot, oldest first,
/// so each month's arrears reach the next month's plan before it is frozen.
///
/// [firstMonth] is where history starts, used when nothing is frozen yet.
/// With the space's [journal], actuals are read from its postings (see
/// [MonthReview.of]). Returns the months frozen.
Future<List<YearMonth>> closeFinishedMonths({
  required PlanRepository plan,
  required TransactionsRepository transactions,
  required YearMonth firstMonth,
  required DateTime now,
  JournalBalances? journal,
}) async {
  final months = monthsToFreeze(
    firstMonth: firstMonth,
    lastFrozen: await plan.lastFrozenMonth(),
    now: now,
  );
  for (final month in months) {
    final entries = await transactions.categoryEntries(
      from: month.startInstant,
      to: month.endInstant,
    );
    final review = MonthReview.of(
      await plan.monthPlan(month),
      entries,
      journal: journal,
    );
    await plan.saveSnapshot(MonthSnapshot.freeze(review, now: now));
  }
  return months;
}

/// Keeps the arrears closed months handed on right as money reaches a
/// closed month after it was frozen: a message read late, a statement
/// imported later, a payment given its category later, or one moved to
/// another category or uncategorised again. Without this the next month
/// keeps an arrear for a bill that was paid.
///
/// Each arrear's frozen amount is kept ([PlanRepository.carriedArrears]),
/// and each run sets the arrear to what its bill still leaves unpaid, but
/// never above that frozen amount: it comes down when money pays the bill
/// and back up, as far as it was, when that money turns out to be for
/// something else. One that nothing is left on is taken out, and comes
/// back if something is again.
///
/// A closed month is looked at again only in a category where what has
/// been paid differs from what the freeze saw, or where an arrear it
/// handed on or started with is not at its frozen amount. Its bills are
/// then worked out as they now stand ([MonthReview.of]), and the arrears it
/// carried for a bill of the same name and category share what is still
/// unpaid, the earliest first to go, as payments fill the earliest bills
/// first.
///
/// Only the closed months that still reach the open month are looked at:
/// the last one frozen, if it carried arrears, and each month before it
/// that carried arrears into the next, back to the first that did not. An
/// arrear in a month that carried nothing on changes nothing that is still
/// owed.
///
/// An arrear the person renamed or moved to another category is left
/// alone, one they deleted stays deleted, and an amount they gave one is
/// its new cap. The closed months' frozen figures stay as they were.
/// Running it again changes nothing. Returns whether any arrear changed.
Future<bool> settleCarriedArrears({
  required PlanRepository plan,
  required TransactionsRepository transactions,
  JournalBalances? journal,
}) async {
  final kept = await plan.carriedArrears();
  final carrying = {
    ...await plan.monthsWithCarriedArrears(),
    for (final a in kept) a.month.previous,
  };
  final months = <YearMonth>[];
  for (
    var month = await plan.lastFrozenMonth();
    month != null && carrying.contains(month);
    month = month.previous
  ) {
    months.insert(0, month);
  }
  if (months.isEmpty) return false;
  // One read for every month looked at; each review keeps its own month's.
  final entries = await transactions.categoryEntries(
    from: months.first.startInstant,
    to: months.last.endInstant,
  );

  var changed = false;
  final tracked = <CarriedArrear>[];
  for (final month in months) {
    final frozen = await plan.snapshot(month);
    if (frozen == null) continue;
    final next = month.next;
    final items = {for (final a in frozen.carriedArrears) a.id!: a};
    // What was kept, as the person left the arrears since.
    final handedOn = <CarriedArrear>[];
    final unseen = {...items};
    for (final a in kept) {
      if (a.month != next) continue;
      final id = a.itemId;
      if (id == null) {
        handedOn.add(a);
        continue;
      }
      final item = unseen.remove(id);
      // Deleted by the person: it stays deleted.
      if (item == null) continue;
      handedOn.add(
        item.amountMinor == a.leftMinor
            ? a.copyWith(
                itemId: id,
                name: item.name,
                categoryId: item.categoryId,
              )
            : CarriedArrear.of(item),
      );
    }
    // Seen for the first time: as frozen.
    handedOn.addAll(unseen.values.map(CarriedArrear.of));

    final paidAtFreeze = {
      for (final c in frozen.categories) c.categoryId: c.actualMinor,
    };
    // Categories with an arrear not at its frozen amount, handed on or
    // started with: what the month leaves unpaid there may have moved.
    final moved = {
      for (final a in [...handedOn, ...tracked.where((a) => a.month == month)])
        if (a.leftMinor != a.frozenMinor) a.categoryId,
    };
    final review = MonthReview.of(
      await plan.monthPlan(month),
      entries,
      journal: journal,
    );
    for (final category in review.categories) {
      final id = category.categoryId;
      if (!review.plan.isBillCategory(id)) continue;
      if (category.actualMinor == (paidAtFreeze[id] ?? 0) &&
          !moved.contains(id)) {
        continue;
      }
      final unpaid = <String, int>{};
      for (final line in category.lines) {
        final name = line.line.name;
        unpaid[name] = (unpaid[name] ?? 0) + line.unpaidMinor;
      }
      for (final MapEntry(key: name, value: owed) in unpaid.entries) {
        final group = [
          for (final (i, a) in handedOn.indexed)
            if (a.categoryId == id && a.name == name) i,
        ];
        final cap = group.fold(0, (sum, i) => sum + handedOn[i].frozenMinor);
        var over = cap > owed ? cap - owed : 0;
        for (final i in group) {
          final a = handedOn[i];
          final cut = a.frozenMinor < over ? a.frozenMinor : over;
          over -= cut;
          final left = a.frozenMinor - cut;
          if (left == a.leftMinor) continue;
          handedOn[i] = await _leave(plan, a, left, items[a.itemId]);
          changed = true;
        }
      }
    }
    tracked.addAll(handedOn);
  }
  if (jsonEncode([for (final a in tracked) a.toJson()]) !=
      jsonEncode([for (final a in kept) a.toJson()])) {
    await plan.saveCarriedArrears(tracked);
  }
  return changed;
}

/// Sets [arrear] to [left] in its month's plan: taken out at 0, put back
/// when it was out. [item] is its plan item, if it is in.
Future<CarriedArrear> _leave(
  PlanRepository plan,
  CarriedArrear arrear,
  int left,
  BudgetItem? item,
) async {
  final id = arrear.itemId;
  if (left == 0) {
    if (id != null) await plan.deleteBudgetItem(id);
    return arrear.copyWith(itemId: null, leftMinor: 0);
  }
  final saved = await plan.saveBudgetItem(
    BudgetItem(
      id: id,
      month: arrear.month,
      name: arrear.name,
      categoryId: arrear.categoryId,
      amountMinor: left,
      kind: BudgetItemKind.carriedArrears,
      isPaid: item?.isPaid ?? false,
    ),
  );
  return arrear.copyWith(itemId: saved, leftMinor: left);
}
