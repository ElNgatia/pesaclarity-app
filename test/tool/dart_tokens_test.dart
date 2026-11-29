// The tokenizer the checks in tool/ read Dart with (tool/dart_tokens.dart):
// where comments and strings start and end, and the import lines.

import 'package:flutter_test/flutter_test.dart';

import '../../tool/dart_tokens.dart';

List<String> _texts(String source) => [
  for (final token in tokenize(source)) token.text,
];

void main() {
  group('tokenize', () {
    test('drops whitespace and comments, nested ones too', () {
      expect(
        _texts('''
          // a line
          a /* one /* two */ still one */ = 1; /// doc
        '''),
        ['a', '=', '1', ';'],
      );
    });

    test('keeps a string whole, quotes and slashes inside it too', () {
      final tokens = tokenize(r'''f('it\'s // not a comment', "a'b");''');
      expect(
        [
          for (final token in tokens)
            if (token.kind == TokenKind.string) token.text,
        ],
        [r"'it\'s // not a comment'", '"a\'b"'],
      );
    });

    test('reads through an interpolation with strings and braces in it', () {
      final tokens = tokenize(r'''x = 'a ${m['k'] ?? {1: '}'}} b'; y;''');
      expect(tokens.map((token) => token.kind), [
        TokenKind.word,
        TokenKind.symbol,
        TokenKind.string,
        TokenKind.symbol,
        TokenKind.word,
        TokenKind.symbol,
      ]);
    });

    test('a raw string has no escapes and no interpolation', () {
      expect(_texts(r"a(r'\', r'${');"), [
        'a',
        '(',
        r"r'\'",
        ',',
        r"r'${'",
        ')',
        ';',
      ]);
    });

    test('a string over several lines knows both its lines', () {
      final tokens = tokenize("a\n'''one\ntwo\nthree''' b");
      expect(tokens[1].kind, TokenKind.string);
      expect((tokens[1].line, tokens[1].endLine), (2, 4));
      expect(tokens[2].line, 4);
    });

    test('a one-line string that never closes ends with its line', () {
      expect(_texts("a = 'oops\nb;"), ['a', '=', "'oops", 'b', ';']);
    });

    test('numbers are one token each', () {
      final tokens = tokenize('1 2.5 0xFF 1e-3 1_000 .5 3.isEven');
      expect(
        [
          for (final token in tokens)
            if (token.kind == TokenKind.number) token.text,
        ],
        ['1', '2.5', '0xFF', '1e-3', '1_000', '.5', '3'],
      );
    });
  });

  group('readDirectives', () {
    test('reads imports, exports and parts, and where the code starts', () {
      final tokens = tokenize('''
        library;

        import 'dart:io';
        import 'package:a/a.dart' as a show B;
        export "b.dart";
        part 'c.g.dart';

        void main() {}
      ''');
      final read = readDirectives(tokens);
      expect(
        [for (final d in read.directives) '${d.line} ${d.keyword} ${d.uris}'],
        [
          '3 import [dart:io]',
          '4 import [package:a/a.dart]',
          '5 export [b.dart]',
          '6 part [c.g.dart]',
        ],
      );
      expect(tokens[read.bodyStart].text, 'void');
    });

    test('an import that depends on the platform names every file', () {
      final read = readDirectives(
        tokenize("import 'stub.dart' if (dart.library.io) 'io.dart';"),
      );
      expect(read.directives.single.uris, ['stub.dart', 'io.dart']);
    });

    test('part of names no file this one depends on', () {
      final read = readDirectives(tokenize("part of 'parent.dart';\nint x;"));
      expect(read.directives, isEmpty);
      expect(read.bodyStart, 4);
    });

    test('an import in a comment, a string or the code is not one', () {
      final read = readDirectives(
        tokenize('''
          // import 'commented.dart';
          /* import 'blocked.dart'; */
          import 'real.dart';
          const text = "import 'quoted.dart';";
          void import() {}
        '''),
      );
      expect(read.directives.single.uris, ['real.dart']);
    });

    test('a file with nothing after its imports', () {
      final tokens = tokenize("import 'a.dart';");
      expect(readDirectives(tokens).bodyStart, tokens.length);
    });
  });
}
