// Finds repeated blocks of code in lib/ and holds their total to a budget
// (CONTRIBUTING.md, Architecture). tool/check runs it.
//
// How it compares: each file is cut into tokens; comments, whitespace and
// the import lines are dropped, every string becomes one token and every
// number another, so two blocks that differ only in layout, comments or
// literals count as the same. A block is repeated when a run of at least
// [minTokens] tokens appears twice. Runs with very few different tokens
// (tables of values) are not counted.
//
// The figure is the number of lines that lie wholly inside repeated blocks,
// every copy counted. tool/duplication_budget.txt holds the most the check
// allows; it fails when the code goes over it.
//
// Only dart:io, so it runs with a bare Dart SDK and needs no pub get.

import 'dart:collection';
import 'dart:io';
import 'dart:typed_data';

import 'dart_tokens.dart';

const usage =
    '''
Usage: dart tool/duplication.dart [options] [DIR ...]

Checks the duplicated lines in lib/ against the budget, or reports on the
directories given (a report on other directories never fails).

  --clusters      list every repeated block, the biggest saving first
  --lower         make today's figure the budget, when it is lower
  --min-tokens N  shortest run that counts as a repeat (default $minTokens)
''';

/// The shortest repeated run that counts, in tokens: about a dozen formatted
/// lines. Shorter and every `Padding(child: Column(children: [` is a
/// "repeat"; longer and copied methods slip through.
const minTokens = 75;

/// A window needs at least this many different tokens to count, which
/// leaves out tables: lists of values and rows of `Foo('a', 1),`.
const minDistinctTokens = 12;

const budgetPath = 'tool/duplication_budget.txt';
const _budgetKey = 'duplicated_lines';

/// Code that people do not write by hand or that is data, not logic:
/// generated files, localisation tables and test fixtures.
bool isSkipped(String path) {
  const generated = ['.g.dart', '.freezed.dart', '.gr.dart', '.mocks.dart'];
  if (generated.any(path.endsWith)) return true;
  final parts = path.split('/');
  const folders = {'l10n', 'generated', 'fixtures'};
  if (parts.any(folders.contains)) return true;
  final name = parts.last;
  return name == 'fixtures.dart' || name.startsWith('app_localizations');
}

/// Whether [source] says at its top that a tool wrote it ("Do not edit"),
/// as lib/src/core/money/currency_data.dart does.
bool isGenerated(String source) {
  final top = source.split('\n').take(5).join('\n').toLowerCase();
  return top.contains('do not edit');
}

/// One place a repeated block appears.
class Occurrence {
  const Occurrence(this.path, this.startLine, this.endLine);

  final String path;
  final int startLine;
  final int endLine;

  int get lines => endLine - startLine + 1;

  @override
  String toString() => '$path:$startLine-$endLine';
}

/// A block and every place it appears.
class Cluster {
  const Cluster(this.tokens, this.occurrences);

  final int tokens;
  final List<Occurrence> occurrences;

  int get lines => occurrences.first.lines;

  /// The lines that would go if the block had one home.
  int get saving => (occurrences.length - 1) * lines;
}

class Report {
  const Report(this.codeLines, this.duplicatedLines, this.clusters);

  /// Lines with code on them: not blank, not only a comment, not an import.
  final int codeLines;

  /// Code lines that lie wholly inside a repeated block.
  final int duplicatedLines;

  /// Repeated blocks, the biggest saving first.
  final List<Cluster> clusters;

  double get share => codeLines == 0 ? 0 : duplicatedLines / codeLines;
}

