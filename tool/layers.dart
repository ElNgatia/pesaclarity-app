// Holds the dependency rule (CONTRIBUTING.md, Architecture): inner layers
// know nothing of outer ones. tool/check runs it.
//
// Every file in lib/ is in a layer by its folder:
//
//   domain        lib/src/domain, features/*/domain
//   core          lib/src/core, lib/src/config
//   data          lib/src/data, features/*/data
//   application   features/*/application
//   presentation  features/*/presentation, lib/src/shared, theme, routing
//   app           lib/*.dart, lib/src/app.dart (wires the rest together)
//
// and the check reads each file's import, export and part lines against
// what its layer may use ([mayImport] and the lists of packages below). What
// a file exports counts for whoever imports that file, so a rule cannot be
// walked around through a file that re-exports.
//
// The breaks that were in the code when the check began are listed in
// tool/layers_baseline.txt. The check fails on a break that is not listed,
// and on a listed one that is no longer a break, so the list only gets
// shorter.
//
// Only dart:io, so it runs with a bare Dart SDK and needs no pub get.

import 'dart:io';

import 'dart_tokens.dart';

const usage = '''
Usage: dart tool/layers.dart [--list | --prune]

Checks the imports in lib/ against the dependency rule and the baseline.

  --list    print every break there is today, by kind
  --prune   take the breaks that are fixed off the baseline
''';

const baselinePath = 'tool/layers_baseline.txt';

enum Layer { domain, core, data, application, presentation, app }

/// The layers of the project's own code each layer may import. The app's
/// entry points may import anything.
const mayImport = <Layer, Set<Layer>>{
  // And files in core/ that are plain Dart themselves (see [findBreaks]).
  Layer.domain: {Layer.domain},
  Layer.core: {Layer.domain, Layer.core},
  Layer.data: {Layer.domain, Layer.core, Layer.data},
  Layer.application: {Layer.domain, Layer.core, Layer.data, Layer.application},
  Layer.presentation: {
    Layer.domain,
    Layer.core,
    Layer.application,
    Layer.presentation,
  },
};

/// The Dart libraries the domain may use: none that reach files, sockets,
/// native code or the screen.
const domainDartLibraries = {
  'dart:async',
  'dart:collection',
  'dart:convert',
  'dart:core',
  'dart:developer',
  'dart:isolate',
  'dart:math',
  'dart:typed_data',
};

/// The packages the domain may use: plain Dart, with no Flutter and no
/// plugin behind them. Add one here in the pull request that needs it.
const domainPackages = {
  'collection',
  'crypto',
  'cryptography',
  'meta',
  'typed_data',
  'ujumbe',
};

/// The database. Only the data layer writes queries.
const databasePackages = {'drift', 'drift_flutter', 'sqlite3'};

/// Packages that draw or route. With Flutter's own widget libraries (see
/// [_isWidgetLibrary]) they stay out of application/ and data/.
const widgetPackages = {'cupertino_ui', 'go_router', 'material_ui'};

/// The parts of Flutter that build no widgets.
const _flutterWithoutWidgets = {
  'package:flutter/foundation.dart',
  'package:flutter/services.dart',
};

/// What each kind of break means, in the words the check prints.
String describe(String kind) {
  if (kind == 'not-in-a-layer') {
    return 'Every file is in a layer: under features/<name>/ that is '
        'application/, data/, domain/ or presentation/.';
  }
  if (kind == 'common-imports-feature') {
    return 'Code outside features/ is common to every feature and imports '
        'none of them (routing/ and the app\'s entry points wire features '
        'together).';
  }
  if (kind.endsWith('-imports-drift')) {
    return 'Only data/ imports drift or sqlite3: queries are written there.';
  }
  if (kind.endsWith('-imports-widgets')) {
    return 'application/ and data/ build no widgets: no Flutter widget '
        'library, material_ui, cupertino_ui or go_router.';
  }
  if (kind.endsWith('-imports-app')) {
    return 'Only the entry points import the entry points.';
  }
  return switch (kind.split('-').first) {
    'domain' =>
      'The domain is plain Dart. It imports the domain, files in core/ '
          'that are plain Dart too, and nothing from Flutter, Riverpod, '
          'drift, a plugin or dart:io.',
    'core' =>
      'core/ and config/ sit under everything else: of the project\'s '
          'code they import only the domain and each other.',
    'data' =>
      'data/ knows the domain and core/, never application/, screens '
          'or widgets.',
    'application' =>
      'application/ does not import screens or widgets: nothing from '
          'presentation/, shared/, theme/ or routing/.',
    'presentation' =>
      'Screens and widgets go through application/: they do not import '
          'repositories, the database or a feature\'s data/.',
    _ => 'See CONTRIBUTING.md, Architecture.',
  };
}

