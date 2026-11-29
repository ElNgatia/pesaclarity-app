/// Sorts a new payee like the most similar payee the person has already
/// sorted by hand: a first payment to "NAIVAS WESTLANDS" comes out like
/// "NAIVAS KILIMANI". Plain Dart on the phone: no model, no network, and
/// nothing here is logged.
///
/// How two names compare ([payeeSimilarity]):
///
/// 1. Each name is tidied ([PayeeName.of]): upper case, no punctuation or
///    digits (till and branch numbers, masked phone numbers), no filler
///    words (LTD, SUPERMARKET, TILL). Place names at the end are the
///    branch; the words before them are the distinctive ones.
/// 2. The distinctive words are compared as sets, each word weighing less
///    the more of the person's payees carry it ([SimilarPayeeIndex] counts
///    them). Sharing a first name with a sorted payee is then never enough:
///    the names that differ outweigh it.
/// 3. Where the words differ only in spelling or spacing ("QUICK MART" and
///    "QUICKMART", a name cut short), their character trigrams are compared
///    instead.
/// 4. Another branch of the same business takes a little off.
///
/// The result, 0 to 1, is the suggestion's confidence. The bands were set
/// from made-up Kenyan payee names (`similar_payees_test.dart`):
///
/// - [similarAutoApplyConfidence] and above is applied automatically: the
///   distinctive words are all the same, at most the branch differs. Not
///   for a person's payment on another number than the sorted payee's
///   ([SimilarPayee.numbers]): the suggester asks, as it may be someone
///   else of the same name.
/// - [similarMinConfidence] and above is a suggestion to confirm: most of
///   the name is shared, or it is the same but for spelling
///   ([partMatchMaxConfidence] at most).
/// - Below it, nothing: the two share a word and no more.
library;

import 'dart:math' as math;
import 'dart:typed_data';

import '../payees/payee_identifier.dart';

/// At or above this a similar payee's category is applied automatically.
///
/// The same distinctive words give 1, and the same words at another branch
/// [otherBranchFactor], 0.9. Nothing else reaches it: a match on part of
/// the words, or on spelling, is capped at [partMatchMaxConfidence].
/// Higher than the 0.6 other sources apply at, because this is how alike
/// two names are, not how likely the category is.
const similarAutoApplyConfidence = 0.85;

/// Below this a similar payee gives nothing.
///
/// Two names that share one distinctive word and have one of their own each
/// score 1/3 ("JOHN KAMAU" and "JOHN MWANGI"), and under 1/2 however common
/// the sorted payee's own word is ("EQUITY BANK" and "EQUITY AFIA": AFIA,
/// which no other payee carries, weighs at least what EQUITY does). Both
/// must give nothing, so the floor sits above 1/2. Two shared words against
/// one more (2/3, "ZAWADI GREENS" and "ZAWADI GREENS GROCERS") is the
/// weakest match shown between words that weigh the same.
const similarMinConfidence = 0.6;

/// What a different branch, or a branch on one side only, leaves of a
/// match: "NAIVAS KILIMANI" and "NAIVAS WESTLANDS" score 0.9, still applied
/// automatically, and the same branch wins when both are sorted.
const otherBranchFactor = 0.9;

/// Trigram overlap below this says nothing: two different people a letter
/// apart ("MARY WANJIKU" and "MARY WANJIRU", "PETER KAMAU" and "PETER
/// KAMANDE") overlap by about 0.65.
const spellingMinSimilarity = 0.8;

/// The most two names can score unless their distinctive words are all the
/// same: a suggestion to confirm, never applied automatically. A long name
/// one letter from another can still be someone else, and so can a name
/// with one more word, however common that word is.
const partMatchMaxConfidence = 0.8;

/// Two categories whose best matches are closer than this tie, and a tie
/// gives no result.
const similarTieMargin = 0.05;

