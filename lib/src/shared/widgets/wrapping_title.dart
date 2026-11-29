import 'package:material_ui/material_ui.dart';

/// A screen's title in its app bar that goes onto a second line at larger
/// text, rather than ending in "...". The app bar takes [barHeight].
class WrappingTitle extends StatelessWidget {
  const WrappingTitle(this.title, {super.key});

  final String title;

  /// The height of an app bar with [title], a back button and no other
  /// buttons: the usual height, or more when the title wraps, so both of
  /// its lines fit.
  static double barHeight(BuildContext context, String title) {
    final theme = Theme.of(context);
    // Less the back button and the title's spacing either side.
    final width = MediaQuery.sizeOf(context).width - kToolbarHeight - 32;
    final painter = TextPainter(
      text: TextSpan(
        text: title,
        style: theme.appBarTheme.titleTextStyle ?? theme.textTheme.titleLarge,
      ),
      textScaler: MediaQuery.textScalerOf(context),
      textDirection: Directionality.of(context),
      maxLines: 2,
      ellipsis: '…',
    )..layout(maxWidth: width);
    final height = painter.height + 16;
    painter.dispose();
    return height > kToolbarHeight ? height : kToolbarHeight;
  }

  @override
  Widget build(BuildContext context) => Text(
    title,
    // The app bar's titles don't wrap unless asked.
    softWrap: true,
    maxLines: 2,
    overflow: TextOverflow.ellipsis,
  );
}