/// One import that breaks the rule (or, for `not-in-a-layer`, one file).
class Break {
  const Break(this.kind, this.source, this.target, {this.line = 0, this.via});

  final String kind;
  final String source;

  /// The file or library imported; empty for a file that is in no layer.
  final String target;

  /// The line of the import in [source].
  final int line;

  /// The imported file that exports [target], when it is not imported
  /// itself.
  final String? via;

  /// How the baseline lists it, under its kind.
  String get entry => target.isEmpty ? source : '$source -> $target';

  String get key => '[$kind] $entry';

  @override
  String toString() => key;
}

/// The layer of the file at [path] (as `lib/src/...`), or null when it is
/// in none.
Layer? layerOf(String path) {
  final parts = path.split('/');
  if (parts.first != 'lib') return null;
  if (parts.length == 2) return Layer.app;
  if (parts[1] != 'src') return null;
  if (parts.length == 3) return parts[2] == 'app.dart' ? Layer.app : null;
  switch (parts[2]) {
    case 'domain':
      return Layer.domain;
    case 'core' || 'config':
      return Layer.core;
    case 'data':
      return Layer.data;
    case 'shared' || 'theme' || 'routing':
      return Layer.presentation;
    case 'features' when parts.length > 5:
      return Layer.values
          .where((layer) => layer != Layer.core && layer != Layer.app)
          .where((layer) => layer.name == parts[4])
          .firstOrNull;
  }
  return null;
}

bool _inFeature(String path) => path.startsWith('lib/src/features/');

/// routing/ names every feature's screens; that is its job.
bool _wiresFeatures(String path) => path.startsWith('lib/src/routing/');

bool _isOurs(String target) => target.startsWith('lib/');

String? _packageOf(String target) => target.startsWith('package:')
    ? target.substring('package:'.length).split('/').first
    : null;

bool _isWidgetLibrary(String target) {
  final package = _packageOf(target);
  if (package == 'flutter') return !_flutterWithoutWidgets.contains(target);
  return widgetPackages.contains(package);
}

bool _domainMayUse(String library) => library.startsWith('dart:')
    ? domainDartLibraries.contains(library)
    : domainPackages.contains(_packageOf(library));

/// Generated code is not committed, so it is not checked either.
bool _isGenerated(String path) =>
    path.endsWith('.g.dart') || path.endsWith('.freezed.dart');

/// What an import line in the file at [from] names: `dart:x` and other
/// packages as written, the project's own files as `lib/...`.
String resolve(String from, String uri, {required String package}) {
  if (uri.startsWith('dart:')) return uri;
  final own = 'package:$package/';
  if (uri.startsWith(own)) return 'lib/${uri.substring(own.length)}';
  if (uri.startsWith('package:')) return uri;
  final parts = from.split('/')..removeLast();
  for (final part in uri.split('/')) {
    if (part == '..') {
      if (parts.isNotEmpty) parts.removeLast();
    } else if (part != '.' && part.isNotEmpty) {
      parts.add(part);
    }
  }
  return parts.join('/');
}

typedef _Line = ({String keyword, String target, int line});

