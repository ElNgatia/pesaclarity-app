import '../categories/default_categories.dart';
import '../enums.dart';
import '../ledger/ledger_entry.dart';
import '../ledger/ledger_role.dart';
import 'categoriser.dart';
import 'features.dart';
import 'similar_payees.dart';

/// A category the person can pick, as the suggester needs it.
class CategoryOption {
  const CategoryOption({required this.id, required this.type, this.key});

  final int id;

  /// The seeded key, which categoriser labels map to. Null for categories
  /// the person made.
  final String? key;
  final CategoryType type;
}

/// A suggested category for one transaction.
class CategorySuggestion {
  const CategorySuggestion({
    required this.categoryId,
    required this.confidence,
    required this.source,
    this.key,
    this.like,
  });

  final int categoryId;

  /// The categoriser label behind it, when it came from one.
  final String? key;

  /// From 0 to 1; a person's own earlier choice is 1, and for a similar
  /// payee it is how alike the two names are.
  final double confidence;
  final SuggestionSource source;

  /// The sorted payee this one is like, when it came from one: shown on
  /// the phone as "Like …", and never stored or logged.
  final String? like;

  /// Confidence as a whole percentage.
  int get percent => (confidence * 100).round().clamp(0, 100);
}

/// Keys for [entry]'s payee in the correction store, most specific first:
/// the named payee, the raw identifier, then the tokenised name.
List<String> payeeKeys(LedgerEntry entry) {
  final kind = entry.counterpartyKind;
  final value = entry.counterpartyValue;
  final name = tokenise(entry.payeeName ?? entry.counterpartyName ?? '');
  return [
    if (entry.payeeId != null) 'payee:${entry.payeeId}',
    if (kind != null && value != null) 'id:${kind.name}:$value',
    if (name.isNotEmpty) 'name:${name.join(' ')}',
  ];
}

/// What the categoriser reads for [entry].
CategoriserInput categoriserInput(LedgerEntry entry) => CategoriserInput(
  payee:
      entry.counterpartyName ??
      entry.payeeName ??
      entry.counterpartyValue ??
      entry.note ??
      '',
  amountMinor: entry.amountMinor,
  isInflow: entry.isInflow,
  occurredAt: entry.occurredAt,
  kind: entry.kind,
);

const _noCategoryRoles = {
  LedgerRole.ownTransfer,
  LedgerRole.borrowing,
  LedgerRole.awaitingPayee,
  LedgerRole.reversal,
  LedgerRole.correction,
  LedgerRole.betweenSpaces,
  LedgerRole.lending,
};

/// Whether [entry] has no category and is the kind of line a category is
/// for. Own transfers, borrowing, reversals and unnamed senders are not.
bool needsCategory(LedgerEntry entry) =>
    entry.categoryId == null && !_noCategoryRoles.contains(roleOf(entry));

/// Suggests a category: the person's own choice for the payee first, then
/// the categoriser's best label that maps to one of their categories, or
/// the category of the most similar payee they have sorted by hand.
///
/// In order:
///
/// 1. their own choice for this payee;
/// 2. what the rules are certain of (the message type, a well-known payee);
/// 3. a sorted payee alike enough to apply automatically
///    ([similarAutoApplyConfidence]);
/// 4. a guess from the model or the rules that applies automatically;
/// 5. a sorted payee alike enough to suggest;
/// 6. a weaker guess.
///
/// So a payee the rules and the person's choices know nothing about goes
/// by its nearest sorted match before the model's guess, and nothing that
/// is applied automatically gives way to a mere suggestion.
class CategorySuggester {
  CategorySuggester({
    required this.categoriser,
    required Iterable<CategoryOption> categories,
    required this.corrections,
    this.similarPayees,
    this.minConfidence = 0.3,
  }) : _byId = {for (final c in categories) c.id: c},
       _byKey = {
         for (final c in categories)
           if (c.key != null) c.key!: c,
       };

  final Categoriser categoriser;
  final Map<int, CategoryOption> _byId;
  final Map<String, CategoryOption> _byKey;

  /// The person's choices: category ids by payee key.
  final Map<String, int> corrections;

  /// The payees the person has sorted by hand in the open space; null
  /// leaves similar payees out.
  final SimilarPayeeIndex? similarPayees;

