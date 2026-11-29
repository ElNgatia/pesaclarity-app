// A small Dart tokenizer for the checks in tool/ (layers.dart reads the
// import lines with it, duplication.dart compares the code). It does not
// parse Dart; it only has to be right about where comments and string
// literals start and end, so that an `import` inside a comment or a string
// is never taken for a real one.
//
// Only dart:core, so the checks run with a bare Dart SDK and need no pub get.

enum TokenKind { word, number, string, symbol }

class Token {
  const Token(this.kind, this.text, this.line, this.endLine);

  final TokenKind kind;

  /// The source text. A string keeps its quotes and whatever it interpolates.
  final String text;

  /// The 1-based lines the token starts and ends on (they differ only for a
  /// string that runs over several lines).
  final int line;
  final int endLine;

  bool isWord(String word) => kind == TokenKind.word && text == word;
  bool isSymbol(String symbol) => kind == TokenKind.symbol && text == symbol;

  @override
  String toString() => '$text@$line';
}

/// The tokens of [source], without whitespace and comments.
List<Token> tokenize(String source) => _Lexer(source).run();

/// An `import`, `export` or `part` line: every file or library it names (an
/// import with `if (dart.library.io) '...'` names more than one).
class Directive {
  const Directive(this.keyword, this.uris, this.line);

  final String keyword;
  final List<String> uris;
  final int line;
}

/// The directives at the top of a file, and the index of the first token
/// after them (where the declarations start).
({List<Directive> directives, int bodyStart}) readDirectives(
  List<Token> tokens,
) {
  const keywords = {'library', 'import', 'export', 'part'};
  final directives = <Directive>[];
  var i = 0;
  while (i < tokens.length &&
      tokens[i].kind == TokenKind.word &&
      keywords.contains(tokens[i].text)) {
    final start = tokens[i];
    var end = i + 1;
    while (end < tokens.length && !tokens[end].isSymbol(';')) {
      end++;
    }
    // `part of` names the file this one belongs to, not one it depends on.
    final partOf = i + 1 < tokens.length && tokens[i + 1].isWord('of');
    final names =
        start.text == 'import' ||
        start.text == 'export' ||
        (start.text == 'part' && !partOf);
    if (names) {
      directives.add(
        Directive(start.text, [
          for (final token in tokens.sublist(i + 1, end))
            if (token.kind == TokenKind.string) _unquote(token.text),
        ], start.line),
      );
    }
    i = end + 1;
  }
  return (
    directives: directives,
    bodyStart: i > tokens.length ? tokens.length : i,
  );
}

String _unquote(String literal) {
  final text = literal.startsWith('r') ? literal.substring(1) : literal;
  final quotes = text.startsWith("'''") || text.startsWith('"""') ? 3 : 1;
  return text.substring(quotes, text.length - quotes);
}

const _lf = 0x0A;
const _slash = 0x2F;
const _star = 0x2A;
const _backslash = 0x5C;
const _dollar = 0x24;
const _single = 0x27;
const _double = 0x22;
const _openBrace = 0x7B;
const _closeBrace = 0x7D;
const _dot = 0x2E;
const _underscore = 0x5F;
const _lowerR = 0x72;

bool _isDigit(int c) => c >= 0x30 && c <= 0x39;
bool _isLetter(int c) =>
    (c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A) || c > 0x7F;
bool _isWordStart(int c) => _isLetter(c) || c == _underscore || c == _dollar;
bool _isWordPart(int c) => _isWordStart(c) || _isDigit(c);
bool _isSpace(int c) => c == 0x20 || c == 0x09 || c == _lf || c == 0x0D;
bool _isQuote(int c) => c == _single || c == _double;

class _Lexer {
  _Lexer(this._src);

  final String _src;
  final _tokens = <Token>[];
  int _i = 0;
  int _line = 1;

  int _at(int index) =>
      index >= 0 && index < _src.length ? _src.codeUnitAt(index) : 0;

