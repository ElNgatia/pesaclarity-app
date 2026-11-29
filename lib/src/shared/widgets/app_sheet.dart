import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import '../../theme/layout.dart';
import '../../theme/pesa_colors.dart';
import '../accessibility.dart';
import '../adaptive/adaptive.dart';

/// Opens a sheet from the bottom the same way everywhere: as tall as it
/// needs, with a handle to drag it away and a close button, clear of the
/// phone's edges. Build it with [SheetBody].
Future<T?> showAppSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
}) {
  // A note that would cover the sheet's buttons goes ([ClearOfSheets]).
  _sheetsOpened.value++;
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    // Shows in place, without sliding up, when the phone asks for less
    // motion.
    sheetAnimationStyle: reduceMotion(context)
        ? AnimationStyle.noAnimation
        : null,
    builder: (context) => SheetFrame(child: builder(context)),
  );
}

/// The top of every sheet: the drag handle in the middle and a close
/// button at the start, so a sheet can be shut with a tap as well as a
/// drag. [child] goes under it.
class SheetFrame extends StatefulWidget {
  const SheetFrame({required this.child, super.key});

  final Widget child;

  /// The height of the row with the handle and the close button.
  static const topHeight = Layout.minTouch;

  @override
  State<SheetFrame> createState() => _SheetFrameState();
}

/// A sheet with a form asks before a tap above it, a swipe down, the back
/// button or the close button throws away what the person typed in it.
/// Saving closes it without asking, and with nothing typed it closes as any
/// sheet. Text the sheet puts in a field itself, such as an amount owed
/// filled in once it loads or a name that follows a choice, is not typed,
/// whether it is set before the first frame or after.
class _SheetFrameState extends State<SheetFrame> {
  /// The form's text fields, each with the text the person did not type:
  /// what it held when first seen, or what the sheet last set it to.
  final _given = <TextEditingController, String>{};
  final _listeners = <TextEditingController, VoidCallback>{};
  var _hasForm = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _noteFields());
  }

  @override
  void dispose() {
    for (final MapEntry(key: field, value: listener) in _listeners.entries) {
      field.removeListener(listener);
    }
    super.dispose();
  }

  /// Follows each field not seen before: as the sheet opens, and before
  /// each touch, so a form that shows later counts too.
  void _noteFields() {
    if (!mounted) return;
    final fields = _follow();
    if (fields.isNotEmpty && !_hasForm) setState(() => _hasForm = true);
  }

  /// Starts following each field not seen before, from what it holds now,
  /// and returns them all.
  List<TextEditingController> _follow() {
    final fields = _fields();
    for (final field in fields) {
      if (_given.containsKey(field)) continue;
      _given[field] = field.text;
      void changed() {
        // Set by the sheet: `text =` leaves no cursor, while typing,
        // pasting or deleting always leaves one where the person is.
        if (!field.selection.isValid) _given[field] = field.text;
      }

      field.addListener(changed);
      _listeners[field] = changed;
    }
    return fields;
  }

  /// The text fields in a form on this sheet.
  List<TextEditingController> _fields() {
    final found = <TextEditingController>[];
    void visit(Element element, bool inForm) {
      final widget = element.widget;
      if (inForm && widget is EditableText) found.add(widget.controller);
      element.visitChildren((child) => visit(child, inForm || widget is Form));
    }

    if (mounted) context.visitChildElements((child) => visit(child, false));
    return found;
  }

  /// Whether the person typed anything in the form that is still there.
  bool get _typed =>
      _hasForm && _follow().any((field) => field.text != _given[field]);

  Future<void> _closing(bool didPop, Object? result) async {
    if (didPop) return;
    final route = ModalRoute.of(context);
    if (_typed &&
        !await confirmDelete(
          context,
          title: 'Discard what you typed?',
          body: "It isn't saved yet.",
          action: 'Discard',
        )) {
      return;
    }
    // Once only, should two taps both ask it to close.
    if (mounted && (route?.isCurrent ?? false)) {
      Navigator.of(context).pop(result);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final frame = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: SheetFrame.topHeight,
          child: Stack(
            alignment: Alignment.center,
            children: [
              ExcludeSemantics(
                child: Container(
                  width: 32,
                  height: 4,
                  decoration: BoxDecoration(
                    color: scheme.onSurfaceVariant.withValues(alpha: 0.4),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              PositionedDirectional(
                start: 4,
                top: 0,
                bottom: 0,
                child: IconButton(
                  icon: const Icon(Icons.close),
                  tooltip: 'Close',
                  onPressed: () => Navigator.of(context).maybePop(),
                ),
              ),
            ],
          ),
        ),
        Flexible(child: widget.child),
      ],
    );
    return PopScope<Object?>(
      canPop: !_hasForm,
      onPopInvokedWithResult: _closing,
      // Once something is typed, a swipe down asks too, rather than
      // dragging the sheet away.
      child: RawGestureDetector(
        gestures: {
          _DragWhenTyped: GestureRecognizerFactoryWithHandlers<_DragWhenTyped>(
            () => _DragWhenTyped(() => _typed),
            (drag) => drag.onEnd = (details) {
              if ((details.primaryVelocity ?? 0) >= 0) {
                Navigator.of(context).maybePop();
              }
            },
          ),
        },
        child: Listener(onPointerDown: (_) => _noteFields(), child: frame),
      ),
    );
  }
}

