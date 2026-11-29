// The duplication check (tool/duplication.dart): what counts as a repeated
// block, how its lines are counted, the list of repeats and the budget.

import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';

import '../../tool/dart_tokens.dart';
import '../../tool/duplication.dart';

/// A function of 45 tokens on 8 lines.
String _function(String name) =>
    '''
int $name(int a, int b) {
  final sum = a + b;
  final product = a * b;
  if (sum > product) {
    return sum - product;
  }
  return product - sum + 1;
}
''';

/// Another, of 60 tokens on 8 lines.
String _otherFunction(String name) =>
    '''
String $name(List<String> words, {required bool short}) {
  final out = StringBuffer();
  for (final word in words) {
    if (short && word.length > 3) continue;
    out.write(word);
  }
  return out.toString();
}
''';

Report _find(Map<String, String> sources, {int minTokens = 30}) =>
    findDuplication(sources, minTokens: minTokens);

void main() {
  group('findDuplication', () {
    test('counts a block that appears twice, in both places', () {
      final report = _find({
        'lib/a.dart': 'import "x.dart";\n\n${_function('same')}',
        'lib/b.dart': '${_function('same')}\nvoid other() {}\n',
      });

      expect(report.duplicatedLines, 16);
      expect(report.codeLines, 17);
      expect(report.clusters, hasLength(1));
      final cluster = report.clusters.single;
      expect(cluster.tokens, 45);
      expect(cluster.lines, 8);
      expect(cluster.saving, 8);
      expect(cluster.occurrences.map((o) => '$o'), [
        'lib/a.dart:3-10',
        'lib/b.dart:1-8',
      ]);
    });

    test('layout, comments and the values of literals do not hide a copy', () {
      const first = '''
String label(int count, String name) {
  if (count == 0) return 'Nothing for \$name yet';
  final total = count * 100 + 7;
  return 'There are \$total for \$name, of \${count + 1}';
}
''';
      const second = '''
String label(int count,
    String name) {
  // Says how many.
  if (count == 0)
    return "None";
  final total = count * 250 + 0x10; /* a different rate */
  return 'Only a few';
}
''';
      final report = _find({'lib/a.dart': first, 'lib/b.dart': second});

      expect(report.clusters.single.occurrences.map((o) => '$o'), [
        'lib/a.dart:1-5',
        'lib/b.dart:1-8',
      ]);
      // The comment line in b has no code on it.
      expect(report.codeLines, 5 + 7);
      expect(report.duplicatedLines, 5 + 7);
    });

    test('a block with another name in it is another block', () {
      final renamed = _function('same').replaceAll('product', 'times');
      final report = _find({
        'lib/a.dart': _function('same'),
        'lib/b.dart': renamed,
      });

      expect(report.duplicatedLines, 0);
      expect(report.clusters, isEmpty);
    });

    test('a repeat shorter than the window does not count', () {
      final sources = {
        'lib/a.dart': _function('same'),
        'lib/b.dart': _function('same'),
      };

      expect(_find(sources, minTokens: 45).duplicatedLines, 16);
      expect(_find(sources, minTokens: 46).duplicatedLines, 0);
    });

    test('only the lines wholly inside the repeat are counted', () {
      // The first line differs (the name), so the repeat starts on it but
      // does not hold all of it.
      final report = _find({
        'lib/a.dart': _function('one'),
        'lib/b.dart': _function('two'),
      });

      expect(report.clusters.single.tokens, 43);
      expect(report.duplicatedLines, 14);
      expect(report.codeLines, 16);
      expect(report.share, 14 / 16);
    });

    test('a table of values is not a repeated block', () {
      final rows = [
        for (var i = 0; i < 40; i++) "  Row('name $i', $i, kind: Kind.plain),",
      ].join('\n');
      final sources = {
        'lib/a.dart': 'const a = [\n$rows\n];\n',
        'lib/b.dart': 'final b = {\n$rows\n};\n',
      };

      expect(_find(sources).duplicatedLines, 0);
      expect(
        findDuplication(
          sources,
          minTokens: 30,
          minDistinctTokens: 1,
        ).duplicatedLines,
        80,
      );
    });

    test('import lines are not code, however alike', () {
      final imports = [
        for (var i = 0; i < 30; i++) "import 'package:p$i/p$i.dart' as p$i;",
      ].join('\n');
      final report = _find({
        'lib/a.dart': '$imports\nint a = 1;\n',
        'lib/b.dart': '$imports\nint b = 2;\n',
      });

      expect(report.codeLines, 2);
      expect(report.duplicatedLines, 0);
    });

    test('three copies are one block, and two of them could go', () {
      final report = _find({
        'lib/a.dart': _function('same'),
        'lib/b.dart': 'int before = 0;\n${_function('same')}',
        'lib/c.dart': _function('same'),
      });

      final cluster = report.clusters.single;
      expect(cluster.occurrences, hasLength(3));
      expect(cluster.saving, 16);
      expect(report.duplicatedLines, 24);
    });

    test('a copy inside the same file counts', () {
      final report = _find({
        'lib/a.dart':
            '${_function('same')}\nint between = 0;\n\n${_function('same')}',
      });

      expect(report.clusters.single.occurrences.map((o) => '$o'), [
        'lib/a.dart:1-8',
        'lib/a.dart:12-19',
      ]);
    });

    test('a run is not a copy of itself moved along a little', () {
      // 14 tokens a line. With a window of two lines, three lines hold two
      // windows that overlap; four hold two that do not.
      const line = 'check(first, second, third: [fourth, fifth]);\n';
      Report of(int lines) =>
          _find({'lib/a.dart': line * lines}, minTokens: 28);

      expect(of(3).duplicatedLines, 0);
      expect(of(4).duplicatedLines, 4);
    });

    test('lists the bigger saving first, each copy once', () {
      final small = _function('small');
      final big = _otherFunction('big');
      final report = _find({
        'lib/a.dart': '$small\nint a = 0;\n$big',
        'lib/b.dart': '$big\nint b = 0;\n$small',
        'lib/c.dart': small,
      });

      expect(listClusters(report), '''
1. 3 copies of 8 lines (45 tokens), 16 to save
   lib/a.dart:1-8
   lib/b.dart:11-18
   lib/c.dart:1-8
2. 2 copies of 8 lines (60 tokens), 8 to save
   lib/a.dart:11-18
   lib/b.dart:1-8
''');
      expect(
        describe(report),
        '40 duplicated lines of 42 (95.2%), in 2 repeated blocks',
      );
    });

    test('agrees with a slow count on random files', () {
      // Every pair of windows compared one by one, on files put together
      // from a few statements, so they repeat in every way they can.
      const statements = [
        'final a = first + second;',
        'if (a > limit) return a;',
        'total += a * rate;',
        'log(a, total);',
        'return total;',
        'for (final item in items) add(item);',
      ];
      final random = Random(7);
      var partly = 0;
      for (var round = 0; round < 40; round++) {
        final sources = {
          for (var file = 0; file < 3; file++)
            'lib/f$file.dart': [
              for (var i = 0; i < 6 + random.nextInt(30); i++)
                statements[random.nextInt(statements.length)],
            ].join('\n'),
        };
        final window = 12 + random.nextInt(20);
        final distinct = 1 + random.nextInt(12);

        final report = findDuplication(
          sources,
          minTokens: window,
          minDistinctTokens: distinct,
        );

        expect(
          report.duplicatedLines,
          _slowCount(sources, window, distinct),
          reason: 'round $round, window $window, distinct $distinct',
        );
        final some = report.duplicatedLines > 0;
        if (some && report.duplicatedLines < report.codeLines) partly++;
      }
      // Most rounds have repeats and lines outside them, or the count
      // above would prove little.
      expect(partly, greaterThan(20));
    });
  });

  group('what is read', () {
    test('generated code, localisation tables and fixtures are skipped', () {
      expect(isSkipped('lib/src/data/database/app_database.g.dart'), isTrue);
      expect(isSkipped('lib/src/model.freezed.dart'), isTrue);
      expect(isSkipped('lib/l10n/messages_sw.dart'), isTrue);
      expect(isSkipped('lib/src/l10n/app_localizations_en.dart'), isTrue);
      expect(isSkipped('lib/src/app_localizations.dart'), isTrue);
      expect(isSkipped('test/fixtures/month.dart'), isTrue);
      expect(isSkipped('test/helpers/fixtures.dart'), isTrue);

      expect(isSkipped('lib/src/domain/ledger/balances.dart'), isFalse);
      expect(isSkipped('lib/src/features/sms/data/sms_gateway.dart'), isFalse);
    });

    test('a file that says a tool wrote it is skipped', () {
      expect(
        isGenerated('// Generated by tool/currencies.py. Do not edit.\n'),
        isTrue,
      );
      expect(isGenerated('// GENERATED CODE - DO NOT EDIT\n\nint a;'), isTrue);
      expect(isGenerated('// Money in minor units.\nclass Money {}'), isFalse);
      expect(
        isGenerated('${'int a = 0;\n' * 5}// Please do not edit below.\n'),
        isFalse,
      );
    });
  });

  group('the budget', () {
    late Directory root;
    late StringBuffer out;
    late StringBuffer err;

    int check([List<String> args = const []]) =>
        run(args, root.path, out: out, err: err);

    File budget() => File('${root.path}/$budgetPath');

    void write(String path, String content) => File('${root.path}/$path')
      ..createSync(recursive: true)
      ..writeAsStringSync(content);

    setUp(() {
      root = Directory.systemTemp.createTempSync('duplication_test');
      out = StringBuffer();
      err = StringBuffer();
      // 16 duplicated lines at the default window.
      final twice = _function('same') * 2;
      write('lib/a.dart', twice);
      write('lib/b.dart', twice);
    });

    tearDown(() => root.deleteSync(recursive: true));

    test('is read from its file, comments and all', () {
      expect(parseBudget(budgetFile(1083)), 1083);
      expect(parseBudget('# nothing here\n'), isNull);
      expect(parseBudget('duplicated_lines=12 lines'), isNull);
    });

    test('passes at the budget and under it', () {
      write(budgetPath, budgetFile(32));
      expect(check(), 0);
      expect('$out', contains('32 duplicated lines of 32 (100.0%)'));

      write(budgetPath, budgetFile(40));
      expect(check(), 0);
      expect('$out', contains('--lower'));
      expect(parseBudget(budget().readAsStringSync()), 40);
    });

    test('fails over the budget, and says how to see the repeats', () {
      write(budgetPath, budgetFile(31));

      expect(check(), 1);
      expect('$err', contains('32 duplicated lines, and the budget is 31'));
      expect('$err', contains('--clusters'));
    });

    test('fails without a budget', () {
      expect(check(), 1);
      expect('$err', contains(budgetPath));
    });

    test('--lower writes the figure when it is lower, never when higher', () {
      write(budgetPath, budgetFile(40));
      expect(check(['--lower']), 0);
      expect(parseBudget(budget().readAsStringSync()), 32);

      write(budgetPath, budgetFile(20));
      expect(check(['--lower']), 1);
      expect(parseBudget(budget().readAsStringSync()), 20);
    });

    test('--clusters lists the repeats', () {
      write(budgetPath, budgetFile(32));

      expect(check(['--clusters']), 0);
      expect(
        '$out',
        contains('1. 2 copies of 16 lines (90 tokens), 16 to save'),
      );
      expect('$out', contains('lib/b.dart:1-16'));
    });

    test('another folder or window is a report: it never fails', () {
      write(budgetPath, budgetFile(0));
      write('test/a_test.dart', _function('same'));
      write('test/b_test.dart', _function('same'));

      expect(check(['test', '--min-tokens', '40']), 0);
      expect('$out', contains('16 duplicated lines of 16'));
      expect(check(['--min-tokens', '40']), 0);
      expect('$err', isEmpty);
    });

    test('an option it does not know is an error', () {
      expect(check(['--raise']), 2);
      expect(check(['--min-tokens', 'few']), 2);
    });
  });
}

