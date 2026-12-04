// Shared set-up for the marketing screenshots (README, Screenshots).
//
// The screens are the app's own widgets, filled with made-up records and
// drawn with the app's real fonts, at a phone size, in light and dark. They
// only run when asked for, so the normal test run skips them:
//
//   tool/screenshots.sh [out-dir]
//
// The same screens make the accessibility check (tool/accessibility.sh):
// each at the phone's larger text sizes, in light, dark and high contrast,
// failing on anything that overflows, an amount cut short, a field's label
// cut short, a row name in Activity or Money cut before its second line, a
// word drawn across two lines in any text, a tap target that is too small
// or a button with no label. Text contrast is reported here and failed by
// tool/accessibility.sh on any screen.
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pesaclarity/src/features/home/presentation/add_menu.dart';
import 'package:pesaclarity/src/features/look/presentation/field_style_theme.dart';
import 'package:pesaclarity/src/routing/app_shell.dart';
import 'package:pesaclarity/src/shared/accessibility.dart';
import 'package:pesaclarity/src/shared/widgets/amounts_hidden.dart';
import 'package:pesaclarity/src/shared/widgets/marks.dart';
import 'package:pesaclarity/src/theme/app_theme.dart';

import '../helpers/app_fonts.dart';
import '../helpers/test_app.dart';
import '../helpers/whole_words.dart';
import 'text_contrast_skips.dart';

/// Set by tool/screenshots.sh; without it every screenshot test is skipped.
const generateScreenshots = bool.fromEnvironment('SCREENSHOTS');

/// Set by `tool/screenshots.sh --iphone`: draw the screens as an iPhone
/// shows them, with the home indicator's space at the foot.
const iPhoneScreenshots = bool.fromEnvironment('SCREENSHOTS_IPHONE');

/// The home indicator's space at the foot of an iPhone, in points.
const homeIndicatorHeight = 34.0;

/// Where the PNGs go.
const screenshotsDir = String.fromEnvironment(
  'SCREENSHOTS_OUT',
  defaultValue: 'build/screenshots',
);

/// Set by tool/accessibility.sh: every screen at [accessibilityScales] in
/// light and dark, and at the usual size in high contrast too.
const checkAccessibility = bool.fromEnvironment('ACCESSIBILITY');

/// Where the accessibility check writes its contrast report and, when
/// [accessibilityShots] is set, a PNG of each screen at each size.
const accessibilityDir = String.fromEnvironment(
  'ACCESSIBILITY_OUT',
  defaultValue: 'build/accessibility',
);

/// Whether the accessibility check saves what each screen looks like.
const accessibilityShots = bool.fromEnvironment('ACCESSIBILITY_SHOTS');

/// The text sizes the phone's settings offer that the screens must fit:
/// the usual, then larger up to twice the size.
const accessibilityScales = [1.0, 1.3, 1.5, 2.0];

/// A 390 × 844 phone at 3x: 1170 × 2532 pixels.
const phoneSize = Size(1170, 2532);
const phonePixelRatio = 3.0;

/// The status bar's height, in logical pixels.
const statusBarHeight = 47.0;

/// The theme the screen being drawn uses.
ThemeData get shotTheme => _contrast
    ? (_dark ? AppTheme.darkHighContrast : AppTheme.lightHighContrast)
    : (_dark ? AppTheme.dark : AppTheme.light);
var _dark = false;

/// A [MaterialApp] as the app builds one, in [shotTheme].
Widget shotApp(Widget home, {GlobalKey<NavigatorState>? navigatorKey}) =>
    MaterialApp(
      navigatorKey: navigatorKey,
      debugShowCheckedModeBanner: false,
      theme: shotTheme,
      builder: _shotBuilder,
      home: home,
    );

/// A [MaterialApp.router] as the app builds one, in [shotTheme], for
/// screens that move between routes.
Widget shotRouterApp(RouterConfig<Object> router) => MaterialApp.router(
  routerConfig: router,
  debugShowCheckedModeBanner: false,
  theme: shotTheme,
  builder: _shotBuilder,
);

