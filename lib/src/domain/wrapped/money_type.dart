/// The money types "Your year" gives a year, each picked by a rule over the
/// year's shares of money (see [pickMoneyType]).
enum MoneyType {
  provider('The Provider'),
  planner('The Planner'),
  steadySaver('The Steady Saver'),
  billPayer('The Bill Payer'),
  weekendSpender('The Weekend Spender'),
  cashMover('The Cash Mover'),
  hustler('The Hustler'),
  balancer('The Balancer');

  const MoneyType(this.label);

  final String label;
}

/// What a year's money looked like, as the money type rules read it. Each
/// share is a fraction from 0 to 1.
typedef MoneyPattern = ({
  /// Money sent to family, of everything spent.
  double familyShare,

  /// Paybills, of everything spent.
  double billShare,

  /// What was kept or put into savings, of money in.
  double savedShare,

  /// Spending on Saturdays and Sundays, of everything spent.
  double weekendShare,

  /// Cash taken out, of everything spent and taken out.
  double cashShare,

  /// Business money in, of all money in.
  double businessShare,

  /// How far a month's spending strays from the average month: the
  /// standard deviation over the mean. Null with under 3 months.
  double? monthlySpread,
});

/// The year's money type and the one it nearly was.
typedef MoneyTypePick = ({MoneyType type, MoneyType? nearMiss});

/// How far each type's measure is past the line that earns it: 1 is on the
/// line. Every rule reads the [pattern] alone, so the same year always
/// gets the same type.
Map<MoneyType, double> moneyTypeScores(MoneyPattern pattern) => {
  MoneyType.provider: pattern.familyShare / 0.25,
  MoneyType.billPayer: pattern.billShare / 0.4,
  MoneyType.steadySaver: pattern.savedShare / 0.2,
  MoneyType.weekendSpender: pattern.weekendShare / 0.4,
  MoneyType.cashMover: pattern.cashShare / 0.3,
  MoneyType.hustler: pattern.businessShare / 0.4,
  // Steady months: a spread of 0.15 or less is on the line.
  MoneyType.planner: switch (pattern.monthlySpread) {
    null => 0,
    final s => s <= 0 ? 2 : 0.15 / s,
  },
};

/// The type whose measure is furthest past its line, or [MoneyType.balancer]
/// when none reaches it. The near miss is the next one, when it came within
/// 60% of its line. Ties go to the earlier type in [MoneyType.values].
MoneyTypePick pickMoneyType(MoneyPattern pattern) {
  final ranked = moneyTypeScores(pattern).entries.toList()
    ..sort((a, b) {
      final by = b.value.compareTo(a.value);
      return by != 0 ? by : a.key.index.compareTo(b.key.index);
    });
  final first = ranked.first;
  if (first.value < 1) {
    return (
      type: MoneyType.balancer,
      nearMiss: first.value >= 0.6 ? first.key : null,
    );
  }
  final second = ranked[1];
  return (type: first.key, nearMiss: second.value >= 0.6 ? second.key : null);
}
