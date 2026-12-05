import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../theme/pesa_colors.dart';

/// Share of the row's width a swipe must pass to act.
const swipeSnapShare = 0.3;

/// An action a row offers on a swipe: its label, its icon and what it does.
typedef SwipeAction = ({String label, IconData icon, VoidCallback onAction});

/// A row that sorts itself on a swipe: to the right for [right] (such as
/// accepting a suggested category), to the left for [left] (such as
/// splitting the payment). Past the snap point a light buzz is felt and,
/// on letting go, the action runs and the row springs back. Taps still
/// reach [child]. Screen readers get both as actions on the row.
class SwipeToSort extends StatefulWidget {
  const SwipeToSort({required this.child, this.right, this.left, super.key});

  final Widget child;
  final SwipeAction? right;
  final SwipeAction? left;

  @override
  State<SwipeToSort> createState() => _SwipeToSortState();
}

class _SwipeToSortState extends State<SwipeToSort>
    with SingleTickerProviderStateMixin {
  late final AnimationController _back = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 180),
  )..addListener(() => setState(() => _dx = _from * (1 - _back.value)));
  var _dx = 0.0;
  var _from = 0.0;
  var _snapped = false;
  var _width = 1.0;

  @override
  void dispose() {
    _back.dispose();
    super.dispose();
  }

  SwipeAction? get _action => _dx > 0
      ? widget.right
      : _dx < 0
      ? widget.left
      : null;

  bool get _past => _dx.abs() >= _width * swipeSnapShare;

  void _update(DragUpdateDetails d) {
    var next = _dx + d.primaryDelta!;
    if (widget.right == null && next > 0) next = 0;
    if (widget.left == null && next < 0) next = 0;
    _back.stop();
    setState(() => _dx = next.clamp(-_width * 0.6, _width * 0.6));
    if (_past != _snapped) {
      _snapped = _past;
      if (_snapped) HapticFeedback.lightImpact();
    }
  }

  void _end(DragEndDetails _) {
    final action = _past ? _action : null;
    _snapped = false;
    _from = _dx;
    _back.forward(from: 0);
    action?.onAction();
  }

  @override
  Widget build(BuildContext context) {
    final right = widget.right;
    final left = widget.left;
    if (right == null && left == null) return widget.child;
    final colors = PesaColors.of(context);
    final scheme = Theme.of(context).colorScheme;
    final action = _action;
    final reached = _past;
    return Semantics(
      customSemanticsActions: {
        for (final a in [?right, ?left])
          CustomSemanticsAction(label: a.label): a.onAction,
      },
      child: LayoutBuilder(
        builder: (context, constraints) {
          _width = constraints.maxWidth;
          return GestureDetector(
            behavior: HitTestBehavior.translucent,
            onHorizontalDragUpdate: _update,
            onHorizontalDragEnd: _end,
            child: Stack(
              children: [
                if (action != null)
                  Positioned.fill(
                    child: ExcludeSemantics(
                      child: Container(
                        key: const Key('swipe-behind'),
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        alignment: _dx > 0
                            ? AlignmentDirectional.centerStart
                            : AlignmentDirectional.centerEnd,
                        decoration: BoxDecoration(
                          color: reached ? colors.selected : colors.border,
                          borderRadius: BorderRadius.circular(16),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(action.icon, color: scheme.onSurface),
                            const SizedBox(width: 8),
                            Flexible(
                              child: Text(
                                action.label,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context).textTheme.labelLarge!
                                    .copyWith(color: scheme.onSurface),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                Transform.translate(
                  offset: Offset(_dx, 0),
                  child: ColoredBox(
                    color: _dx == 0
                        ? Colors.transparent
                        : Theme.of(context).scaffoldBackgroundColor,
                    child: widget.child,
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}