Widget _shotBuilder(BuildContext context, Widget? child) => Theme(
  data: accessibleTheme(context, Theme.of(context)),
  child: AmountsHiddenScope(child: FieldStyleTheme(child: child!)),
);

/// [body] in the tab bar with the + beside it, as the app's shell shows
/// it; over [root] when given, so it has a back arrow.
Widget tabShell(
  Widget body, {
  required List<PillDestination> tabs,
  required int index,
  Widget? root,
}) => Scaffold(
  body: root == null
      ? body
      : Navigator(
          onGenerateInitialRoutes: (_, _) => [
            MaterialPageRoute<void>(builder: (_) => root),
            MaterialPageRoute<void>(builder: (_) => body),
          ],
        ),
  bottomNavigationBar: SafeArea(
    minimum: const EdgeInsets.fromLTRB(12, 0, 12, 20),
    child: Row(
      children: [
        Expanded(
          child: PillNavigationBar(
            destinations: tabs,
            selectedIndex: index,
            onSelected: (_) {},
          ),
        ),
        const SizedBox(width: 12),
        const MainAddButton(),
      ],
    ),
  ),
);

/// Registers screen [name] twice, light and dark. [body] pumps the screen
/// (using [shotApp] or [shotTheme]) and calls [snap] with the file stem.
///
/// [statusBar] leaves a status bar's worth of space at the top.
///
/// With [checkAccessibility] it registers the screen once for each text
/// size in [accessibilityScales] and theme instead, and [snap] checks it.
void screenshot(
  String name,
  Future<void> Function(WidgetTester tester) body, {
  bool statusBar = true,
}) {
  if (checkAccessibility) {
    for (final scale in accessibilityScales) {
      for (final (dark, contrast) in [
        (false, false),
        (true, false),
        if (scale == 1.0) ...[(false, true), (true, true)],
      ]) {
        final theme =
            '${contrast ? 'contrast-' : ''}${dark ? 'dark' : 'light'}';
        testWidgets('$name at ${scale}x text ($theme)', (tester) async {
          _scale = scale;
          _contrast = contrast;
          tester.platformDispatcher.textScaleFactorTestValue = scale;
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          if (contrast) {
            tester.platformDispatcher.accessibilityFeaturesTestValue =
                const FakeAccessibilityFeatures(highContrast: true);
            addTearDown(
              tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
            );
          }
          final handle = tester.ensureSemantics();
          try {
            await _draw(
              tester,
              name,
              dark,
              '$theme-${scale}x',
              statusBar,
              body,
            );
          } finally {
            handle.dispose();
            _scale = 1;
            _contrast = false;
          }
        });
      }
    }
    return;
  }
  for (final dark in [false, true]) {
    final theme = dark ? 'dark' : 'light';
    testWidgets('$name ($theme)', skip: !generateScreenshots, (tester) async {
      await _draw(tester, name, dark, theme, statusBar, body);
    });
  }
}

Future<void> _draw(
  WidgetTester tester,
  String name,
  bool dark,
  String suffix,
  bool statusBar,
  Future<void> Function(WidgetTester tester) body,
) async {
  _dark = dark;
  // Tests draw shadows as solid outlines unless told otherwise.
  debugDisableShadows = false;
  try {
    await tester.runAsync(_loadFonts);
    tester.view.physicalSize = phoneSize;
    tester.view.devicePixelRatio = phonePixelRatio;
    var top = 0.0;
    var bottom = 0.0;
    if (statusBar) top = statusBarHeight * phonePixelRatio;
    if (iPhoneScreenshots) {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      bottom = homeIndicatorHeight * phonePixelRatio;
    }
    if (top > 0 || bottom > 0) {
      final padding = FakeViewPadding(top: top, bottom: bottom);
      tester.view.padding = padding;
      tester.view.viewPadding = padding;
    }
    tester.platformDispatcher.platformBrightnessTestValue = dark
        ? Brightness.dark
        : Brightness.light;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
    _name = name;
    _current = '$name-$suffix';
    await body(tester);
  } finally {
    debugDisableShadows = true;
    _dark = false;
    // Unmount, so Drift's stream queries close inside the fake clock. Even
    // when a check fails: left open, they hang the file's next test.
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(Duration.zero);
    debugDefaultTargetPlatformOverride = null;
  }
}