/// Words that say nothing about who a payee is: company forms, joining
/// words, what kind of shop it is, and words messages and statements put
/// around a name.
const _fillers = {
  // Joining words, English and Swahili.
  'THE', 'AND', 'OF', 'FOR', 'AT', 'BY', 'TO', 'FROM', 'VIA', 'IN', 'ON',
  'LA', 'YA', 'WA',
  // Company forms.
  'LTD', 'LIMITED', 'CO', 'COMPANY', 'PLC', 'INC', 'LLP', 'ENTERPRISE',
  'ENTERPRISES', 'ENT', 'INVESTMENT', 'INVESTMENTS', 'HOLDINGS', 'AGENCY',
  'AGENCIES', 'TRADERS', 'TRADING', 'GENERAL', 'INTERNATIONAL', 'INTL',
  'KENYA', 'KE', 'EA',
  // What kind of shop.
  'SHOP', 'SHOPS', 'STORE', 'STORES', 'SUPERMARKET', 'SUPERMARKETS', 'KIOSK',
  'DUKA', 'OUTLET', 'BRANCH',
  // Around the name in a message or a statement line.
  'TILL', 'PAYBILL', 'ACC', 'ACCT', 'ACCOUNT', 'MPESA', 'MERCHANT', 'POS',
  'PURCHASE', 'PAYMENT', 'PAID', 'PAY', 'CUSTOMER', 'TRANSFER', 'FUNDS',
  'RECEIVED', 'SENT', 'ONLINE',
};

/// Places a branch is named after, and the words of an address. Only at the
/// end of a name do they count as the branch: "KILIMANI PHARMACY" and
/// "KAREN WANJIKU" keep theirs as part of the name.
///
/// Not every place is here. A branch in one that is missing reads as a
/// distinctive word, which can only make a match weaker.
const _places = {
  // Towns.
  'NAIROBI', 'MOMBASA', 'KISUMU', 'NAKURU', 'ELDORET', 'THIKA', 'KIAMBU',
  'RUIRU', 'JUJA', 'KIKUYU', 'LIMURU', 'KITENGELA', 'RONGAI', 'NGONG',
  'MACHAKOS', 'KITUI', 'EMBU', 'MERU', 'NYERI', 'NANYUKI', 'KERICHO',
  'KISII', 'KAKAMEGA', 'BUNGOMA', 'KITALE', 'MALINDI', 'KILIFI', 'DIANI',
  'NAIVASHA', 'NAROK', 'GARISSA', 'VOI', 'MURANGA', 'KERUGOYA',
  'NYAHURURU', 'BUSIA', 'MIGORI', 'HOMABAY', 'SIAYA', 'KAJIADO', 'ATHI',
  'MLOLONGO', 'SYOKIMAU', 'GITHUNGURI', 'KARATINA', 'BOMET', 'KAPSABET',
  'ISIOLO', 'LAMU', 'UKUNDA', 'MTWAPA', 'MAUA', 'CHUKA', 'WEBUYE',
  // Estates and neighbourhoods.
  'KILIMANI', 'WESTLANDS', 'PARKLANDS', 'LAVINGTON', 'KILELESHWA',
  'HURLINGHAM', 'UPPERHILL', 'EASTLEIGH', 'BURUBURU', 'DONHOLM', 'EMBAKASI',
  'KASARANI', 'ROYSAMBU', 'GITHURAI', 'ZIMMERMAN', 'KAHAWA', 'RUAKA',
  'RUNDA', 'GIGIRI', 'MUTHAIGA', 'KANGEMI', 'KAWANGWARE', 'UTHIRU', 'KINOO',
  'KAREN', 'LANGATA', 'UMOJA', 'KAYOLE', 'PANGANI', 'NGARA', 'MADARAKA',
  'HIGHRIDGE', 'KOMAROCK', 'UTAWALA', 'RUARAKA', 'DAGORETTI', 'KABETE',
  'NYALI', 'BAMBURI', 'LIKONI', 'KONDELE', 'MILIMANI',
  // Address words.
  'CBD', 'TOWN', 'ROAD', 'RD', 'STREET', 'ST', 'AVENUE', 'AVE', 'MALL',
  'PLAZA', 'STAGE',
};

const _upperA = 0x41;
const _upperZ = 0x5A;
const _lowerA = 0x61;
const _lowerZ = 0x7A;
const _zero = 0x30;
const _nine = 0x39;

/// `'`, `` ` `` and the curly apostrophe.
const _apostrophes = {0x27, 0x60, 0x2019};

/// A payee's name tidied for comparing.
class PayeeName {
  PayeeName._(this.words, this.branch)
    : tokens = words.toSet(),
      joined = words.join();

