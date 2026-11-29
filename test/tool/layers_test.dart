// The dependency rule check (tool/layers.dart): which layer a file is in,
// what each layer may import, and the baseline that only gets shorter.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../../tool/layers.dart';

const _domain = 'lib/src/domain/ledger/entry.dart';
const _core = 'lib/src/core/money/money.dart';
const _repository = 'lib/src/data/repositories/debts_repository.dart';
const _database = 'lib/src/data/database/app_database.dart';
const _provider = 'lib/src/features/debts/application/debts_provider.dart';
const _screen = 'lib/src/features/debts/presentation/debts_screen.dart';
const _widget = 'lib/src/shared/widgets/tile.dart';

/// The breaks in a project where the file at [path] has [imports] and
/// [others] are there too, each as [Break.key].
List<String> _breaks(
  String path,
  List<String> imports, {
  Map<String, String> others = const {},
}) => [
  for (final found in findBreaks({
    path: [for (final uri in imports) "import '$uri';"].join('\n'),
    for (final other in [_domain, _core, _repository, _database])
      if (other != path) other: '',
    ...others,
  }))
    found.key,
];

void main() {
  group('layerOf', () {
    test('goes by the folder', () {
      expect(layerOf('lib/src/domain/books/books.dart'), Layer.domain);
      expect(layerOf('lib/src/features/auth/domain/models.dart'), Layer.domain);
      expect(layerOf('lib/src/core/time/clock.dart'), Layer.core);
      expect(layerOf('lib/src/config/flavor.dart'), Layer.core);
      expect(layerOf('lib/src/data/sync/group_sync.dart'), Layer.data);
      expect(layerOf('lib/src/features/sms/data/gateway.dart'), Layer.data);
      expect(
        layerOf('lib/src/features/home/application/a/b.dart'),
        Layer.application,
      );
      expect(
        layerOf('lib/src/features/home/presentation/home_screen.dart'),
        Layer.presentation,
      );
      expect(layerOf('lib/src/shared/names.dart'), Layer.presentation);
      expect(layerOf('lib/src/theme/layout.dart'), Layer.presentation);
      expect(layerOf('lib/src/routing/app_router.dart'), Layer.presentation);
      expect(layerOf('lib/main.dart'), Layer.app);
      expect(layerOf('lib/src/app.dart'), Layer.app);
    });

    test('knows no layer for a file outside those folders', () {
      expect(layerOf('lib/src/features/ask/model/slm.dart'), isNull);
      expect(layerOf('lib/src/features/ask/ask.dart'), isNull);
      expect(layerOf('lib/src/features/ask/core/a.dart'), isNull);
      expect(layerOf('lib/src/helpers.dart'), isNull);
      expect(layerOf('lib/src/utils/strings.dart'), isNull);
      expect(layerOf('test/domain/a_test.dart'), isNull);
    });
  });

  test('resolve names what an import line points at', () {
    String at(String uri) => resolve(_screen, uri, package: 'pesaclarity');

    expect(at('dart:io'), 'dart:io');
    expect(at('package:drift/drift.dart'), 'package:drift/drift.dart');
    expect(
      at('debt_row.dart'),
      'lib/src/features/debts/presentation/debt_row.dart',
    );
    expect(at('./debt_row.dart'), at('debt_row.dart'));
    expect(
      at('../../../domain/debts/debt.dart'),
      'lib/src/domain/debts/debt.dart',
    );
    expect(at('package:pesaclarity/src/app.dart'), 'lib/src/app.dart');
  });

  group('findBreaks', () {
    test('finds none where every layer imports only what it may', () {
      final breaks = findBreaks({
        'lib/main.dart': '''
          import 'package:flutter/widgets.dart';
          import 'src/app.dart';
          import 'src/data/database/app_database.dart';
        ''',
        'lib/src/app.dart': "import 'routing/app_router.dart';",
        'lib/src/routing/app_router.dart': '''
          import 'package:go_router/go_router.dart';
          import '../features/debts/presentation/debts_screen.dart';
        ''',
        _screen: '''
          import 'package:flutter_riverpod/flutter_riverpod.dart';
          import 'package:material_ui/material_ui.dart';
          import '../../../core/money/money.dart';
          import '../../../domain/ledger/entry.dart';
          import '../../../shared/widgets/tile.dart';
          import '../../home/application/home_provider.dart';
          import '../../home/presentation/home_card.dart';
          import '../application/debts_provider.dart';
        ''',
        _widget: "import '../../theme/layout.dart';",
        'lib/src/theme/layout.dart': '',
        'lib/src/features/home/presentation/home_card.dart': '',
        'lib/src/features/home/application/home_provider.dart': '',
        _provider: '''
          import 'package:flutter/foundation.dart';
          import 'package:flutter_riverpod/flutter_riverpod.dart';
          import '../../../core/money/money.dart';
          import '../../../data/database/app_database.dart';
          import '../../../data/repositories/debts_repository.dart';
          import '../../../domain/ledger/entry.dart';
          import '../../home/application/home_provider.dart';
          import '../data/debts_client.dart';
          import '../domain/debt_view.dart';
        ''',
        'lib/src/features/debts/data/debts_client.dart': '''
          import 'dart:io';
          import 'package:flutter/services.dart';
          import 'package:http/http.dart';
          import '../../../data/repositories/debts_repository.dart';
          import '../domain/debt_view.dart';
        ''',
        'lib/src/features/debts/domain/debt_view.dart': '''
          import 'dart:convert';
          import 'package:crypto/crypto.dart';
          import '../../../core/money/money.dart';
          import '../../../domain/ledger/entry.dart';
        ''',
        _repository: '''
          import 'package:drift/drift.dart';
          import 'package:flutter_riverpod/flutter_riverpod.dart';
          import '../../core/money/money.dart';
          import '../../domain/ledger/entry.dart';
          import '../database/app_database.dart';
        ''',
        _database: "import 'package:sqlite3/sqlite3.dart';",
        _domain: "import '../../core/money/money.dart';",
        _core: "import '../../domain/time/calendar.dart';",
        'lib/src/domain/time/calendar.dart': "import 'dart:math';",
        'lib/src/core/time/clock.dart': '''
          import 'package:flutter/widgets.dart';
          import 'package:flutter_riverpod/flutter_riverpod.dart';
          import '../../config/flavor.dart';
        ''',
        'lib/src/config/flavor.dart': '',
      });

      expect(breaks, isEmpty);
    });

    test('the domain is plain Dart', () {
      for (final uri in [
        'dart:io',
        'dart:ui',
        'dart:ffi',
        'package:flutter/foundation.dart',
        'package:flutter_riverpod/flutter_riverpod.dart',
        'package:drift/drift.dart',
        'package:sqlite3/sqlite3.dart',
        'package:http/http.dart',
      ]) {
        expect(_breaks(_domain, [uri]), ['[domain-not-pure] $_domain -> $uri']);
      }
      expect(
        _breaks(_domain, ['../../data/repositories/debts_repository.dart']),
        ['[domain-imports-data] $_domain -> $_repository'],
      );
      expect(
        _breaks(
          'lib/src/features/sms/domain/scan_range.dart',
          ['../../../shared/widgets/tile.dart'],
          others: {_widget: ''},
        ),
        [
          '[domain-imports-presentation] '
              'lib/src/features/sms/domain/scan_range.dart -> $_widget',
        ],
      );
    });

    test('the domain uses core only where core is plain Dart too', () {
      const clock = 'lib/src/core/time/clock.dart';
      const stamps = 'lib/src/core/time/stamps.dart';
      const riverpod =
          "import 'package:flutter_riverpod/flutter_riverpod.dart';";

      // Straight from the file it imports.
      expect(
        _breaks(
          _domain,
          ['../../core/time/clock.dart'],
          others: {clock: riverpod},
        ),
        ['[domain-not-pure] $_domain -> $clock'],
      );
      // Through a second file in core, and round a circle of imports.
      expect(
        _breaks(
          _domain,
          ['../../core/time/stamps.dart'],
          others: {
            stamps: "import 'clock.dart';\nimport '../money/money.dart';",
            clock: "import 'stamps.dart';\n$riverpod",
          },
        ),
        ['[domain-not-pure] $_domain -> $stamps'],
      );
      // Through a file in core that reaches another layer.
      expect(
        _breaks(
          _domain,
          ['../../core/time/stamps.dart'],
          others: {
            stamps: "import '../../data/repositories/debts_repository.dart';",
          },
        ),
        [
          '[core-imports-data] $stamps -> $_repository',
          '[domain-not-pure] $_domain -> $stamps',
        ],
      );
      // A circle of plain files is plain.
      expect(
        _breaks(
          _domain,
          ['../../core/time/stamps.dart'],
          others: {
            stamps: "import 'clock.dart';\nimport '../../domain/ledger/entry.dart';",
            clock: "import 'stamps.dart';\nimport 'dart:math';",
          },
        ),
        isEmpty,
      );
    });

    test('core imports only the domain and core', () {
      for (final target in [_repository, _provider, _screen, _widget]) {
        final layer = layerOf(target)!.name;
        expect(
          _breaks(
            _core,
            ['../../${target.substring('lib/src/'.length)}'],
            others: {target: ''},
          ),
          ['[core-imports-$layer] $_core -> $target'],
        );
      }
      expect(_breaks(_core, ['package:drift/drift.dart']), [
        '[core-imports-drift] $_core -> package:drift/drift.dart',
      ]);
    });

    test('data imports no application, screen or widget', () {
      for (final target in [_provider, _screen, _widget]) {
        final layer = layerOf(target)!.name;
        expect(
          _breaks(
            _repository,
            ['../../${target.substring('lib/src/'.length)}'],
            others: {target: ''},
          ),
          ['[data-imports-$layer] $_repository -> $target'],
        );
      }
      for (final uri in [
        'package:flutter/widgets.dart',
        'package:flutter/material.dart',
        'package:material_ui/material_ui.dart',
        'package:go_router/go_router.dart',
      ]) {
        expect(_breaks(_repository, [uri]), [
          '[data-imports-widgets] $_repository -> $uri',
        ]);
      }
    });

    test('application imports no screen or widget, and writes no queries', () {
      for (final target in [_screen, _widget, 'lib/src/theme/layout.dart']) {
        expect(
          _breaks(
            _provider,
            ['../../../${target.substring('lib/src/'.length)}'],
            others: {target: ''},
          ),
          ['[application-imports-presentation] $_provider -> $target'],
        );
      }
      expect(_breaks(_provider, ['package:cupertino_ui/cupertino_ui.dart']), [
        '[application-imports-widgets] '
            '$_provider -> package:cupertino_ui/cupertino_ui.dart',
      ]);
      expect(_breaks(_provider, ['package:drift/drift.dart']), [
        '[application-imports-drift] $_provider -> package:drift/drift.dart',
      ]);
    });

    test('screens and widgets go through application', () {
      const client = 'lib/src/features/debts/data/debts_client.dart';
      for (final target in [_repository, _database, client]) {
        expect(
          _breaks(
            _screen,
            ['../../../${target.substring('lib/src/'.length)}'],
            others: {client: ''},
          ),
          ['[presentation-imports-data] $_screen -> $target'],
        );
      }
      expect(_breaks(_widget, ['../../data/database/app_database.dart']), [
        '[presentation-imports-data] $_widget -> $_database',
      ]);
      expect(_breaks(_screen, ['package:drift/drift.dart']), [
        '[presentation-imports-drift] $_screen -> package:drift/drift.dart',
      ]);
    });

    test('code outside features imports no feature; routing may', () {
      const domainOfFeature = 'lib/src/features/debts/domain/debt_view.dart';
      final others = {_provider: '', _screen: '', domainOfFeature: ''};

      expect(
        _breaks(_widget, [
          '../../features/debts/application/debts_provider.dart',
        ], others: others),
        ['[common-imports-feature] $_widget -> $_provider'],
      );
      expect(
        _breaks(_domain, [
          '../../features/debts/domain/debt_view.dart',
        ], others: others),
        ['[common-imports-feature] $_domain -> $domainOfFeature'],
      );
      expect(
        _breaks('lib/src/routing/app_router.dart', [
          '../features/debts/application/debts_provider.dart',
          '../features/debts/presentation/debts_screen.dart',
        ], others: others),
        isEmpty,
      );
    });

    test('nothing but an entry point imports an entry point', () {
      expect(
        _breaks(
          _screen,
          ['../../../app.dart'],
          others: {'lib/src/app.dart': ''},
        ),
        ['[presentation-imports-app] $_screen -> lib/src/app.dart'],
      );
    });

    test('a file in no layer is a break, whatever it imports', () {
      const stray = 'lib/src/features/ask/model/slm.dart';

      expect(
        _breaks(stray, ['package:drift/drift.dart', '../../../app.dart']),
        ['[not-in-a-layer] $stray'],
      );
      // Importing it is not a second break.
      expect(
        _breaks(
          _domain,
          ['../../features/ask/model/slm.dart'],
          others: {stray: ''},
        ),
        ['[not-in-a-layer] $stray'],
      );
    });

    test('what a file exports counts for whoever imports it', () {
      const barrel = 'lib/src/features/debts/application/debts.dart';
      final breaks = findBreaks({
        _screen: "import '../application/debts.dart';",
        barrel: "export 'debts_provider.dart';",
        _provider: '''
          export 'package:drift/drift.dart' show Value;
          export '../../../data/repositories/debts_repository.dart';
        ''',
        _repository: '',
      });

      expect(breaks.map((found) => found.key), [
        // Exporting is importing, and what is exported is passed on.
        '[application-imports-drift] $barrel -> package:drift/drift.dart',
        '[application-imports-drift] $_provider -> package:drift/drift.dart',
        '[presentation-imports-data] $_screen -> $_repository',
        '[presentation-imports-drift] $_screen -> package:drift/drift.dart',
      ]);
      expect(breaks.last.via, barrel);
      expect(breaks.last.line, 1);
    });

    test('an import that is a break is listed once, not for its exports', () {
      final breaks = findBreaks({
        _screen: "\nimport '../../../data/database/providers.dart';",
        'lib/src/data/database/providers.dart': "export 'key_store.dart';",
        'lib/src/data/database/key_store.dart': '',
      });

      expect(
        breaks.single.key,
        '[presentation-imports-data] $_screen -> lib/src/data/database/providers.dart',
      );
      expect(breaks.single.line, 2);
      expect(breaks.single.via, isNull);
    });

    test('reads every file an import may choose, and the same file once', () {
      expect(
        _breaks(_screen, [
          "stub.dart' if (dart.library.io) '../../../data/database/app_database.dart",
          '../../../data/database/app_database.dart',
        ]),
        ['[presentation-imports-data] $_screen -> $_database'],
      );
    });

    test('does not read generated code, comments or strings', () {
      expect(
        findBreaks({
          'lib/src/domain/model.g.dart': "import 'package:drift/drift.dart';",
          _domain: '''
            // import 'package:drift/drift.dart';
            const example = "import 'package:drift/drift.dart';";
          ''',
        }),
        isEmpty,
      );
    });

    test('says what every kind it finds means', () {
      for (final kind in [
        'not-in-a-layer',
        'common-imports-feature',
        'domain-not-pure',
        for (final from in mayImport.keys)
          for (final to in [
            'drift',
            'widgets',
            ...Layer.values.map((l) => l.name),
          ])
            '${from.name}-imports-$to',
      ]) {
        expect(
          describe(kind),
          isNot(contains('See CONTRIBUTING')),
          reason: kind,
        );
      }
    });
  });

  group('the baseline', () {
    const keys = {
      '[presentation-imports-data] lib/b.dart -> lib/d.dart',
      '[not-in-a-layer] lib/src/features/ask/model/slm.dart',
      '[presentation-imports-data] lib/a.dart -> lib/d.dart',
    };

    test('lists the breaks by kind, in order', () {
      expect(listByKind(keys), '''
[not-in-a-layer]
lib/src/features/ask/model/slm.dart

[presentation-imports-data]
lib/a.dart -> lib/d.dart
lib/b.dart -> lib/d.dart
''');
      expect(
        listByKind(keys, explain: true),
        contains('# 2. Screens and widgets'),
      );
    });

    test('reads back what it writes', () {
      expect(parseBaseline(baselineFile(keys)), keys);
      expect(parseBaseline(listByKind(keys, explain: true)), keys);
      expect(parseBaseline(baselineFile(const {})), isEmpty);
    });
  });

  group('run', () {
    late Directory root;
    late StringBuffer out;
    late StringBuffer err;

    int check([List<String> args = const []]) =>
        run(args, root.path, out: out, err: err);

    void write(String path, String content) => File('${root.path}/$path')
      ..createSync(recursive: true)
      ..writeAsStringSync(content);

    String baseline() => File('${root.path}/$baselinePath').readAsStringSync();

    const old = '[presentation-imports-data] $_screen -> $_repository';
    const older =
        '[presentation-imports-drift] $_screen -> package:drift/drift.dart';

    setUp(() {
      root = Directory.systemTemp.createTempSync('layers_test');
      out = StringBuffer();
      err = StringBuffer();
      write('pubspec.yaml', 'name: shop\n');
      write(_repository, '');
      write(_screen, '''
import 'package:drift/drift.dart';
import 'package:shop/src/data/repositories/debts_repository.dart';
''');
      write(baselinePath, baselineFile({old, older}));
    });

    tearDown(() => root.deleteSync(recursive: true));

    test('passes when the breaks are the listed ones', () {
      expect(check(), 0);
      expect('$out', contains('2 old ones left'));
      expect('$err', isEmpty);
    });

    test('fails on a break that is not listed, and says which rule', () {
      write(_provider, "import '../presentation/debts_screen.dart';");

      expect(check(), 1);
      expect('$err', contains('$_provider:1 imports $_screen'));
      expect('$err', contains(describe('application-imports-presentation')));
      expect('$err', isNot(contains(_repository)));
    });

    test('fails on a listed break that is fixed, until it is pruned', () {
      write(_screen, "import 'package:drift/drift.dart';");

      expect(check(), 1);
      expect('$err', contains(old));
      expect('$err', contains('--prune'));

      expect(check(['--prune']), 0);
      expect(parseBaseline(baseline()), {older});
      expect(check(), 0);
    });

    test('--prune adds nothing: a new break still fails', () {
      write(
        _screen,
        "import '../../../data/repositories/debts_repository.dart';",
      );
      write(_provider, "import '../presentation/debts_screen.dart';");

      expect(check(['--prune']), 1);
      expect(parseBaseline(baseline()), {old});
      expect(check(), 1);
    });

    test('with no baseline every break is new', () {
      File('${root.path}/$baselinePath').deleteSync();

      expect(check(), 1);
      expect('$err', contains(_repository));
    });

    test('--list prints every break in the form of the baseline', () {
      expect(check(['--list']), 0);
      expect(parseBaseline('$out'), {old, older});
    });

    test('an option it does not know is an error', () {
      expect(check(['--update']), 2);
      expect(check(['--list', '--prune']), 2);
    });
  });
}
