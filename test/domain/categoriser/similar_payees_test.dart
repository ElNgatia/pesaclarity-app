import 'package:flutter_test/flutter_test.dart';
import 'package:pesaclarity/src/domain/categoriser/similar_payees.dart';
import 'package:pesaclarity/src/domain/enums.dart';
import 'package:pesaclarity/src/domain/payees/payee_identifier.dart';

/// Every name here is made up.
double _alike(String a, String b, {SimilarPayeeIndex? among}) =>
    payeeSimilarity(PayeeName.of(a), PayeeName.of(b), weight: among?.weight);

SortedPayee _sorted(String name, int categoryId, {String? key}) =>
    SortedPayee(key: key ?? 'name:$name', name: name, categoryId: categoryId);

void main() {
  group('PayeeName', () {
    test('upper case, no punctuation, digits or single letters', () {
      final name = PayeeName.of("mama-pima's   Grocers (2) no.14 B");
      expect(name.words, ['MAMA', 'PIMAS', 'GROCERS', 'NO']);
      expect(name.branch, isEmpty);
      expect(name.joined, 'MAMAPIMASGROCERSNO');
    });

    test('a till or branch number and a masked phone number are dropped', () {
      expect(PayeeName.of('ZAWADI GREENS 2').words, ['ZAWADI', 'GREENS']);
      expect(PayeeName.of('TILL 000111 ZAWADI GREENS').words, [
        'ZAWADI',
        'GREENS',
      ]);
      expect(PayeeName.of('MFANO MOJA 0700***000').words, ['MFANO', 'MOJA']);
      expect(PayeeName.of('0700***000').isEmpty, isTrue);
      expect(PayeeName.of('').isEmpty, isTrue);
    });

    test('filler words go, a last one cut short too', () {
      expect(PayeeName.of('Bidii Hardware Ltd').words, ['BIDII', 'HARDWARE']);
      expect(
        PayeeName.of('THE ZAWADI SUPERMARKET AND STORES KENYA LIMITED').words,
        ['ZAWADI'],
      );
      expect(PayeeName.of('ZAWADI SUPERMARKE').words, ['ZAWADI']);
      expect(PayeeName.of('ZAWADI ENTERPRIS').words, ['ZAWADI']);
      // Only at the end, and only a filler word's beginning.
      expect(PayeeName.of('SUPERMA ZAWADI').words, ['SUPERMA', 'ZAWADI']);
      expect(PayeeName.of('ZAWADI SUPERB').words, ['ZAWADI', 'SUPERB']);
    });

    test('a name of filler words alone keeps them', () {
      expect(PayeeName.of('The Shop').words, ['THE', 'SHOP']);
    });

    test('places at the end are the branch, elsewhere part of the name', () {
      final branch = PayeeName.of('NAIVAS KILIMANI');
      expect(branch.words, ['NAIVAS']);
      expect(branch.branch, {'KILIMANI'});

      final street = PayeeName.of('Tamu Tamu Hotel, Thika Road');
      expect(street.words, ['TAMU', 'TAMU', 'HOTEL']);
      expect(street.tokens, {'TAMU', 'HOTEL'});
      expect(street.branch, {'THIKA', 'ROAD'});

      expect(PayeeName.of('KILIMANI PHARMACY').words, ['KILIMANI', 'PHARMACY']);
      expect(PayeeName.of('KILIMANI PHARMACY').branch, isEmpty);
      // A person called after a place, and a place alone.
      expect(PayeeName.of('KAREN MFANO').words, ['KAREN', 'MFANO']);
      expect(PayeeName.of('WESTLANDS').words, ['WESTLANDS']);
    });
  });

  group('payeeSimilarity', () {
    test('the same payee under another number or wording is 1', () {
      expect(_alike('NAIVAS KILIMANI', 'Naivas Kilimani 2'), 1);
      expect(_alike('BIDII HARDWARE LTD', 'BIDII HARDWARE'), 1);
      expect(_alike('MAMA PIMA STORES', 'MAMA PIMA SHOP'), 1);
      expect(_alike('EQUITY BANK', 'EQUITY BANK KENYA LIMITED'), 1);
      expect(_alike('MFANO MOJA', 'MFANO MOJA 0700***000'), 1);
      // The same letters, spaced differently.
      expect(_alike('PENDO MART', 'PENDOMART'), 1);
    });

    test('another branch of the same business is 0.9', () {
      expect(_alike('NAIVAS KILIMANI', 'NAIVAS WESTLANDS'), otherBranchFactor);
      expect(
        _alike('NAIVAS KILIMANI', 'NAIVAS SUPERMARKET WESTLANDS'),
        otherBranchFactor,
      );
      expect(_alike('NAIVAS KILIMANI', 'NAIVAS'), otherBranchFactor);
      expect(_alike('PENDO MART RUAKA', 'PENDOMART JUJA'), otherBranchFactor);
      expect(
        otherBranchFactor,
        greaterThanOrEqualTo(similarAutoApplyConfidence),
      );
    });

    test('a shared first name is not a match', () {
      expect(_alike('JOHN KAMAU', 'JOHN MWANGI'), closeTo(1 / 3, 1e-9));
      expect(_alike('MAMA PIMA', 'MAMA ZAWADI'), closeTo(1 / 3, 1e-9));
      expect(_alike('JOHN KAMAU', 'PETER KAMAU'), closeTo(1 / 3, 1e-9));
      expect(1 / 3, lessThan(similarMinConfidence));
    });

    test('a shared first word with another business after it is not', () {
      expect(_alike('EQUITY BANK', 'EQUITY AFIA'), closeTo(1 / 3, 1e-9));
      expect(_alike('ZAWADI GREENS', 'ZAWADI HARDWARE'), closeTo(1 / 3, 1e-9));
      // One word too many against one shared is a half: still nothing.
      expect(_alike('ZAWADI', 'ZAWADI HARDWARE'), 0.5);
      expect(0.5, lessThan(similarMinConfidence));
    });

    test('a place is only a branch after a name', () {
      expect(
        _alike('KILIMANI PHARMACY', 'WESTLANDS PHARMACY'),
        closeTo(1 / 3, 1e-9),
      );
      expect(_alike('UMOJA SACCO', 'STIMA SACCO'), closeTo(1 / 3, 1e-9));
      expect(_alike('NAIVAS KILIMANI', 'TAMU KILIMANI'), 0);
    });

    test('two shared words against one more is a suggestion', () {
      final alike = _alike('ZAWADI GREENS', 'ZAWADI GREENS GROCERS');
      expect(alike, closeTo(2 / 3, 1e-9));
      expect(alike, greaterThanOrEqualTo(similarMinConfidence));
      expect(alike, lessThan(similarAutoApplyConfidence));
    });

    test('spelling alone is at most a suggestion', () {
      // A name cut short, and a letter added.
      for (final (a, b) in [
        ('TAMU TAMU RESTAURANT', 'TAMU TAMU RESTAURA'),
        ('ZAWADI GREENS', 'ZAWADI GREEN'),
        ('NAIVAS', 'NAIVASS'),
      ]) {
        expect(_alike(a, b), partMatchMaxConfidence, reason: '$a, $b');
      }
      expect(partMatchMaxConfidence, lessThan(similarAutoApplyConfidence));
      expect(
        partMatchMaxConfidence,
        greaterThanOrEqualTo(similarMinConfidence),
      );
    });

    test('two people a letter apart are not the same', () {
      for (final (a, b) in [
        ('MARY WANJIKU', 'MARY WANJIRU'),
        ('PETER KAMAU', 'PETER KAMANDE'),
        ('MAMA NJERI', 'MAMA NJERU'),
        ('ELIZABETH WANJIKU', 'ELIZABETH WANJIRU'),
      ]) {
        expect(_alike(a, b), lessThan(similarMinConfidence), reason: '$a, $b');
      }
    });

    test('a word many payees carry weighs less', () {
      final index = SimilarPayeeIndex(
        const [],
        allNames: [
          'JOHN KAMAU',
          'JOHN MWANGI',
          'JOHN OTIENO',
          'JOHN NJOROGE',
          'PETER KAMAU',
          'MARY KAMAU',
          'ZAWADI GREENS KILIMANI',
          // The same payee again, and another branch, count once.
          'ZAWADI GREENS KILIMANI 2',
          'ZAWADI GREENS RUAKA',
          'ZAWADI GREENS GROCERS',
        ],
      );
      // Two payees carry it at most: the two compared may be both.
      expect(index.weight('ZAWADI'), 1);
      expect(index.weight('NEVERSEEN'), 1);
      expect(index.weight('KAMAU'), closeTo(0.59, 0.01));
      expect(index.weight('JOHN'), closeTo(0.48, 0.01));

      // Sharing common names pulls two people together less...
      expect(
        _alike('JOHN KAMAU', 'JOHN KAMAU KARIUKI', among: index),
        lessThan(similarMinConfidence),
      );
      expect(_alike('JOHN KAMAU', 'JOHN KAMAU KARIUKI'), closeTo(2 / 3, 1e-9));
      // ...and a common word that differs keeps them apart less.
      expect(
        _alike('ZAWADI JOHN', 'ZAWADI', among: index),
        greaterThan(similarMinConfidence),
      );
      // However common the word, one word more is never the same name.
      expect(
        _alike('ZAWADI GREENS', 'ZAWADI GREENS JOHN', among: index),
        partMatchMaxConfidence,
      );
      // The same name is still the same name. Two people can share it: on
      // another number the suggester asks (`suggester_similar_test.dart`).
      expect(_alike('JOHN KAMAU', 'JOHN KAMAU', among: index), 1);
      expect(
        _alike('JOHN KAMAU', 'JOHN MWANGI', among: index),
        lessThan(1 / 3),
      );
      // A name counted among the payees or not compares the same.
      expect(
        _alike('ZAWADI GREENS', 'ZAWADI GREENS GROCERS', among: index),
        closeTo(2 / 3, 1e-9),
      );
    });
  });

  group('SimilarPayeeIndex', () {
    const groceries = 1;
    const rent = 2;
    const fuel = 3;
    const household = 11;

    test('nothing sorted, nothing found', () {
      final index = SimilarPayeeIndex(const []);
      expect(index.isEmpty, isTrue);
      expect(index.nearest('NAIVAS WESTLANDS'), isNull);
    });

    test('a new branch takes the sorted branch category', () {
      final index = SimilarPayeeIndex([
        _sorted('NAIVAS KILIMANI', groceries),
        _sorted('JOHN KAMAU', rent),
        _sorted('EQUITY BANK', fuel),
      ]);
      final match = index.nearest('NAIVAS WESTLANDS')!;
      expect(match.name, 'NAIVAS KILIMANI');
      expect(match.categoryId, groceries);
      expect(match.similarity, otherBranchFactor);

      expect(index.nearest('JOHN MWANGI'), isNull);
      expect(index.nearest('EQUITY AFIA'), isNull);
      expect(index.nearest('TAMU TAMU HOTEL'), isNull);
      expect(index.nearest('0700***000'), isNull);
    });

    test('the bands: applied, suggested, nothing', () {
      final index = SimilarPayeeIndex([_sorted('ZAWADI GREENS RUAKA', 1)]);
      double? alike(String name) => index.nearest(name)?.similarity;

      expect(alike('ZAWADI GREENS RUAKA 2'), 1);
      expect(alike('ZAWADI GREENS JUJA'), 0.9);
      expect(
        alike('ZAWADI GREENS JUJA')! >= similarAutoApplyConfidence,
        isTrue,
      );

      expect(alike('ZAWADI GREEN RUAKA'), 0.8);
      expect(alike('ZAWADI GREENS GROCERS RUAKA'), closeTo(2 / 3, 1e-9));
      expect(alike('ZAWADI GREEN RUAKA')! < similarAutoApplyConfidence, isTrue);

      // Under the floor: one shared word.
      expect(alike('ZAWADI HARDWARE RUAKA'), isNull);
      expect(alike('ZAWADI RUAKA'), isNull);
      expect(alike('GREENS BUTCHERY'), isNull);
    });

    test('a subcategory comes back as that subcategory', () {
      final index = SimilarPayeeIndex([_sorted('NAIVAS KILIMANI', household)]);
      expect(index.nearest('NAIVAS WESTLANDS')!.categoryId, household);
    });

    test('the same branch wins over another', () {
      final index = SimilarPayeeIndex([
        _sorted('NAIVAS KILIMANI', groceries),
        _sorted('NAIVAS WESTLANDS', household),
      ]);
      expect(index.nearest('NAIVAS KILIMANI 2')!.categoryId, groceries);
      expect(index.nearest('NAIVAS WESTLANDS 3')!.categoryId, household);
    });

    test('two categories as alike give nothing', () {
      final index = SimilarPayeeIndex([
        _sorted('NAIVAS KILIMANI', groceries),
        _sorted('NAIVAS WESTLANDS', household),
        _sorted('JOHN KAMAU', rent, key: 'id:phone:0700***001'),
        _sorted('JOHN KAMAU', fuel, key: 'id:phone:0700***002'),
      ]);
      // Neither branch: both are 0.9 away.
      expect(index.nearest('NAIVAS RUAKA'), isNull);
      // Two people of the same name, sorted differently.
      expect(index.nearest('JOHN KAMAU'), isNull);
    });

    test('several alike with one category agree', () {
      final index = SimilarPayeeIndex([
        _sorted('NAIVAS KILIMANI', groceries),
        _sorted('NAIVAS WESTLANDS', groceries),
      ]);
      final match = index.nearest('NAIVAS RUAKA')!;
      expect(match.categoryId, groceries);
      expect(match.name, 'NAIVAS KILIMANI');
    });

    test('the payee itself is left out', () {
      final index = SimilarPayeeIndex([
        _sorted('NAIVAS KILIMANI', groceries, key: 'id:till:000111'),
        _sorted('NAIVAS WESTLANDS', household, key: 'payee:7'),
      ]);
      expect(
        index.nearest('NAIVAS KILIMANI', sameAs: ['id:till:000111'])!.name,
        'NAIVAS WESTLANDS',
      );
      expect(
        index.nearest('NAIVAS KILIMANI', sameAs: ['payee:7'])!.name,
        'NAIVAS KILIMANI',
      );
      expect(
        index.nearest('NAIVAS KILIMANI', sameAs: ['id:till:000111', 'payee:7']),
        isNull,
      );
    });

    test('a category that does not fit is passed over, ties included', () {
      final index = SimilarPayeeIndex([
        _sorted('NAIVAS KILIMANI', groceries),
        _sorted('NAIVAS WESTLANDS', household),
      ]);
      final match = index.nearest(
        'NAIVAS RUAKA',
        fits: (id) => id != groceries,
      );
      expect(match!.categoryId, household);
      expect(index.nearest('NAIVAS RUAKA', fits: (_) => false), isNull);
    });

    test('a match says which numbers the payee is known by', () {
      const phone = PayeeIdentifier.stored(
        PayeeIdentifierKind.phone,
        '0700***001',
      );
      final index = SimilarPayeeIndex([
        const SortedPayee(
          key: 'id:phone:0700***001',
          name: 'JOHN KAMAU',
          categoryId: rent,
          numbers: [phone],
        ),
        _sorted('NAIVAS KILIMANI', groceries),
      ]);
      // Alike by name: whether the number differs is the suggester's.
      final match = index.nearest('JOHN KAMAU')!;
      expect(match.similarity, 1);
      expect(match.numbers, [phone]);
      expect(index.nearest('NAIVAS WESTLANDS')!.numbers, isEmpty);
      expect(index.numbersOf('id:phone:0700***001'), [phone]);
      expect(index.numbersOf('payee:9'), isEmpty);
    });

    test('a payee is found by any name messages print for it', () {
      final index = SimilarPayeeIndex(const [
        SortedPayee(
          key: 'payee:3',
          name: 'Mama Pima',
          otherNames: ['PIMA WANGARI GROCERS', 'PIMA WANGARI GROCERS 2'],
          categoryId: groceries,
        ),
      ]);
      final match = index.nearest('PIMA WANGARI GROCERS RUAKA')!;
      expect(match.name, 'Mama Pima');
      expect(match.similarity, otherBranchFactor);
      expect(index.nearest('MAMA PIMA SHOP')!.similarity, 1);
    });
  });
}