  /// Tidies [raw], a name as a message prints it or as the person typed it.
  ///
  /// Words are upper case letters only: punctuation splits them, digits are
  /// dropped ("NAIVAS KILIMANI 2", "0712***345") and so are single letters
  /// and filler words, a last one cut short included ("SUPERMARKE"). A name
  /// of filler words alone keeps them, so it still equals itself.
  factory PayeeName.of(String raw) {
    final all = <String>[];
    final word = <int>[];
    void endWord() {
      if (word.length > 1) all.add(String.fromCharCodes(word));
      word.clear();
    }

    for (final unit in raw.codeUnits) {
      if (unit >= _upperA && unit <= _upperZ) {
        word.add(unit);
      } else if (unit >= _lowerA && unit <= _lowerZ) {
        word.add(unit - (_lowerA - _upperA));
      } else if (!(unit >= _zero && unit <= _nine) &&
          !_apostrophes.contains(unit)) {
        endWord();
      }
      // A digit or an apostrophe is dropped and the word goes on:
      // "NJERI'S", "KFC2".
    }
    endWord();
    var words = [
      for (var i = 0; i < all.length; i++)
        if (!_fillers.contains(all[i]) &&
            !(i == all.length - 1 && _cutShortFiller(all[i])))
          all[i],
    ];
    if (words.isEmpty) words = all;
    // The branch is the run of places at the end, when a name comes first.
    var end = words.length;
    while (end > 0 && _places.contains(words[end - 1])) {
      end--;
    }
    if (end == 0) end = words.length;
    return PayeeName._(
      List.unmodifiable(words.sublist(0, end)),
      Set.unmodifiable(words.sublist(end)),
    );
  }

  /// The distinctive words, in order.
  final List<String> words;

  /// [words] as a set.
  final Set<String> tokens;

  /// The places after the name: its branch.
  final Set<String> branch;

  /// [words] run together, which trigrams are cut from.
  final String joined;

  /// Whether nothing is left to compare.
  bool get isEmpty => words.isEmpty;

  /// The same for two names that compare alike with everything.
  String get _signature =>
      '${words.join(' ')}|${(branch.toList()..sort()).join(' ')}';
}

/// Whether [word] is a filler word that a statement line cut short.
bool _cutShortFiller(String word) =>
    word.length >= 6 &&
    _fillers.any((f) => f.length > word.length && f.startsWith(word));

/// The character trigrams of [text]; a shorter text is its own.
Set<String> trigrams(String text) => text.length < 3
    ? {if (text.isNotEmpty) text}
    : {for (var i = 0; i + 3 <= text.length; i++) text.substring(i, i + 3)};

double _overlap(Set<String> a, Set<String> b) {
  if (a.isEmpty || b.isEmpty) return 0;
  var shared = 0;
  for (final gram in a) {
    if (b.contains(gram)) shared++;
  }
  return shared / (a.length + b.length - shared);
}

/// How alike two payee names are, from 0 to 1 (see the library comment).
///
/// [weight] is what a distinctive word counts for, from 0 to 1; every word
/// counts the same without it.
double payeeSimilarity(
  PayeeName a,
  PayeeName b, {
  double Function(String word)? weight,
}) => _similarity(
  a,
  b,
  _overlap(trigrams(a.joined), trigrams(b.joined)),
  weight ?? (_) => 1,
);

/// [payeeSimilarity], with the share of their trigrams that [a] and [b]
/// have in common already counted as [spelling].
double _similarity(
  PayeeName a,
  PayeeName b,
  double spelling,
  double Function(String word) weight,
) {
  if (a.isEmpty || b.isEmpty) return 0;
  var shared = 0.0;
  var all = 0.0;
  for (final word in a.tokens) {
    final w = weight(word);
    all += w;
    if (b.tokens.contains(word)) shared += w;
  }
  for (final word in b.tokens) {
    if (!a.tokens.contains(word)) all += weight(word);
  }
  var core = all == 0 ? 0.0 : shared / all;
  if (core < 1) {
    if (a.joined == b.joined) {
      // The same letters spaced differently: "QUICK MART", "QUICKMART".
      core = 1;
    } else {
      if (spelling >= spellingMinSimilarity) core = math.max(core, spelling);
      core = math.min(core, partMatchMaxConfidence);
    }
  }
  final sameBranch =
      a.branch.length == b.branch.length && a.branch.containsAll(b.branch);
  return sameBranch ? core : core * otherBranchFactor;
}

