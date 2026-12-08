// tool/prepare_foss.sh deletes this test with the Shorebird banner.
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pesaclarity/src/config/flavor.dart';
import 'package:pesaclarity/src/features/app_status/presentation/shorebird_patch_banner.dart';
import 'package:pesaclarity/src/theme/app_theme.dart';
import 'package:shorebird_code_push/shorebird_code_push.dart';

class _FakeUpdater implements ShorebirdUpdater {
  _FakeUpdater(this.status, {this.fails = false});

  UpdateStatus status;
  bool fails;
  var updates = 0;

  @override
  bool get isAvailable => true;

  @override
  Future<UpdateStatus> checkForUpdate({UpdateTrack? track}) async => status;

  @override
  Future<void> update({UpdateTrack? track}) async {
    updates++;
    if (fails) throw Exception('offline');
    status = UpdateStatus.restartRequired;
  }

  @override
  Future<Patch?> readCurrentPatch() async => null;

  @override
  Future<Patch?> readNextPatch() async => null;
}

void main() {
  Future<void> pump(
    WidgetTester tester,
    _FakeUpdater updater, {
    AppFlavor flavor = AppFlavor.play,
    bool enabled = true,
    ThemeData? theme,
    double scale = 1,
    bool highContrast = false,
  }) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appFlavorProvider.overrideWithValue(flavor),
          shorebirdUpdaterProvider.overrideWithValue(updater),
        ],
        child: MaterialApp(
          theme: theme ?? AppTheme.light,
          home: MediaQuery(
            data: MediaQueryData(
              size: const Size(320, 640),
              textScaler: TextScaler.linear(scale),
              highContrast: highContrast,
            ),
            child: Scaffold(
              body: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: ShorebirdPatchBanner(enabled: enabled),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('hidden when not built with Shorebird', (tester) async {
    await pump(tester, _FakeUpdater(UpdateStatus.outdated), enabled: false);
    expect(find.byType(Card), findsNothing);
  });

  testWidgets('hidden outside the play flavour', (tester) async {
    await pump(
      tester,
      _FakeUpdater(UpdateStatus.outdated),
      flavor: AppFlavor.foss,
    );
    expect(find.byType(Card), findsNothing);
  });

  testWidgets('hidden when up to date', (tester) async {
    await pump(tester, _FakeUpdater(UpdateStatus.upToDate));
    expect(find.byType(Card), findsNothing);
  });

  testWidgets('Download stages the patch, then asks for a reopen', (
    tester,
  ) async {
    final updater = _FakeUpdater(UpdateStatus.outdated);
    await pump(tester, updater);
    expect(find.text('A Pesa Clarity update is available'), findsOneWidget);
    await tester.tap(find.text('Download'));
    await tester.pumpAndSettle();
    expect(updater.updates, 1);
    expect(find.text('Update ready'), findsOneWidget);
  });

  testWidgets('a failed download offers Try again', (tester) async {
    await pump(tester, _FakeUpdater(UpdateStatus.outdated, fails: true));
    await tester.tap(find.text('Download'));
    await tester.pumpAndSettle();
    expect(find.text('Try again'), findsOneWidget);
  });

  for (final (name, theme, contrast) in [
    ('light', AppTheme.light, false),
    ('dark', AppTheme.dark, false),
    ('light high contrast', AppTheme.lightHighContrast, true),
    ('dark high contrast', AppTheme.darkHighContrast, true),
  ]) {
    testWidgets('fits a narrow phone at 2x text in $name', (tester) async {
      await pump(
        tester,
        _FakeUpdater(UpdateStatus.outdated),
        theme: theme,
        scale: 2,
        highContrast: contrast,
      );
      expect(find.text('Download'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
