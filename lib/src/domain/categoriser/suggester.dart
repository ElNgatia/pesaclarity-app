import '../categories/default_categories.dart';
import '../enums.dart';
import '../ledger/ledger_entry.dart';
import '../ledger/ledger_role.dart';
import '../payees/payee_identifier.dart';
import 'categoriser.dart';
import 'features.dart';
import 'rule_categoriser.dart';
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
    this.otherNumber = false,
    this.likeNumber,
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

  /// Whether [like] has this payee's name but another number, and one of
  /// them may be a person's: it may be someone else of the same name, so
  /// it is asked, never applied automatically ([autoApplies]).
  final bool otherNumber;

  /// The number of the payee [like] names, when [otherNumber] and it is
  /// known. Shown masked, never stored or logged.
  final PayeeIdentifier? likeNumber;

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
/// 3. a payee of the same name on another number, for a person's payment:
///    asked, never applied automatically ([CategorySuggestion.otherNumber]);
/// 4. a sorted payee alike enough to apply automatically
///    ([similarAutoApplyConfidence]);
/// 5. a guess from the model or the rules that applies automatically;
/// 6. a sorted payee alike enough to suggest;
/// 7. a weaker guess.
///
/// So a payee the rules and the person's choices know nothing about goes
/// by its nearest sorted match before the model's guess, and nothing that
/// is applied automatically gives way to a mere suggestion. Two people can
/// share a name, so a person's payment is never sorted like another number
/// of the same name, whether that one was sorted by hand or chosen for
/// with "Use for all": the person is asked, before any guess, since only
/// they know whether it is the same person.
///
/// A person's payment is to or from a phone number, or a bank account not
/// named as a business ([personNumberOf]). Tills and paybills are
/// businesses: another branch or till of one is sorted as before. So is a
/// payment whose message prints a name and no number.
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
    final numbers = _personNumbers(entry);
    // What the person chose for every payee of this name, made on another
    // number: theirs to confirm here.
    CategoryOption? byName;
    for (final key in keys) {
      final chosen = _byId[corrections[key]];
      if (chosen == null || !_fits(chosen, entry)) continue;
      if (numbers.isNotEmpty && key.startsWith(_namePrefix)) {
        final own = _choiceForNumbers(entry, numbers);
        if (own != null) return _chosen(own);
        byName = chosen;
        break;
      }
      return _chosen(chosen);
    }
    final guess = _guess(entry);
    if (_settledByRules(guess)) return guess;
    final like = similar ? _like(entry, keys, numbers) : null;
    if (like != null && like.otherNumber) return like;
    if (byName != null) {
      return _chosenForName(entry, keys, numbers, byName, similar: similar);
    }
    if (like == null) return guess;
    return autoApplies(like) || !autoApplies(guess) ? like : guess;
  }

  CategorySuggestion _chosen(CategoryOption chosen) => CategorySuggestion(
    categoryId: chosen.id,
    key: chosen.key,
    confidence: 1,
    source: SuggestionSource.correction,
  );

  /// The numbers [entry] is known by when the payment may be a person's
  /// ([personNumberOf]): its own, then its named payee's other ones as the
  /// sorted payees show them. Empty for a business's or no number.
  List<PayeeIdentifier> _personNumbers(LedgerEntry entry) {
    final number = personNumberOf(entry);
    if (number == null) return const [];
    final payeeId = entry.payeeId;
    return [
      number,
      if (payeeId != null) ...?similarPayees?.numbersOf('payee:$payeeId'),
    ];
  }

  /// The person's choice for one of [numbers] where they made it on that
  /// number printed another way: masked, or masked differently
  /// (`0700***001` and `0700000001`), or on another number of the same
  /// named payee. Null when there is none, or when two such choices differ,
  /// so a masked number never guesses between people.
  CategoryOption? _choiceForNumbers(
    LedgerEntry entry,
    List<PayeeIdentifier> numbers,
  ) {
    CategoryOption? found;
    for (final MapEntry(:key, :value) in corrections.entries) {
      if (!key.startsWith(_idPrefix)) continue;
      final option = _byId[value];
      if (option == null || !_fits(option, entry)) continue;
      final mine = numbers.any((n) {
        final prefix = '$_idPrefix${n.kind.name}:';
        return key.startsWith(prefix) &&
            n.matches(
              PayeeIdentifier.stored(n.kind, key.substring(prefix.length)),
            );
      });
      if (!mine) continue;
      if (found != null && found.id != option.id) return null;
      found = option;
    }
    return found;
  }

  /// [chosen], what the person chose for a payee of [entry]'s name on
  /// another number, as a suggestion to confirm. It says which payee that
  /// was when the payees they sorted show it.
  CategorySuggestion _chosenForName(
    LedgerEntry entry,
    List<String> keys,
    List<PayeeIdentifier> numbers,
    CategoryOption chosen, {
    required bool similar,
  }) {
    final sorted = similar
        ? _nearest(entry, keys, fits: (id) => id == chosen.id)
        : null;
    final elsewhere = sorted != null && _onAnotherNumber(sorted, numbers)
        ? sorted
        : null;
    return CategorySuggestion(
      categoryId: chosen.id,
      key: chosen.key,
      confidence: otherNumberConfidence,
      source: SuggestionSource.similarPayee,
      like: elsewhere?.name ?? entry.payeeName ?? entry.counterpartyName,
      otherNumber: true,
      likeNumber: elsewhere == null ? null : _shown(elsewhere, numbers.first),
    );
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
      _like(entry, payeeKeys(entry), _personNumbers(entry));

  CategorySuggestion? _like(
    LedgerEntry entry,
    List<String> keys,
    List<PayeeIdentifier> numbers,
  ) {
    final match = _nearest(entry, keys);
    if (match == null) return null;
    final other = numbers.isNotEmpty && _onAnotherNumber(match, numbers);
    return CategorySuggestion(
      categoryId: match.categoryId,
      key: _byId[match.categoryId]?.key,
      confidence: other ? otherNumberConfidence : match.similarity,
      source: SuggestionSource.similarPayee,
      like: match.name,
      otherNumber: other,
      likeNumber: other ? _shown(match, numbers.first) : null,
    );
  }

  /// The sorted payee most like [entry]'s, of a category [entry] can have
  /// and that [fits] allows.
  SimilarPayee? _nearest(
    LedgerEntry entry,
    List<String> keys, {
    bool Function(int categoryId)? fits,
  }) {
    final index = similarPayees;
    final name = entry.counterpartyName ?? entry.payeeName;
    if (index == null || index.isEmpty || name == null) return null;
    // The payee is who the message says it is; only a line with no payee
    // and no number is known by its name.
    final own = [
      for (final key in keys)
        if (!key.startsWith(_namePrefix)) key,
    ];
    return index.nearest(
      name,
      sameAs: own.isEmpty ? keys : own,
      fits: (id) {
        final option = _byId[id];
        return option != null &&
            _fits(option, entry) &&
            _learnable(option) &&
            (fits?.call(id) ?? true);
      },
    );
  }

  /// Whether [match] has the same name as a payee known by [numbers] but
  /// is on other numbers only: the very same name once tidied (similarity
  /// 1.0), since two people can share a name. A name that is only alike,
  /// such as another branch of a shop, goes by how alike it is, as any
  /// similar payee does; so does a sorted payee known by its name alone,
  /// which may be on one of [numbers].
  bool _onAnotherNumber(SimilarPayee match, List<PayeeIdentifier> numbers) =>
      match.similarity >= 1.0 &&
      match.numbers.isNotEmpty &&
      !match.numbers.any((n) => numbers.any(n.matches));

  /// Which of [match]'s numbers to show: one of the same kind as [number]
  /// when it has one.
  PayeeIdentifier _shown(SimilarPayee match, PayeeIdentifier number) =>
      match.numbers.firstWhere(
        (n) => n.kind == number.kind,
        orElse: () => match.numbers.first,
      );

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

const _namePrefix = 'name:';
const _idPrefix = 'id:';

/// [entry]'s number when the payment may be a person's: a phone number, or
/// a bank account whose name is not a business's ([namesBusiness]; the
/// app cannot tell a person's account from a business's by its number, so
/// any other is taken as a person's). Null for a till or a paybill, which
/// are businesses, and for a payment whose message printed no number.
PayeeIdentifier? personNumberOf(LedgerEntry entry) {
  final kind = entry.counterpartyKind;
  final value = entry.counterpartyValue;
  if (kind == null || value == null) return null;
  final person = switch (kind) {
    PayeeIdentifierKind.phone => true,
    PayeeIdentifierKind.account => !namesBusiness(
      entry.counterpartyName ?? entry.payeeName ?? '',
    ),
    PayeeIdentifierKind.till || PayeeIdentifierKind.paybill => false,
  };
  return person ? PayeeIdentifier.stored(kind, value) : null;
}

/// What a payee of the same name on another number is suggested at,
/// however alike the names: the least a similar payee is shown at, since it
/// may be someone else.
const otherNumberConfidence = similarMinConfidence;

/// Confidence threshold at or above which an automatic suggestion is applied.
const autoApplyConfidence = 0.6;

/// Whether [suggestion] is confident enough to apply automatically: always
/// for the person's own choice, at [similarAutoApplyConfidence] for a
/// similar payee, and at [autoApplyConfidence] for the rules and the model.
/// Never for a payee of the same name on another number
/// ([CategorySuggestion.otherNumber]).
bool autoApplies(CategorySuggestion? suggestion) {
  if (suggestion == null || suggestion.otherNumber) return false;
  return switch (suggestion.source) {
    SuggestionSource.correction => true,
    SuggestionSource.similarPayee =>
      suggestion.confidence >= similarAutoApplyConfidence,
    SuggestionSource.model ||
    SuggestionSource.rules => suggestion.confidence >= autoApplyConfidence,
  };
}