/// A payee the person sorted by hand, which new payees are compared with.
class SortedPayee {
  const SortedPayee({
    required this.key,
    required this.name,
    required this.categoryId,
    this.otherNames = const [],
    this.numbers = const [],
  });

  /// Who it is, as `payeeKeys` names a payee: `payee:12`, `id:till:000111`
  /// or `name:tamu tamu hotel`. A transaction of this same payee is never
  /// matched with it: the person's choices for a payee already decide that.
  final String key;

  /// The name "Like …" shows.
  final String name;

  /// Other names messages print for the same payee.
  final List<String> otherNames;

  /// The category the person gave it; a subcategory stays one.
  final int categoryId;

  /// The numbers it is known by: its phone, till, paybill or account, and
  /// every one of a named payee's. None for a payee known by name alone.
  final List<PayeeIdentifier> numbers;

  @override
  bool operator ==(Object other) =>
      other is SortedPayee &&
      other.key == key &&
      other.name == name &&
      other.categoryId == categoryId &&
      _sameList(other.otherNames, otherNames) &&
      _sameList(other.numbers, numbers);

  @override
  int get hashCode => Object.hash(
    key,
    name,
    categoryId,
    Object.hashAll(otherNames),
    Object.hashAll(numbers),
  );
}

bool _sameList<T>(List<T> a, List<T> b) =>
    a.length == b.length && a.indexed.every((n) => n.$2 == b[n.$1]);

/// The sorted payee most like a new one.
class SimilarPayee {
  const SimilarPayee({
    required this.name,
    required this.categoryId,
    required this.similarity,
    this.numbers = const [],
  });

  /// The sorted payee's name, for "Like …".
  final String name;
  final int categoryId;

  /// From [similarMinConfidence] to 1.
  final double similarity;

  /// The sorted payee's [SortedPayee.numbers], to tell whether a new payee
  /// of the same name is on one of them.
  final List<PayeeIdentifier> numbers;
}

/// The payees the person has sorted by hand, indexed by their distinctive
/// words and trigrams, so a new name is compared only with the few that
/// share some, never with every one.
///
/// Built from one space's payees, it answers for that space alone.
class SimilarPayeeIndex {
  /// Indexes [sorted]. [allNames] are the names of every payee the person
  /// has, sorted or not: a word many of them carry weighs less.
  SimilarPayeeIndex(
    Iterable<SortedPayee> sorted, {
    Iterable<String> allNames = const [],
  }) : _payees = List.unmodifiable(sorted) {
    // One payee can print many names and many payees the same one: each
    // is tidied once, and a business counts once for all its branches.
    final tidied = <String, PayeeName>{};
    final counted = <String>{};
    PayeeName tidy(String raw) => tidied[raw] ??= () {
      final name = PayeeName.of(raw);
      if (!name.isEmpty && counted.add(name.words.join(' '))) {
        for (final word in name.tokens) {
          _carriers[word] = (_carriers[word] ?? 0) + 1;
        }
      }
      return name;
    }();

    for (var i = 0; i < _payees.length; i++) {
      final seen = <String>{};
      for (final raw in [_payees[i].name, ..._payees[i].otherNames]) {
        final name = tidy(raw);
        if (name.isEmpty || !seen.add(name._signature)) continue;
        final entry = _entries.length;
        final grams = trigrams(name.joined);
        _entries.add(_Entry(i, name, grams.length));
        for (final word in name.tokens) {
          (_byWord[word] ??= []).add(entry);
        }
        for (final gram in grams) {
          (_byGram[gram] ??= []).add(entry);
        }
      }
    }
    allNames.forEach(tidy);
    _carriers.forEach((word, carriers) {
      if (carriers > 2) _weights[word] = 1 / (1 + math.log(carriers - 1));
    });
  }

  final List<SortedPayee> _payees;
  final _entries = <_Entry>[];
  final _byWord = <String, List<int>>{};
  final _byGram = <String, List<int>>{};

