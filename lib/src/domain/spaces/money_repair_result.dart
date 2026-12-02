/// What the one-time repair of decision 0027 (section 8) did, for the sheet
/// that tells the person.
class MoneyRepairResult {
  const MoneyRepairResult({
    this.switched = const {},
    this.removed = const {},
    this.unsettled = 0,
    this.questions = const [],
  });

  factory MoneyRepairResult.fromJson(Map<String, Object?> json) {
    Map<String, Object?> map(Object? raw) =>
        raw is Map ? raw.cast<String, Object?>() : const {};
    return MoneyRepairResult(
      switched: {
        for (final MapEntry(:key, :value) in map(json['switched']).entries)
          if (value is int) key: value,
      },
      removed: {
        for (final MapEntry(:key, :value) in map(json['removed']).entries)
          if (value is List) key: [for (final n in value) '$n'],
      },
      unsettled: json['unsettled'] is int ? json['unsettled']! as int : 0,
      questions: [
        if (json['questions'] is List)
          for (final q in json['questions']! as List)
            ?RepairQuestion.fromJson(q),
      ],
    );
  }

  /// Payments put on the owner's account, by the space they are in.
  final Map<String, int> switched;

  /// Accounts removed from each space, by name: ones only moves made, for
  /// an account that lives in Personal.
  final Map<String, List<String>> removed;

  /// Moves that could not be settled: their space was deleted or cleared,
  /// so the payment is back in Personal as the owner's own.
  final int unsettled;

  /// "How much of your M-Pesa is Vegetable stall's today?", one for each
  /// business with a shared line whose balance the owner had typed.
  final List<RepairQuestion> questions;

  bool get changedAnything =>
      switched.values.any((n) => n > 0) ||
      removed.values.any((n) => n.isNotEmpty) ||
      unsettled > 0;

  Map<String, Object?> toJson() => {
    'switched': switched,
    'removed': removed,
    'unsettled': unsettled,
    'questions': [for (final q in questions) q.toJson()],
  };

  MoneyRepairResult withoutQuestion(RepairQuestion answered) =>
      MoneyRepairResult(
        switched: switched,
        removed: removed,
        unsettled: unsettled,
        questions: [
          for (final q in questions)
            if (q.spaceId != answered.spaceId ||
                q.ownersAccountId != answered.ownersAccountId)
              q,
        ],
      );
}

/// The one question for a business with a shared line: how much of the
/// owner's [line] is the business's today. [suggestedMinor] is what its
/// switched payments add up to.
class RepairQuestion {
  const RepairQuestion({
    required this.spaceId,
    required this.ownersAccountId,
    required this.line,
    required this.suggestedMinor,
  });

  static RepairQuestion? fromJson(Object? json) {
    if (json is! Map) return null;
    final space = json['spaceId'];
    final account = json['ownersAccountId'];
    final line = json['line'];
    final suggested = json['suggestedMinor'];
    if (space is! String ||
        account is! int ||
        line is! String ||
        suggested is! int) {
      return null;
    }
    return RepairQuestion(
      spaceId: space,
      ownersAccountId: account,
      line: line,
      suggestedMinor: suggested,
    );
  }

  final String spaceId;
  final int ownersAccountId;
  final String line;
  final int suggestedMinor;

  Map<String, Object?> toJson() => {
    'spaceId': spaceId,
    'ownersAccountId': ownersAccountId,
    'line': line,
    'suggestedMinor': suggestedMinor,
  };
}

/// Personal's setting that holds the repair's state.
const moneyRepairKey = 'repair.moneyBetweenSpaces';

/// Where the repair stands, in Personal's settings: not run, run with a
/// result still to show, or done.
class MoneyRepairState {
  const MoneyRepairState({this.ran = false, this.shown = false, this.result});

  factory MoneyRepairState.fromJson(Map<String, Object?>? json) =>
      MoneyRepairState(
        ran: json?['ran'] == true,
        shown: json?['shown'] == true,
        result: json?['result'] is Map
            ? MoneyRepairResult.fromJson(
                (json!['result']! as Map).cast<String, Object?>(),
              )
            : null,
      );

  final bool ran;

  /// Whether the person has seen what it did.
  final bool shown;
  final MoneyRepairResult? result;

  Map<String, Object?> toJson() => {
    'ran': ran,
    'shown': shown,
    'result': ?result?.toJson(),
  };
}