/// Every break of the dependency rule in [sources] (path, as `lib/...`, to
/// file content), in the order the baseline lists them.
List<Break> findBreaks(
  Map<String, String> sources, {
  String package = 'pesaclarity',
}) {
  final lines = <String, List<_Line>>{};
  for (final path in sources.keys) {
    if (_isGenerated(path)) continue;
    lines[path] = [
      for (final directive in readDirectives(
        tokenize(sources[path]!),
      ).directives)
        for (final uri in directive.uris)
          (
            keyword: directive.keyword,
            target: resolve(path, uri, package: package),
            line: directive.line,
          ),
    ];
  }

  // What importing a file brings with it: the file, and whatever it
  // exports, and so on.
  final carried = <String, Set<String>>{};
  Set<String> carriedBy(String path) => carried.putIfAbsent(path, () {
    final seen = {path};
    final queue = [path];
    while (queue.isNotEmpty) {
      for (final line in lines[queue.removeLast()] ?? const <_Line>[]) {
        if (line.keyword == 'export' && seen.add(line.target)) {
          queue.add(line.target);
        }
      }
    }
    return seen;
  });

  // The files in core/ the domain may not use: those that, on their own or
  // through other files in core/, reach something the domain may not.
  final notPlain = <String>{};
  bool reachesOutside(String path) => lines[path]!.any(
    (line) => _isOurs(line.target)
        ? switch (layerOf(line.target)) {
            Layer.domain => false,
            Layer.core => notPlain.contains(line.target),
            _ => true,
          }
        : !_domainMayUse(line.target),
  );
  final core = [
    for (final path in lines.keys)
      if (layerOf(path) == Layer.core) path,
  ];
  for (var grew = true; grew;) {
    grew = false;
    for (final path in core) {
      if (!notPlain.contains(path) && reachesOutside(path)) {
        notPlain.add(path);
        grew = true;
      }
    }
  }

  String? kindOf(String source, Layer layer, String target) {
    final name = layer.name;
    if (!_isOurs(target)) {
      if (layer == Layer.domain) {
        return _domainMayUse(target) ? null : 'domain-not-pure';
      }
      if (databasePackages.contains(_packageOf(target))) {
        return layer == Layer.data ? null : '$name-imports-drift';
      }
      final buildsNoWidgets = layer == Layer.data || layer == Layer.application;
      if (buildsNoWidgets && _isWidgetLibrary(target)) {
        return '$name-imports-widgets';
      }
      return null;
    }
    final theirs = layerOf(target);
    // A file in no layer is a break of its own; one is enough.
    if (theirs == null) return null;
    if (layer == Layer.domain && theirs == Layer.core) {
      if (notPlain.contains(target)) return 'domain-not-pure';
    } else if (!mayImport[layer]!.contains(theirs)) {
      return '$name-imports-${theirs.name}';
    }
    final common = !_inFeature(source) && !_wiresFeatures(source);
    return common && _inFeature(target) ? 'common-imports-feature' : null;
  }

  final breaks = <String, Break>{};
  for (final source in lines.keys) {
    final layer = layerOf(source);
    if (layer == null) {
      final found = Break('not-in-a-layer', source, '');
      breaks[found.key] = found;
      continue;
    }
    if (layer == Layer.app) continue;
    for (final line in lines[source]!) {
      // An import that is a break itself is listed once, not again for
      // each thing the imported file exports.
      final direct = kindOf(source, layer, line.target);
      final targets = direct != null || !_isOurs(line.target)
          ? {line.target}
          : carriedBy(line.target);
      for (final target in targets) {
        final kind = target == line.target
            ? direct
            : kindOf(source, layer, target);
        if (kind == null) continue;
        final found = Break(
          kind,
          source,
          target,
          line: line.line,
          via: target == line.target ? null : line.target,
        );
        breaks.putIfAbsent(found.key, () => found);
      }
    }
  }
  return breaks.values.toList()..sort((a, b) => a.key.compareTo(b.key));
}

/// The breaks a baseline file lists, each as a [Break.key].
Set<String> parseBaseline(String text) {
  final keys = <String>{};
  var kind = '';
  for (final raw in text.split('\n')) {
    final line = raw.trim();
    if (line.isEmpty || line.startsWith('#')) continue;
    if (line.startsWith('[') && line.endsWith(']')) {
      kind = line.substring(1, line.length - 1);
    } else {
      keys.add('[$kind] $line');
    }
  }
  return keys;
}

/// [keys] by kind, as the baseline lists them. With [explain], each kind
/// starts with how many there are and what the rule is.
String listByKind(Iterable<String> keys, {bool explain = false}) {
  final byKind = <String, List<String>>{};
  for (final key in keys.toList()..sort()) {
    final end = key.indexOf('] ');
    byKind
        .putIfAbsent(key.substring(1, end), () => [])
        .add(key.substring(end + 2));
  }
  final out = StringBuffer();
  for (final MapEntry(key: kind, value: entries) in byKind.entries) {
    if (out.isNotEmpty) out.writeln();
    out.writeln('[$kind]');
    if (explain) out.writeln('# ${entries.length}. ${describe(kind)}');
    entries.forEach(out.writeln);
  }
  return out.toString();
}

