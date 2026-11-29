import '../time/calendar.dart';
import 'month_plan.dart';
import 'plan_inputs.dart';

/// One category's frozen month-end result. [categoryId] is null for
/// Uncategorised.
class CategorySnapshot {
  const CategorySnapshot({
    required this.categoryId,
    required this.plannedMinor,
    required this.actualMinor,
  });

  final int? categoryId;
  final int plannedMinor;
  final int actualMinor;
}

/// A month's plan and actuals frozen once the month is over, so later edits
/// to bills or categories do not rewrite history, plus the arrears it hands
/// to the next month.
class MonthSnapshot {
  const MonthSnapshot({
    required this.month,
    required this.frozenAt,
    required this.categories,
    required this.carriedArrears,
  });

  /// Freezes [review]. Refuses while the month is still running in Nairobi.
  factory MonthSnapshot.freeze(MonthReview review, {required DateTime now}) {
    if (!isMonthOver(review.month, now)) {
      throw StateError('${review.month} has not ended yet');
    }
    return MonthSnapshot(
      month: review.month,
      frozenAt: now.toUtc(),
      categories: List.unmodifiable([
        for (final c in review.categories)
          CategorySnapshot(
            categoryId: c.categoryId,
            plannedMinor: c.plannedMinor,
            actualMinor: c.actualMinor,
          ),
      ]),
      carriedArrears: List.unmodifiable(review.arrearsToCarry),
    );
  }

  final YearMonth month;
  final DateTime frozenAt;
  final List<CategorySnapshot> categories;
  final List<BudgetItem> carriedArrears;
}

/// Whether [month] has ended in Nairobi at [now].
bool isMonthOver(YearMonth month, DateTime now) =>
    !now.toUtc().isBefore(month.endInstant);

/// Months that have ended but are not frozen yet, oldest first.
///
/// Starts after [lastFrozen], or at [firstMonth] when nothing is frozen.
/// Months must be frozen in this order, because each one's arrears belong in
/// the next one's plan.
List<YearMonth> monthsToFreeze({
  required YearMonth firstMonth,
  required DateTime now,
  YearMonth? lastFrozen,
}) {
  final months = <YearMonth>[];
  for (
    var month = lastFrozen?.next ?? firstMonth;
    isMonthOver(month, now);
    month = month.next
  ) {
    months.add(month);
  }
  return months;
}

/// An arrear a closed month handed on, as Plan keeps it right when money
/// reaches the closed month later: what the arrear was when the month was
/// frozen, its cap, and what Plan last left it at.
class CarriedArrear {
  const CarriedArrear({
    required this.itemId,
    required this.month,
    required this.name,
    required this.categoryId,
    required this.frozenMinor,
    required this.leftMinor,
  });

  /// As [item] stands now, taken as frozen.
  factory CarriedArrear.of(BudgetItem item) => CarriedArrear(
    itemId: item.id,
    month: item.month,
    name: item.name,
    categoryId: item.categoryId,
    frozenMinor: item.amountMinor,
    leftMinor: item.amountMinor,
  );

  /// Null when [json] is not one.
  static CarriedArrear? fromJson(Object? json) {
    if (json case {
      'item': final int? itemId,
      'month': final int month,
      'name': final String name,
      'category': final int? categoryId,
      'frozen': final int frozenMinor,
      'left': final int leftMinor,
    }) {
      return CarriedArrear(
        itemId: itemId,
        month: YearMonth.fromKey(month),
        name: name,
        categoryId: categoryId,
        frozenMinor: frozenMinor,
        leftMinor: leftMinor,
      );
    }
    return null;
  }

  /// The arrear's plan item; null while Plan has taken it out because
  /// nothing is unpaid, so it can come back.
  final int? itemId;

  /// The month whose plan it is in: the one after the closed month.
  final YearMonth month;
  final String name;
  final int? categoryId;

  /// What it was when its month was frozen, or what the person last set it
  /// to: it never goes above this.
  final int frozenMinor;

  /// What Plan last left it at; 0 once taken out.
  final int leftMinor;

  CarriedArrear copyWith({
    required int? itemId,
    String? name,
    int? categoryId,
    int? leftMinor,
  }) => CarriedArrear(
    itemId: itemId,
    month: month,
    name: name ?? this.name,
    categoryId: categoryId ?? this.categoryId,
    frozenMinor: frozenMinor,
    leftMinor: leftMinor ?? this.leftMinor,
  );

  Map<String, Object?> toJson() => {
    'item': itemId,
    'month': month.key,
    'name': name,
    'category': categoryId,
    'frozen': frozenMinor,
    'left': leftMinor,
  };
}