/// The duplicated lines of [sources], one statement a line, by comparing
/// every window with every other.
int _slowCount(Map<String, String> sources, int window, int distinct) {
  final files = [
    for (final path in sources.keys.toList()..sort()) tokenize(sources[path]!),
  ];
  bool counts(List<Token> tokens, int at) =>
      {for (final t in tokens.sublist(at, at + window)) t.text}.length >=
      distinct;
  bool same(List<Token> a, int i, List<Token> b, int j) {
    for (var k = 0; k < window; k++) {
      if (a[i + k].text != b[j + k].text) return false;
    }
    return true;
  }

  var lines = 0;
  for (final tokens in files) {
    final covered = List.filled(tokens.length, false);
    for (var i = 0; i + window <= tokens.length; i++) {
      if (!counts(tokens, i)) continue;
      final repeated = files.any((other) {
        for (var j = 0; j + window <= other.length; j++) {
          final apart = !identical(other, tokens) || (i - j).abs() >= window;
          if (apart && same(tokens, i, other, j)) return true;
        }
        return false;
      });
      if (repeated) covered.fillRange(i, i + window, true);
    }
    final byLine = <int, bool>{};
    for (var i = 0; i < tokens.length; i++) {
      byLine[tokens[i].line] = (byLine[tokens[i].line] ?? true) && covered[i];
    }
    lines += byLine.values.where((all) => all).length;
  }
  return lines;
}