var _scale = 1.0;
var _contrast = false;
String? _name;

String? _current;

/// Writes what is on screen now to `<name>-<theme>.png`, or, with [variant],
/// `<variant>-<theme>.png` for a second screen from the same test.
Future<void> snap(WidgetTester tester, {String? variant}) async {
  await settleFrames(tester);
  if (checkAccessibility) {
    if (accessibilityShots) await _write(tester, variant);
    await _check(tester, variant ?? _name!);
    await _scrollThrough(tester, variant ?? _name!);
    return;
  }
  await _write(tester, variant);
}

/// Writes the whole of the screen's first list, however long, to
/// `<variant>-<theme>.png`: the phone made as tall as the list needs.
Future<void> snapFull(WidgetTester tester, {required String variant}) async {
  final position = tester
      .state<ScrollableState>(find.byType(Scrollable).first)
      .position;
  final extra = position.maxScrollExtent * phonePixelRatio;
  final size = Size(phoneSize.width, phoneSize.height + extra);
  tester.view.physicalSize = size;
  await settleFrames(tester);
  await _write(tester, variant, size: size);
  tester.view.physicalSize = phoneSize;
  await settleFrames(tester);
}

Future<void> _write(
  WidgetTester tester,
  String? variant, {
  Size size = phoneSize,
}) async {
  final stem = checkAccessibility
      ? '${variant ?? _name}-${_current!.substring(_name!.length + 1)}'
      : variant == null
      ? _current!
      : '$variant-${_dark ? 'dark' : 'light'}';
  final layer = tester.binding.renderViews.first.debugLayer! as OffsetLayer;
  await tester.runAsync(() async {
    final image = await layer.toImage(Offset.zero & size);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    const dir = checkAccessibility ? accessibilityDir : screenshotsDir;
    Directory(dir).createSync(recursive: true);
    File('$dir/$stem.png').writeAsBytesSync(bytes!.buffer.asUint8List());
  });
}

var _fontsLoaded = false;

