/// A move between own accounts the app guessed from the amount and time
/// alone, for "Was this a move between your accounts?".
class OwnMoveQuestion {
  const OwnMoveQuestion({
    required this.outflowId,
    required this.inflowId,
    required this.senderKey,
    this.senderName,
  });

  final int outflowId;
  final int inflowId;

  /// Who the answer is remembered for ([moveSenderKey]).
  final String senderKey;

  /// The other side's name as the messages print it, when they do.
  final String? senderName;
}
