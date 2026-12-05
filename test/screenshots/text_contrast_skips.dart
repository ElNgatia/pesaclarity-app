import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

/// Text the contrast check leaves out, as WCAG 1.4.3 does: text on a
/// control that is switched off, and text hidden under something drawn over
/// it (an open menu). Emoji are pictures, not text, and keep their colours.
String? contrastSkip(
  WidgetTester tester,
  RenderBox box,
  String text,
  Rect drawn,
) {
  if (isEmojiOnly(text)) return 'emoji';
  if (isInactive(box)) return 'inactive';
  if (isCovered(tester, box, drawn)) return 'covered';
  return null;
}

/// Whether [text] holds only emoji (and the joiners between them).
bool isEmojiOnly(String text) {
  final runes = text.runes.where((r) => r != 0x20);
  return runes.isNotEmpty &&
      runes.every(
        (r) =>
            r >= 0x1F000 ||
            (r >= 0x2600 && r <= 0x27BF) ||
            r == 0xFE0F ||
            r == 0x200D,
      );
}

/// Whether [box] sits in a control whose semantics say it is disabled.
bool isInactive(RenderObject box) {
  RenderObject? o = box;
  while (o != null && o.debugSemantics == null) {
    o = o.parent;
  }
  for (var node = o?.debugSemantics; node != null; node = node.parent) {
    final flags = node.getSemanticsData().flagsCollection;
    if (flags.isEnabled == ui.Tristate.isFalse) return true;
  }
  return false;
}

/// Whether part of [drawn] (global) is under something else: a hit test at
/// its corners and middle does not reach [box].
bool isCovered(WidgetTester tester, RenderBox box, Rect drawn) {
  final inner = drawn.deflate(1);
  if (inner.isEmpty) return false;
  for (final point in [
    inner.topLeft,
    inner.topRight,
    inner.bottomLeft,
    inner.bottomRight,
    inner.center,
  ]) {
    final result = HitTestResult();
    tester.binding.hitTestInView(result, point, tester.view.viewId);
    if (!result.path.any((e) => e.target == box)) return true;
  }
  return false;
}