/// Finds the repeated blocks in [sources] (path to file content).
Report findDuplication(
  Map<String, String> sources, {
  int minTokens = minTokens,
  int minDistinctTokens = minDistinctTokens,
}) {
  final code = _Code(sources);
  final window = minTokens;
  final total = code.ids.length;

  // Every window of [window] tokens, chained to the earlier windows with the
  // same hash.
  final head = HashMap<int, int>();
  final next = Int32List(total)..fillRange(0, total, -1);
  final counts = Int32List(code.vocabulary);
  for (var file = 0; file < code.paths.length; file++) {
    final start = code.fileStart[file];
    final end = code.fileStart[file + 1];
    if (end - start < window) continue;
    var power = 1;
    for (var k = 1; k < window; k++) {
      power *= _base;
    }
    var hash = 0;
    var distinct = 0;
    for (var i = start; i < end; i++) {
      hash = hash * _base + code.ids[i] + 1;
      if (counts[code.ids[i]]++ == 0) distinct++;
      final first = i - window + 1;
      if (first < start) continue;
      if (distinct >= minDistinctTokens) {
        next[first] = head[hash] ?? -1;
        head[hash] = first;
      }
      hash -= (code.ids[first] + 1) * power;
      if (--counts[code.ids[first]] == 0) distinct--;
    }
    for (var i = end - window + 1; i < end; i++) {
      if (i >= start) counts[code.ids[i]] = 0;
    }
  }

  // Windows that really are equal (not only in hash) and do not overlap.
  final repeated = Uint8List(total);
  final classes = <List<int>>[];
  for (final last in head.values) {
    if (next[last] == -1) continue;
    final chain = <int>[];
    for (var p = last; p != -1; p = next[p]) {
      chain.add(p);
    }
    for (final same in code.splitByContent(chain.reversed.toList(), window)) {
      // In order, so the first and last are the two furthest apart. Windows
      // in different files never overlap.
      final members = [
        for (final p in same)
          if (p - same.first >= window || same.last - p >= window) p,
      ];
      if (members.length < 2) continue;
      classes.add(members);
      for (final p in members) {
        repeated[p] = 1;
      }
    }
  }

  // Lines: a line is duplicated when every token on it is in such a window.
  final covered = Uint8List(total);
  var coveredUntil = 0;
  for (var i = 0; i < total; i++) {
    if (repeated[i] == 1) coveredUntil = i + window;
    if (i < coveredUntil) covered[i] = 1;
  }
  var codeLines = 0;
  var duplicatedLines = 0;
  for (var file = 0; file < code.paths.length; file++) {
    final start = code.fileStart[file];
    final end = code.fileStart[file + 1];
    if (start == end) continue;
    // 0 no code, 1 all covered so far, 2 some code is not covered.
    final lines = Uint8List(code.endLine[end - 1] + 2);
    for (var i = start; i < end; i++) {
      for (var line = code.startLine[i]; line <= code.endLine[i]; line++) {
        if (covered[i] == 0) {
          lines[line] = 2;
        } else if (lines[line] == 0) {
          lines[line] = 1;
        }
      }
    }
    for (final state in lines) {
      if (state != 0) codeLines++;
      if (state == 1) duplicatedLines++;
    }
  }

  return Report(
    codeLines,
    duplicatedLines,
    _clusters(code, classes, repeated, window),
  );
}

const _base = 1000003;

/// Every file's comparable tokens, end to end.
class _Code {
  _Code(Map<String, String> sources) {
    final words = <String, int>{};
    fileStart.add(0);
    for (final path in sources.keys.toList()..sort()) {
      paths.add(path);
      final tokens = tokenize(sources[path]!);
      var afterString = false;
      for (final token in tokens.skip(readDirectives(tokens).bodyStart)) {
        final isString = token.kind == TokenKind.string;
        if (isString && afterString) {
          // 'one' 'two' is one string.
          endLine[endLine.length - 1] = token.endLine;
          continue;
        }
        afterString = isString;
        final text = switch (token.kind) {
          TokenKind.string => "''",
          TokenKind.number => '0',
          _ => token.text,
        };
        ids.add(words.putIfAbsent(text, () => words.length));
        startLine.add(token.line);
        endLine.add(token.endLine);
      }
      fileStart.add(ids.length);
    }
    vocabulary = words.length;
  }

  final paths = <String>[];
  final fileStart = <int>[];
  final ids = <int>[];
  final startLine = <int>[];
  final endLine = <int>[];
  late final int vocabulary;

  int fileOf(int position) {
    var low = 0;
    var high = paths.length - 1;
    while (low < high) {
      final middle = (low + high + 1) >> 1;
      if (fileStart[middle] <= position) {
        low = middle;
      } else {
        high = middle - 1;
      }
    }
    return low;
  }

  bool equal(int a, int b, int length) {
    for (var k = 0; k < length; k++) {
      if (ids[a + k] != ids[b + k]) return false;
    }
    return true;
  }

