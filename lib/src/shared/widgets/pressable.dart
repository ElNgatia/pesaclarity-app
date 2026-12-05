import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// How far a pressed button gives way.
const pressedScale = 0.96;

/// [child] that gives way a little while a finger is on it, as a button
/// does when pressed; still when the phone asks for less motion. With
/// [haptic], a light tap is felt as it is pressed.
class Pressable extends StatefulWidget {
  const Pressable({
    required this.child,
    this.enabled = true,
    this.haptic = false,
    super.key,
  });

  final Widget child;
  final bool enabled;
  final bool haptic;

  @override
  State<Pressable> createState() => _PressableState();
}

class _PressableState extends State<Pressable> {
  var _down = false;

  void _set(bool down) {
    if (_down == down) return;
    if (down && widget.haptic) HapticFeedback.selectionClick();
    setState(() => _down = down);
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled || MediaQuery.disableAnimationsOf(context)) {
      return widget.child;
    }
    return Listener(
      onPointerDown: (_) => _set(true),
      onPointerUp: (_) => _set(false),
      onPointerCancel: (_) => _set(false),
      child: AnimatedScale(
        scale: _down ? pressedScale : 1,
        duration: const Duration(milliseconds: 100),
        curve: Curves.easeOut,
        child: widget.child,
      ),
    );
  }
}