/// A drag down the sheet, taken only while [typed] says something is
/// typed; otherwise the sheet's own drag has it.
class _DragWhenTyped extends VerticalDragGestureRecognizer {
  _DragWhenTyped(this.typed);

  final bool Function() typed;

  @override
  bool isPointerAllowed(PointerEvent event) =>
      typed() && super.isPointerAllowed(event);
}

/// A sheet's content: its [title], an optional [subtitle], then
/// [children] at full width. The main button goes last in [children]. It
/// scrolls when tall and stays above the keyboard.
class SheetBody extends StatelessWidget {
  const SheetBody({
    required this.children,
    this.title,
    this.subtitle,
    super.key,
  });

  final String? title;
  final String? subtitle;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SingleChildScrollView(
        // Clear of the phone's gesture bar, which the sheet's safe area
        // leaves out.
        padding: EdgeInsets.fromLTRB(
          Layout.gutter,
          0,
          Layout.gutter,
          Layout.screenBottom + MediaQuery.paddingOf(context).bottom,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (title != null)
              Semantics(
                header: true,
                child: Text(title!, style: theme.textTheme.headlineSmall),
              ),
            if (subtitle != null) ...[
              const SizedBox(height: 4),
              Text(
                subtitle!,
                style: theme.textTheme.bodyMedium!.copyWith(
                  color: PesaColors.of(context).textMuted,
                ),
              ),
            ],
            if (title != null || subtitle != null) const SizedBox(height: 16),
            ...children,
          ],
        ),
      ),
    );
  }
}

/// How many sheets [showAppSheet] has opened, for [ClearOfSheets].
final _sheetsOpened = ValueNotifier<int>(0);

/// The text of a note that goes when a sheet opens, so it never covers
/// the sheet's buttons, as "Use for all" would. Other notes stay.
class ClearOfSheets extends StatefulWidget {
  const ClearOfSheets({required this.child, super.key});

  final Widget child;

  @override
  State<ClearOfSheets> createState() => _ClearOfSheetsState();
}

class _ClearOfSheetsState extends State<ClearOfSheets> {
  @override
  void initState() {
    super.initState();
    _sheetsOpened.addListener(_hide);
  }

  @override
  void dispose() {
    _sheetsOpened.removeListener(_hide);
    super.dispose();
  }

  /// Built only while its note shows, so the note showing is this one.
  void _hide() => ScaffoldMessenger.maybeOf(context)?.hideCurrentSnackBar();

  @override
  Widget build(BuildContext context) => widget.child;
}
