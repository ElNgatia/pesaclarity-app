import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../shared/widgets/states.dart';
import '../../../theme/pesa_colors.dart';
import '../application/skip_providers.dart';

/// A row that can be skipped: a Skip button at its end, and a swipe left
/// does the same. [onSkip] runs either way.
class SkipRow extends StatelessWidget {
  const SkipRow({
    required this.rowKey,
    required this.title,
    required this.onSkip,
    this.subtitle,
    this.onTap,
    this.leading,
    super.key,
  });

  final Key rowKey;
  final Widget title;
  final Widget? subtitle;
  final Widget? leading;
  final VoidCallback? onTap;
  final VoidCallback onSkip;

  @override
  Widget build(BuildContext context) {
    final colors = PesaColors.of(context);
    return Dismissible(
      key: rowKey,
      direction: DismissDirection.endToStart,
      background: Container(
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.only(right: 20),
        color: colors.floating,
        child: const Text('Skip'),
      ),
      onDismissed: (_) => onSkip(),
      child: ListTile(
        leading: leading,
        title: title,
        subtitle: subtitle,
        onTap: onTap,
        trailing: TextButton(
          key: Key('skip-${(rowKey as ValueKey<Object>).value}'),
          onPressed: onSkip,
          child: const Text('Skip'),
        ),
      ),
    );
  }
}

/// Skips [items] and says so, with Undo: `Skipped Naivas Westlands.`
Future<void> skipWithNote(
  BuildContext context,
  WidgetRef ref,
  List<ToSkip> items, {
  required String said,
  VoidCallback? onUndo,
}) async {
  final messenger = ScaffoldMessenger.of(context);
  await skipItems(ref, items);
  showNoteOn(
    messenger,
    said,
    action: 'Undo',
    onAction: () {
      onUndo?.call();
      unskipItems(ref, [for (final i in items) i.key]);
    },
  );
}

/// Asks before skipping something that may be a real problem, such as a
/// balance gap or the restore check. True when the person chose Skip.
Future<bool> askBeforeSkipping(
  BuildContext context, {
  required String title,
  required String body,
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Keep it'),
          ),
          TextButton(
            key: const Key('skip-anyway'),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Skip'),
          ),
        ],
      ),
    ) ??
    false;

/// A card in Things to sort that can be skipped as a whole: [child] with
/// a Skip button under it, or nothing once skipped. With [askFirst], a
/// real problem, it asks before skipping.
class SkipThing extends ConsumerWidget {
  const SkipThing({
    required this.name,
    required this.title,
    required this.child,
    required this.shows,
    this.askFirst = false,
    super.key,
  });

  /// The thing's key, such as `check-in:2026-11-29`.
  final String name;

  /// How the Skipped list names it.
  final String title;
  final Widget child;

  /// Whether the card shows at all; the Skip button only shows with it.
  final bool shows;
  final bool askFirst;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!shows) return const SizedBox.shrink();
    final key = skippedThingKey(name);
    if (ref.watch(skippedKeysProvider).contains(key)) {
      return const SizedBox.shrink();
    }
    Future<void> skip() async {
      if (askFirst &&
          !await askBeforeSkipping(
            context,
            title: 'Skip $title?',
            body:
                'This may be a real problem with your balances. Skipped, '
                'it waits in Profile › Sorting › Skipped.',
          )) {
        return;
      }
      if (!context.mounted) return;
      await skipWithNote(context, ref, [
        (key: key, title: title, detail: 'From Things to sort'),
      ], said: 'Skipped $title.');
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        child,
        Align(
          alignment: Alignment.centerRight,
          child: TextButton(
            key: Key('skip-thing-$name'),
            onPressed: skip,
            child: const Text('Skip'),
          ),
        ),
      ],
    );
  }
}