  /// [positions] share a hash; groups them by what the windows hold.
  List<List<int>> splitByContent(List<int> positions, int length) {
    final groups = <List<int>>[];
    for (final p in positions) {
      final group = groups.where((g) => equal(g.first, p, length)).firstOrNull;
      if (group == null) {
        groups.add([p]);
      } else {
        group.add(p);
      }
    }
    return groups;
  }

  Occurrence occurrence(int position, int length) => Occurrence(
    paths[fileOf(position)],
    startLine[position],
    endLine[position + length - 1],
  );
}

class _Block {
  _Block(this.start, this.length);

  final int start;
  final int length;
  final positions = <int>{};
}

/// Grows each pair of equal windows as far as it goes both ways, and gathers
/// the pairs that hold the same block.
List<Cluster> _clusters(
  _Code code,
  List<List<int>> classes,
  Uint8List repeated,
  int window,
) {
  final blocks = HashMap<int, List<_Block>>();
  for (final members in classes) {
    final files = [for (final p in members) code.fileOf(p)];
    for (var x = 0; x < members.length; x++) {
      for (var y = x + 1; y < members.length; y++) {
        // Members are in order, so a comes before b.
        final a = members[x];
        final b = members[y];
        if (b - a < window) continue;
        final fileA = files[x];
        final fileB = files[y];
        // The pair that starts one token earlier reports this block.
        final grewLeft =
            a > code.fileStart[fileA] &&
            b > code.fileStart[fileB] &&
            repeated[a - 1] == 1 &&
            repeated[b - 1] == 1 &&
            code.ids[a - 1] == code.ids[b - 1];
        if (grewLeft) continue;
        final endA = fileA == fileB ? b : code.fileStart[fileA + 1];
        final endB = code.fileStart[fileB + 1];
        var length = window;
        while (a + length < endA &&
            b + length < endB &&
            code.ids[a + length] == code.ids[b + length]) {
          length++;
        }
        var hash = length;
        for (var k = 0; k < length; k++) {
          hash = hash * _base + code.ids[a + k] + 1;
        }
        final sameHash = blocks.putIfAbsent(hash, () => []);
        var block = sameHash
            .where((c) => c.length == length && code.equal(c.start, a, length))
            .firstOrNull;
        if (block == null) {
          block = _Block(a, length);
          sameHash.add(block);
        }
        block.positions
          ..add(a)
          ..add(b);
      }
    }
  }

  final clusters = <Cluster>[];
  final spans = <Cluster, List<int>>{};
  for (final block in blocks.values.expand((b) => b)) {
    // Copies of a block that overlap each other count once.
    final positions = <int>[];
    for (final p in block.positions.toList()..sort()) {
      if (positions.isEmpty || p - positions.last >= block.length) {
        positions.add(p);
      }
    }
    if (positions.length < 2) continue;
    final cluster = Cluster(block.length, [
      for (final p in positions) code.occurrence(p, block.length),
    ]);
    clusters.add(cluster);
    spans[cluster] = positions;
  }
  clusters.sort((a, b) {
    final bySaving = b.saving.compareTo(a.saving);
    if (bySaving != 0) return bySaving;
    final byTokens = b.tokens.compareTo(a.tokens);
    if (byTokens != 0) return byTokens;
    return spans[a]!.first.compareTo(spans[b]!.first);
  });

  // The same lines often repeat as several blocks (eight copies of twelve
  // lines, of which six go on for a thirteenth). Biggest saving first, a
  // block is listed only when it shows a copy the list does not have yet.
  final listed = <Cluster>[];
  final listedTokens = Uint8List(code.ids.length);
  for (final cluster in clusters) {
    final news = spans[cluster]!.any(
      (p) => !listedTokens.sublist(p, p + cluster.tokens).contains(1),
    );
    if (!news) continue;
    for (final p in spans[cluster]!) {
      listedTokens.fillRange(p, p + cluster.tokens, 1);
    }
    listed.add(cluster);
  }
  return listed;
}

/// The budget written in [text], or null when there is none.
int? parseBudget(String text) {
  for (final line in text.split('\n')) {
    final match = RegExp('^$_budgetKey=(\\d+)\$').firstMatch(line.trim());
    if (match != null) return int.parse(match.group(1)!);
  }
  return null;
}