  /// How many of the person's payees carry each distinctive word, and what
  /// the words more than two carry weigh.
  final _carriers = <String, int>{};
  final _weights = <String, double>{};

  /// Matches by name as printed: a scan or a list asks for the same payee
  /// again and again.
  final _matches = <String, List<_Match>>{};

  /// Whether no payee is sorted yet.
  bool get isEmpty => _entries.isEmpty;

  /// The numbers of the sorted payee [key] names (`payee:12`), or none when
  /// it is not sorted.
  List<PayeeIdentifier> numbersOf(String key) =>
      _byKey[key]?.numbers ?? const [];

  late final _byKey = {for (final payee in _payees) payee.key: payee};

  /// What [word] counts for: 1 while no more than two payees carry it,
  /// which the two being compared may be, and less the more do (0.59 at
  /// three, a half at four, a third at nine). So "JOHN" and "MAMA", and an
  /// estate many shops are named after, pull two names together less than
  /// a word only they have.
  double weight(String word) => _weights[word] ?? 1;

  /// The sorted payee most like [name], or null when none is alike enough,
  /// or when two as alike (within [similarTieMargin]) have different
  /// categories.
  ///
  /// Payees whose key is in [sameAs] are the payee itself and are left
  /// out, as are those whose category [fits] refuses.
  SimilarPayee? nearest(
    String name, {
    Iterable<String> sameAs = const [],
    bool Function(int categoryId)? fits,
  }) {
    if (isEmpty) return null;
    var matches = _matches[name];
    if (matches == null) {
      if (_matches.length >= _rememberedNames) _matches.clear();
      matches = _matches[name] = _matchesOf(PayeeName.of(name));
    }
    if (matches.isEmpty) return null;
    _Match? best;
    for (final match in matches) {
      final payee = _payees[match.payee];
      if (sameAs.contains(payee.key)) continue;
      if (fits != null && !fits(payee.categoryId)) continue;
      if (best == null) {
        best = match;
      } else if (best.similarity - match.similarity >= similarTieMargin) {
        break;
      } else if (payee.categoryId != _payees[best.payee].categoryId) {
        return null;
      }
    }
    if (best == null) return null;
    final payee = _payees[best.payee];
    return SimilarPayee(
      name: payee.name,
      categoryId: payee.categoryId,
      similarity: best.similarity,
      numbers: payee.numbers,
    );
  }

  /// The sorted payees at least [similarMinConfidence] like [name], best
  /// first, each once.
  List<_Match> _matchesOf(PayeeName name) {
    if (name.isEmpty) return const [];
    final grams = trigrams(name.joined);
    final candidates = <int>{};
    for (final word in name.tokens) {
      candidates.addAll(_byWord[word] ?? const []);
    }
    // Spelled or spaced differently, a name still shares most of its
    // trigrams.
    final shared = Uint16List(_entries.length);
    final needed = (grams.length * spellingMinSimilarity).ceil();
    for (final gram in grams) {
      for (final entry in _byGram[gram] ?? const <int>[]) {
        if (++shared[entry] == needed) candidates.add(entry);
      }
    }

    final best = <int, double>{};
    for (final index in candidates) {
      final entry = _entries[index];
      final both = shared[index];
      final similarity = _similarity(
        name,
        entry.name,
        both / (grams.length + entry.grams - both),
        weight,
      );
      if (similarity >= similarMinConfidence &&
          similarity > (best[entry.payee] ?? 0)) {
        best[entry.payee] = similarity;
      }
    }
    return [
      for (final MapEntry(:key, :value) in best.entries) _Match(key, value),
    ]..sort((a, b) {
      final bySimilarity = b.similarity.compareTo(a.similarity);
      return bySimilarity != 0 ? bySimilarity : a.payee.compareTo(b.payee);
    });
  }
}

/// How many names' matches an index remembers before starting over.
const _rememberedNames = 16384;

class _Entry {
  const _Entry(this.payee, this.name, this.grams);

  /// Index of the sorted payee it is a name of.
  final int payee;
  final PayeeName name;

  /// How many trigrams the name has.
  final int grams;
}

class _Match {
  const _Match(this.payee, this.similarity);

  final int payee;
  final double similarity;
}