  /// Categoriser guesses below this are not shown.
  final double minConfidence;

  /// A suggestion for [entry], or null when nothing fits well enough.
  ///
  /// Without [similar], payees the person sorted are not looked at: what
  /// the suggester said before it knew them.
  CategorySuggestion? suggest(LedgerEntry entry, {bool similar = true}) {
    final keys = payeeKeys(entry);
    for (final key in keys) {
      final chosen = _byId[corrections[key]];
      if (chosen != null && _fits(chosen, entry)) {
        return CategorySuggestion(
          categoryId: chosen.id,
          key: chosen.key,
          confidence: 1,
          source: SuggestionSource.correction,
        );
      }
    }
    final guess = _guess(entry);
    if (!similar || _settledByRules(guess)) return guess;
    final like = _like(entry, keys);
    if (like == null) return guess;
    return autoApplies(like) || !autoApplies(guess) ? like : guess;
  }

  /// The categoriser's best label that maps to a category [entry] can have.
  CategorySuggestion? _guess(LedgerEntry entry) {
    for (final score in categoriser.score(categoriserInput(entry))) {
      if (score.confidence < minConfidence) break;
      final option = _byKey[score.key];
      if (option != null && _fits(option, entry)) {
        return CategorySuggestion(
          categoryId: option.id,
          key: score.key,
          confidence: score.confidence,
          source: score.source ?? categoriser.source,
        );
      }
    }
    return null;
  }

  /// Whether the rules are certain of [guess]: the message type or a
  /// well-known payee settles it, and no other payee's category is asked.
  bool _settledByRules(CategorySuggestion? guess) =>
      guess != null &&
      guess.source == SuggestionSource.rules &&
      guess.confidence >= certainRuleConfidence;

  /// The category of the sorted payee most like [entry]'s, with how alike
  /// they are as its confidence; null when none is alike enough.
  ///
  /// Never [entry]'s own payee: what the person chose for one of a payee's
  /// transactions is already theirs to use for all of them or not.
  CategorySuggestion? likeSortedPayee(LedgerEntry entry) =>
      _like(entry, payeeKeys(entry));

  CategorySuggestion? _like(LedgerEntry entry, List<String> keys) {
    final index = similarPayees;
    final name = entry.counterpartyName ?? entry.payeeName;
    if (index == null || index.isEmpty || name == null) return null;
    // The payee is who the message says it is; only a line with no payee
    // and no number is known by its name.
    final own = [
      for (final key in keys)
        if (!key.startsWith('name:')) key,
    ];
    final match = index.nearest(
      name,
      sameAs: own.isEmpty ? keys : own,
      fits: (id) {
        final option = _byId[id];
        return option != null && _fits(option, entry) && _learnable(option);
      },
    );
    if (match == null) return null;
    return CategorySuggestion(
      categoryId: match.categoryId,
      key: _byId[match.categoryId]?.key,
      confidence: match.similarity,
      source: SuggestionSource.similarPayee,
      like: match.name,
    );
  }

  /// Whether a category can pass from one payee to a similar one. Not the
  /// ones that say what a single transaction was: money moved between the
  /// person's own accounts or spaces, and money lent, which is tied to its
  /// loan.
  bool _learnable(CategoryOption option) =>
      option.type != CategoryType.transfer && option.key != moneyLentSeed.key;

  /// Money in never goes to an expense category, money out never to income.
  bool _fits(CategoryOption option, LedgerEntry entry) => entry.isInflow
      ? option.type != CategoryType.expense
      : option.type != CategoryType.income;
}

/// Confidence threshold at or above which an automatic suggestion is applied.
const autoApplyConfidence = 0.6;

/// Whether [suggestion] is confident enough to apply automatically: always
/// for the person's own choice, at [similarAutoApplyConfidence] for a
/// similar payee, and at [autoApplyConfidence] for the rules and the model.
bool autoApplies(CategorySuggestion? suggestion) {
  if (suggestion == null) return false;
  return switch (suggestion.source) {
    SuggestionSource.correction => true,
    SuggestionSource.similarPayee =>
      suggestion.confidence >= similarAutoApplyConfidence,
    SuggestionSource.model ||
    SuggestionSource.rules => suggestion.confidence >= autoApplyConfidence,
  };
}