  List<Token> run() {
    while (_i < _src.length) {
      final c = _at(_i);
      if (c == _lf) {
        _line++;
        _i++;
      } else if (_isSpace(c)) {
        _i++;
      } else if (!_skipComment()) {
        final start = _i;
        final line = _line;
        final kind = _readToken(c);
        _tokens.add(Token(kind, _src.substring(start, _i), line, _line));
      }
    }
    return _tokens;
  }

  TokenKind _readToken(int c) {
    if (_isQuote(c)) {
      _readString(raw: false);
      return TokenKind.string;
    }
    if (c == _lowerR && _isQuote(_at(_i + 1))) {
      _i++;
      _readString(raw: true);
      return TokenKind.string;
    }
    if (_isWordStart(c)) {
      while (_isWordPart(_at(_i))) {
        _i++;
      }
      return TokenKind.word;
    }
    if (_isDigit(c) || (c == _dot && _isDigit(_at(_i + 1)))) {
      _readNumber();
      return TokenKind.number;
    }
    _i++;
    return TokenKind.symbol;
  }

  /// Skips a `//` or `/* */` comment at the cursor; false when there is none.
  bool _skipComment() {
    if (_at(_i) != _slash) return false;
    final next = _at(_i + 1);
    if (next == _slash) {
      while (_i < _src.length && _at(_i) != _lf) {
        _i++;
      }
      return true;
    }
    if (next != _star) return false;
    // Block comments nest in Dart.
    var depth = 1;
    _i += 2;
    while (_i < _src.length && depth > 0) {
      final c = _at(_i);
      if (c == _slash && _at(_i + 1) == _star) {
        depth++;
        _i += 2;
      } else if (c == _star && _at(_i + 1) == _slash) {
        depth--;
        _i += 2;
      } else {
        if (c == _lf) _line++;
        _i++;
      }
    }
    return true;
  }

  void _readNumber() {
    final hex = _src.startsWith('0x', _i) || _src.startsWith('0X', _i);
    while (_i < _src.length) {
      final c = _at(_i);
      final previous = _at(_i - 1);
      final exponentSign =
          !hex &&
          (c == 0x2B || c == 0x2D) &&
          (previous == 0x65 || previous == 0x45);
      if (_isWordPart(c) ||
          exponentSign ||
          (c == _dot && _isDigit(_at(_i + 1)))) {
        _i++;
      } else {
        break;
      }
    }
  }

  /// Reads the string whose opening quote is at the cursor, to the end of
  /// its closing quote.
  void _readString({required bool raw}) {
    final quote = _at(_i);
    final triple = _at(_i + 1) == quote && _at(_i + 2) == quote;
    _i += triple ? 3 : 1;
    while (_i < _src.length) {
      final c = _at(_i);
      if (c == quote &&
          (!triple || (_at(_i + 1) == quote && _at(_i + 2) == quote))) {
        _i += triple ? 3 : 1;
        return;
      }
      if (c == _lf) {
        // A one-line string that never closes: stop at the line's end
        // instead of swallowing the rest of the file.
        if (!triple) return;
        _line++;
        _i++;
      } else if (!raw && c == _backslash) {
        if (_at(_i + 1) == _lf) _line++;
        _i += 2;
      } else if (!raw && c == _dollar && _at(_i + 1) == _openBrace) {
        _i += 2;
        _skipInterpolation();
      } else {
        _i++;
      }
    }
  }

  /// Skips the expression of a `${...}`, to after its closing brace. The
  /// expression is code: it can hold strings, comments and braces of its own.
  void _skipInterpolation() {
    var depth = 1;
    while (_i < _src.length && depth > 0) {
      final c = _at(_i);
      if (c == _lf) {
        _line++;
        _i++;
      } else if (_isQuote(c)) {
        _readString(raw: false);
      } else if (c == _lowerR &&
          _isQuote(_at(_i + 1)) &&
          !_isWordPart(_at(_i - 1))) {
        _i++;
        _readString(raw: true);
      } else if (_skipComment()) {
        // Skipped.
      } else {
        if (c == _openBrace) depth++;
        if (c == _closeBrace) depth--;
        _i++;
      }
    }
  }
}
