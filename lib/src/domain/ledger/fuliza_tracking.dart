/// Whether a space shows Fuliza. Not everyone uses Fuliza, so it shows only
/// once a Fuliza message has been read ([seen]), and the person can stop
/// tracking it ([tracked], on until they switch it off).
///
/// Hidden, nothing changes in the books: every draw, repayment and charge
/// is still posted to Fuliza owed and Fuliza charges as before, so each
/// reported balance still adds up and nothing lands in Not yet sorted. The
/// screens only leave Fuliza out: M-Pesa shows its wallet, the balance
/// M-Pesa reports, and no debt.
class FulizaTracking {
  const FulizaTracking({required this.seen, required this.tracked});

  /// No Fuliza message read yet: nothing to show.
  static const unseen = FulizaTracking(seen: false, tracked: true);

  /// A Fuliza draw or repayment is among the space's records.
  final bool seen;

  /// The person's "Track Fuliza" switch, on by default.
  final bool tracked;

  /// Whether Fuliza shows anywhere in the space.
  bool get shown => seen && tracked;

  @override
  bool operator ==(Object other) =>
      other is FulizaTracking && other.seen == seen && other.tracked == tracked;

  @override
  int get hashCode => Object.hash(seen, tracked);
}