/// The app's fonts and the Material icons, in place of the test font whose
/// every glyph is a square.
Future<void> _loadFonts() async {
  if (_fontsLoaded) return;
  await loadAppFonts();
  await (FontLoader(
    'MaterialIcons',
  )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
  _fontsLoaded = true;
}

/// The accessibility checks on what is on screen now, as [screen]: nothing
/// overflowing (Flutter reports that as an error, which fails the test), no
/// amount cut short, no word broken across two lines, tap targets big enough on Android and iPhone, and a
/// label on everything that can be tapped. Text contrast is written to the
/// report, not failed on.
Future<void> _check(WidgetTester tester, String screen) async {
  // An overflow needs no check here: Flutter reports it as an error, with
  // the widget that overflowed, and the test fails when it ends.
  _expectNothingCut(tester, screen);
  if (const bool.fromEnvironment('DUMP')) {
    debugDumpSemanticsTree();
  }
  await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
  await expectLater(tester, meetsGuideline(iOSTapTargetGuideline));
  await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
  if (_scale == 1.0) {
    final contrast = await const _GlobalTextContrast().evaluate(tester);
    _report('contrast', screen, {
      'passed': contrast.passed,
      'reason': contrast.reason,
    });
  }
}

/// An amount such as `1,200`, `24.50`, `KES 950` or `KES •••••`.
final _amount = RegExp(
  r'\d{1,3}(?:,\d{3})+|\d\.\d{2}\b|\b[A-Z]{3} (?:\d|•)|•••',
);

/// Fails when an amount on screen is cut short: ellipsized, clipped or
/// narrower than its number, as amounts are always shown whole. Fails too
/// when a field's label is cut short (labels sit above their field and
/// wrap), when a row name in Activity or Money ends in "..." before it
/// has used its second line, or when any text draws a word across two
/// lines. Other text that runs out of its lines, such as a long name
/// ellipsized after two lines, is written to the report.
void _expectNothingCut(WidgetTester tester, String screen) {
  final cut = <String>[];
  final labels = <String>[];
  final names = <String>[];
  final broken = <String>[];
  final shortened = <String>[];
  void visit(RenderObject object) {
    if (object is RenderParagraph &&
        object.attached &&
        object.hasSize &&
        !object.debugNeedsLayout) {
      final text = object.text.toPlainText();
      final hasAmount = text.contains(_amount);
      final element = switch (object.debugCreator) {
        final DebugCreator c => c.element,
        _ => null,
      };
      final decorator = element
          ?.findAncestorWidgetOfExactType<InputDecorator>()
          ?.decoration;
      final isLabel = decorator != null && decorator.labelText == text;
      final clipped =
          !object.softWrap &&
          object.size.width + 0.5 <
              object.getMaxIntrinsicWidth(double.infinity);
      if (isLabel && (object.didExceedMaxLines || clipped)) {
        labels.add('"$text" is cut, in ${_creator(object)}');
      }
      if (element?.findAncestorWidgetOfExactType<RowName>() != null &&
          object.didExceedMaxLines &&
          _lineCount(object) < RowName.maxLines) {
        names.add('"$text" is cut on one line, in ${_creator(object)}');
      }
      for (final word in brokenWords(object)) {
        broken.add('"$word" is drawn across two lines, in ${_creator(object)}');
      }
      if (object.didExceedMaxLines) {
        (hasAmount ? cut : shortened).add(
          '"$text" runs out of its lines, in ${_creator(object)}',
        );
      } else if (!hasAmount) {
        // On one line and wider than its box: faded or clipped at the edge.
        if (!object.softWrap &&
            !_inHorizontalScroll(object) &&
            object.size.width + 0.5 <
                object.getMaxIntrinsicWidth(double.infinity)) {
          shortened.add('"$text" is clipped, in ${_creator(object)}');
        }
      } else {
        // Its widest unbreakable part, the number, must fit, and on one
        // line all of it must, unless it scrolls sideways (FigureText's
        // last resort).
        final whole = object.softWrap
            ? object.getMinIntrinsicWidth(double.infinity)
            : object.getMaxIntrinsicWidth(double.infinity);
        final scrolls = _inHorizontalScroll(object);
        if (!scrolls && object.size.width + 0.5 < whole) {
          cut.add(
            '"$text" is cut: ${object.size.width} of $whole wide, in '
            '${_creator(object)}',
          );
        }
      }
    }
    object.visitChildren(visit);
  }

  for (final view in tester.binding.renderViews) {
    view.visitChildren(visit);
  }
  if (shortened.isNotEmpty) {
    _report('shortened', screen, {'text': shortened});
  }
  expect(cut, isEmpty, reason: 'An amount is cut short at ${_scale}x text');
  expect(
    labels,
    isEmpty,
    reason: "A field's label is cut short at ${_scale}x text",
  );
  expect(
    names,
    isEmpty,
    reason: 'A row name is cut before its second line at ${_scale}x text',
  );
  expect(
    broken,
    isEmpty,
    reason: 'A word is broken across two lines at ${_scale}x text',
  );
}

/// How many lines [text] is drawn on.
int _lineCount(RenderParagraph text) => {
  for (final box in text.getBoxesForSelection(
    TextSelection(baseOffset: 0, extentOffset: text.text.toPlainText().length),
  ))
    box.top.round(),
}.length;

/// Adds a line to `<kind>.jsonl` in [accessibilityDir].
void _report(String kind, String screen, Map<String, Object?> fields) {
  final theme = '${_contrast ? 'contrast-' : ''}${_dark ? 'dark' : 'light'}';
  Directory(accessibilityDir).createSync(recursive: true);
  File('$accessibilityDir/$kind.jsonl').writeAsStringSync(
    '${jsonEncode({'screen': screen, 'theme': theme, 'scale': _scale, ...fields})}\n',
    mode: FileMode.append,
  );
}

/// The widget [object] was built by, with where in the app's code.
String _creator(RenderObject object) {
  final creator = object.debugCreator;
  if (creator is! DebugCreator) return '$creator';
  final where = debugTransformDebugCreator([DiagnosticsDebugCreator(creator)])
      .map((n) => n.toStringDeep().replaceAll('\n', ' '))
      .join(' ');
  return '${creator.element.debugGetCreatorChain(4)} $where';
}

/// Scrolls each list on screen to its end and back, a screenful at a
/// time, so the rows below the fold are laid out and checked too: an
/// overflow among them fails the test, as does an amount cut short.
Future<void> _scrollThrough(WidgetTester tester, String screen) async {
  final lists = tester
      .stateList<ScrollableState>(find.byType(Scrollable))
      .where(
        (s) =>
            axisDirectionToAxis(s.axisDirection) == Axis.vertical &&
            s.position.maxScrollExtent > 0,
      )
      .toList();
  for (final list in lists) {
    final position = list.position;
    for (var i = 0; i < 40 && position.pixels < position.maxScrollExtent; i++) {
      position.jumpTo(
        math.min(
          position.pixels + position.viewportDimension * 0.8,
          position.maxScrollExtent,
        ),
      );
      await tester.pump();
      _expectNothingCut(tester, screen);
    }
    position.jumpTo(0);
    await tester.pump();
  }
}

bool _inHorizontalScroll(RenderObject object) {
  for (var p = object.parent; p != null; p = p.parent) {
    if (p is RenderViewportBase && p.axis == Axis.horizontal) return true;
  }
  return false;
}

/// Flutter's [textContrastGuideline], measured where the text is drawn.
///
/// The stock check takes each text's semantics rect, which is local to its
/// parent node, and samples a picture drawn at logical size. Here every
/// text is mapped to global coordinates through its render transform and
/// sampled from the screen at full (physical) resolution,
/// so text inside nested or scrolled layouts (the Time grid, a form field)
/// is measured where it really is. The thresholds are WCAG's, as before:
/// 4.5:1, or 3:1 for large text.
class _GlobalTextContrast extends MinimumTextContrastGuideline {
  const _GlobalTextContrast();

  @override
  Future<Evaluation> evaluate(WidgetTester tester) async {
    var result = const Evaluation.pass();
    for (final view in tester.binding.renderViews) {
      final layer = view.debugLayer! as OffsetLayer;
      final ratio = view.flutterView.devicePixelRatio;
      final logical = view.size;
      final (image, data) = (await tester.runAsync(() async {
        // At full resolution: drawn at logical size, thin glyph strokes
        // blur into the background and read as low contrast.
        final image = await layer.toImage(Offset.zero & (logical * ratio));
        return (image, (await image.toByteData())!);
      }))!;
      final seen = <RenderObject>{};
      for (final element
          in find
              .byWidgetPredicate((w) => w is Text || w is EditableText)
              .hitTestable()
              .evaluate()) {
        final box = element.renderObject;
        if (box is! RenderBox || !box.hasSize || !seen.add(box)) continue;
        final (text, style) = switch (element.widget) {
          Text(:final data, :final textSpan, :final style) => (
            data ?? textSpan?.toPlainText() ?? '',
            style == null || style.inherit
                ? DefaultTextStyle.of(element).style.merge(style)
                : style,
          ),
          final EditableText e => (e.controller.text, e.style),
          _ => ('', null),
        };
        if (text.trim().isEmpty || style == null) continue;
        final toGlobal = box.getTransformTo(null);
        final visible = _visibleArea(box, Offset.zero & logical);
        // Text cut by a clip (a grid column at the card's edge, scrolled
        // part out of view) is read once scrolled into view, not here.
        final drawn = MatrixUtils.transformRect(toGlobal, box.paintBounds);
        final room = visible.inflate(.5);
        if (!room.contains(drawn.topLeft) ||
            !room.contains(drawn.bottomRight - const Offset(.01, .01))) {
          continue;
        }
        if (contrastSkip(tester, box, text, drawn) != null) continue;
        // A little room each side for the background beside the glyphs, but
        // none above or below: the line height leaves that, and reaching
        // further takes in a field's edge, commoner than the thin glyphs.
        final global = MatrixUtils.transformRect(
          toGlobal,
          Rect.fromLTRB(
            box.paintBounds.left - 4,
            box.paintBounds.top,
            box.paintBounds.right + 4,
            box.paintBounds.bottom,
          ),
        ).intersect(visible);
        // Global logical bounds, in the picture's physical pixels.
        final rect = Rect.fromLTRB(
          global.left * ratio,
          global.top * ratio,
          global.right * ratio,
          global.bottom * ratio,
        );
        final found = _contrastIn(data, rect, image.width);
        if (found == null) continue;
        final target = targetContrastRatio(
          style.fontSize,
          bold: style.fontWeight == FontWeight.bold,
        );
        if (found.$1 + 0.01 < target) {
          result += Evaluation.fail(
            '"$text" at $global: expected contrast of at least $target but '
            'found ${found.$1.toStringAsFixed(2)} for a font size of '
            '${style.fontSize} (light ${found.$2}, dark ${found.$3})\n',
          );
        }
      }
      image.dispose();
    }
    return result;
  }
}

/// The contrast of the commonest light and dark colours in [rect], split
/// as Flutter's check splits them: either side of the mean HSL lightness.
(double, Color, Color)? _contrastIn(ByteData data, Rect rect, int width) {
  final counts = <Color, int>{};
  for (var y = rect.top.floor(); y < rect.bottom.ceil(); y++) {
    for (var x = rect.left.floor(); x < rect.right.ceil(); x++) {
      final i = (y * width + x) * 4;
      if (i + 3 >= data.lengthInBytes) continue;
      final c = Color.fromARGB(
        data.getUint8(i + 3),
        data.getUint8(i),
        data.getUint8(i + 1),
        data.getUint8(i + 2),
      );
      counts[c] = (counts[c] ?? 0) + 1;
    }
  }
  if (counts.isEmpty) return null;
  var total = 0.0;
  var n = 0;
  counts.forEach((c, k) {
    total += HSLColor.fromColor(c).lightness * k;
    n += k;
  });
  final mean = total / n;
  MapEntry<Color, int>? light;
  MapEntry<Color, int>? dark;
  for (final e in counts.entries) {
    if (HSLColor.fromColor(e.key).lightness <= mean) {
      if (e.value > (dark?.value ?? 0)) dark = e;
    } else if (e.value > (light?.value ?? 0)) {
      light = e;
    }
  }
  final l = (light ?? dark)!.key;
  final d = (dark ?? light)!.key;
  return ((l.computeLuminance() + .05) / (d.computeLuminance() + .05), l, d);
}

/// The part of [area] (global) that [object]'s ancestors don't clip away,
/// so text half scrolled out of view is measured only where it shows.
Rect _visibleArea(RenderObject object, Rect area) {
  var visible = area;
  for (
    var child = object, parent = object.parent;
    parent != null;
    child = parent, parent = parent.parent
  ) {
    final clip = parent.describeApproximatePaintClip(child);
    if (clip != null) {
      visible = visible.intersect(
        MatrixUtils.transformRect(parent.getTransformTo(null), clip),
      );
    }
  }
  return visible;
}