String budgetFile(int lines) =>
    '''
# The most duplicated lines tool/duplication.dart allows in lib/
# (CONTRIBUTING.md, Architecture). List the repeats with
# `dart tool/duplication.dart --clusters`.
#
# It only goes down: after removing a repeat, run
# `dart tool/duplication.dart --lower`. To let it go up, say why in the pull
# request and change the number by hand.
$_budgetKey=$lines
''';

String describe(Report report) =>
    '${report.duplicatedLines} duplicated lines of ${report.codeLines} '
    '(${(report.share * 100).toStringAsFixed(1)}%), in '
    '${report.clusters.length} repeated blocks';

String listClusters(Report report) {
  final out = StringBuffer();
  var number = 0;
  for (final cluster in report.clusters) {
    number++;
    out.writeln(
      '$number. ${cluster.occurrences.length} copies of ${cluster.lines} '
      'lines (${cluster.tokens} tokens), ${cluster.saving} to save',
    );
    for (final occurrence in cluster.occurrences) {
      out.writeln('   $occurrence');
    }
  }
  return out.toString();
}

Map<String, String> readSources(String root, List<String> directories) {
  final sources = <String, String>{};
  for (final directory in directories) {
    final base = Directory('$root/$directory');
    if (!base.existsSync()) continue;
    for (final entity in base.listSync(recursive: true)) {
      if (entity is! File || !entity.path.endsWith('.dart')) continue;
      final path = entity.path.substring(root.length + 1).replaceAll(r'\', '/');
      if (isSkipped(path)) continue;
      final source = entity.readAsStringSync();
      if (!isGenerated(source)) sources[path] = source;
    }
  }
  return sources;
}

void main(List<String> args) {
  exitCode = run(args, File.fromUri(Platform.script).parent.parent.path);
}

/// Runs the check on the repository at [root]; the exit code. Prints to
/// [out] and [err] (the terminal, unless a test passes its own).
int run(List<String> args, String root, {StringSink? out, StringSink? err}) {
  out ??= stdout;
  err ??= stderr;
  var clusters = false;
  var lower = false;
  var window = minTokens;
  final directories = <String>[];
  for (var i = 0; i < args.length; i++) {
    switch (args[i]) {
      case '--clusters':
        clusters = true;
      case '--lower':
        lower = true;
      case '--min-tokens' when i + 1 < args.length:
        window = int.tryParse(args[++i]) ?? 0;
      case '-h' || '--help':
        out.write(usage);
        return 0;
      case final String option when option.startsWith('-'):
        err.write('Unknown option: $option\n$usage');
        return 2;
      case final String directory:
        directories.add(directory);
    }
  }
  if (window < 10) {
    err.write('--min-tokens needs a number of 10 or more\n$usage');
    return 2;
  }

  // Only lib/ at the usual window is held to the budget; anything else is
  // a report.
  final gated = directories.isEmpty && window == minTokens;
  final report = findDuplication(
    readSources(root, directories.isEmpty ? ['lib'] : directories),
    minTokens: window,
  );
  if (clusters) out.write(listClusters(report));
  out.writeln(describe(report));
  if (!gated) return 0;

  final file = File('$root/$budgetPath');
  final budget = file.existsSync()
      ? parseBudget(file.readAsStringSync())
      : null;
  if (budget == null) {
    err.writeln('No budget in $budgetPath (a line $_budgetKey=N).');
    return 1;
  }
  final now = report.duplicatedLines;
  if (now > budget) {
    err.writeln(
      'Duplication grew: $now duplicated lines, and the budget is $budget.\n'
      'See what repeats with: dart tool/duplication.dart --clusters\n'
      'Give the repeated block one home and use it from both places. If '
      'the copies really should stay apart, say why in the pull request and '
      'raise $_budgetKey in $budgetPath by hand.',
    );
    return 1;
  }
  if (now == budget) {
    out.writeln('That is the budget.');
  } else if (lower) {
    file.writeAsStringSync(budgetFile(now));
    out.writeln('Budget lowered from $budget to $now.');
  } else {
    out.writeln(
      'Under the budget of $budget. To hold the lower figure: '
      'dart tool/duplication.dart --lower',
    );
  }
  return 0;
}
