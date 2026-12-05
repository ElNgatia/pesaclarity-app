/// What a business sells, which sets the screens it gets.
enum BusinessSells {
  products(
    'Products',
    'Things you buy and sell: vegetables, clothes, airtime. Keeps stock.',
  ),
  services(
    'Services',
    'Your time or skill: consulting, salon, repairs, transport. No stock.',
  ),
  both(
    'Both',
    'A salon that also sells hair products, a mechanic who sells spare parts.',
  );

  const BusinessSells(this.label, this.hint);

  final String label;
  final String hint;

  /// Whether the business keeps stock.
  bool get keepsStock => this != services;
}

/// A way a services business charges its clients. Each client can use a
/// different one.
enum ChargeBy {
  time('By time', 'Hours or days at a rate'),
  retainer('Monthly retainer', 'A fixed fee, extra hours on top'),
  project('By project', 'A quote, deposit and milestones'),
  session('By session', 'Bookings and packages'),
  job('By job', 'Labour, parts and call-out'),
  platform('Through a platform', 'Bolt, Uber, Upwork, Fiverr payouts'),
  commission('On commission', 'Paid when a deal closes');

  const ChargeBy(this.label, this.hint);

  final String label;
  final String hint;
}

/// How far a business has got with setting up its records.
class BusinessSetup {
  const BusinessSetup({
    this.sells,
    this.recordsStartedAt,
    this.charges = const {},
  });

  /// Reads saved setup; anything malformed counts as not set.
  factory BusinessSetup.fromJson(Map<String, Object?>? json) {
    final sells = json?['sells'];
    final started = json?['recordsStartedAtMs'];
    final charges = json?['charges'];
    return BusinessSetup(
      sells: BusinessSells.values.where((s) => s.name == sells).firstOrNull,
      recordsStartedAt: started is int
          ? DateTime.fromMillisecondsSinceEpoch(started, isUtc: true)
          : null,
      charges: {
        if (charges is List)
          for (final c in ChargeBy.values)
            if (charges.contains(c.name)) c,
      },
    );
  }

  /// Null until the owner answers "What do you sell?".
  final BusinessSells? sells;

  /// When "Start your records" was done; null until then.
  final DateTime? recordsStartedAt;

  /// How the business charges, from "How do you charge?"; empty until
  /// answered.
  final Set<ChargeBy> charges;

  bool get isDone => sells != null && recordsStartedAt != null;

  BusinessSetup copyWith({
    BusinessSells? sells,
    DateTime? recordsStartedAt,
    Set<ChargeBy>? charges,
  }) => BusinessSetup(
    sells: sells ?? this.sells,
    recordsStartedAt: recordsStartedAt ?? this.recordsStartedAt,
    charges: charges ?? this.charges,
  );

  Map<String, Object?> toJson() => {
    if (sells != null) 'sells': sells!.name,
    if (recordsStartedAt != null)
      'recordsStartedAtMs': recordsStartedAt!.millisecondsSinceEpoch,
    if (charges.isNotEmpty)
      'charges': [
        for (final c in ChargeBy.values)
          if (charges.contains(c)) c.name,
      ],
  };
}