const _baselineHeader = '''
# The breaks of the dependency rule (CONTRIBUTING.md, Architecture) that
# were in lib/ when tool/layers.dart began to check it, by kind:
# `file -> what it imports`. tool/check fails on a break that is not here,
# and on a line here that is no longer a break.
#
# This list only gets shorter. Fix a break, then take its line out by hand
# or with `dart tool/layers.dart --prune`. Do not add a line: a new break
# is fixed in the pull request that makes it. When a listed file is moved
# or renamed, change its path here in the same commit.
''';

String baselineFile(Iterable<String> keys) =>
    '$_baselineHeader\n${listByKind(keys)}';

Map<String, String> readSources(String root) {
  final sources = <String, String>{};
  final base = Directory('$root/lib');
  if (!base.existsSync()) return sources;
  for (final entity in base.listSync(recursive: true)) {
    if (entity is! File || !entity.path.endsWith('.dart')) continue;
    final path = entity.path.substring(root.length + 1).replaceAll(r'\', '/');
    sources[path] = entity.readAsStringSync();
  }
  return sources;
}

/// The `name:` of the package in [root]'s pubspec.yaml.
String packageName(String root) {
  final pubspec = File('$root/pubspec.yaml');
  if (pubspec.existsSync()) {
    for (final line in pubspec.readAsLinesSync()) {
      final match = RegExp(r'^name:\s*(\S+)').firstMatch(line);
      if (match != null) return match.group(1)!;
    }
  }
  return 'pesaclarity';
}

void main(List<String> args) {
  exitCode = run(args, File.fromUri(Platform.script).parent.parent.path);
}

/// Runs the check on the repository at [root]; the exit code. Prints to
/// [out] and [err] (the terminal, unless a test passes its own).
int run(List<String> args, String root, {StringSink? out, StringSink? err}) {
  out ??= stdout;
  err ??= stderr;
  const known = {'--list', '--prune'};
  if (args.contains('-h') || args.contains('--help')) {
    out.write(usage);
    return 0;
  }
  if (args.length > 1 || args.any((arg) => !known.contains(arg))) {
    err.write(usage);
    return 2;
  }

  final breaks = findBreaks(readSources(root), package: packageName(root));
  final now = {for (final found in breaks) found.key};
  if (args.contains('--list')) {
    out.write(listByKind(now, explain: true));
    return 0;
  }

  final file = File('$root/$baselinePath');
  final listed = file.existsSync()
      ? parseBaseline(file.readAsStringSync())
      : <String>{};
  final fixed = listed.difference(now);
  if (args.contains('--prune')) {
    if (fixed.isNotEmpty) {
      file.writeAsStringSync(baselineFile(listed.intersection(now)));
    }
    out.writeln(
      '${fixed.length} fixed breaks taken off $baselinePath; '
      '${listed.length - fixed.length} left.',
    );
    return now.difference(listed).isEmpty ? 0 : 1;
  }

  final added = [
    for (final found in breaks)
      if (!listed.contains(found.key)) found,
  ];
  if (added.isNotEmpty) {
    err.writeln('Imports that break the dependency rule:');
    String? kind;
    for (final found in added) {
      if (found.kind != kind) {
        kind = found.kind;
        err.writeln('\n[$kind] ${describe(found.kind)}');
      }
      final via = found.via;
      err.writeln(
        found.target.isEmpty
            ? '  ${found.source}'
            : '  ${found.source}:${found.line} imports ${found.target}'
                  '${via == null ? '' : ' (through $via, which exports it)'}',
      );
    }
    err.writeln(
      '\nMove the code, or what it needs, to the layer it belongs in '
      '(CONTRIBUTING.md, Architecture). $baselinePath takes no new lines.',
    );
  }
  if (fixed.isNotEmpty) {
    err.writeln(
      '${added.isEmpty ? '' : '\n'}'
      'No longer breaks, and still listed in $baselinePath:',
    );
    for (final key in fixed.toList()..sort()) {
      err.writeln('  $key');
    }
    err.writeln(
      'Take them off the list: dart tool/layers.dart --prune '
      '(for a file that moved, change its path in the list instead).',
    );
  }
  if (added.isNotEmpty || fixed.isNotEmpty) return 1;
  out.writeln(
    'No new breaks of the dependency rule; ${listed.length} old ones left '
    'in $baselinePath.',
  );
  return 0;
}
