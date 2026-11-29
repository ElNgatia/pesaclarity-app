import 'package:material_ui/material_ui.dart';

import '../../theme/pesa_colors.dart';

/// The spinner while something loads. [inList] for one under a tab's title
/// row; otherwise it fills the screen below the app bar.
class LoadingView extends StatelessWidget {
  const LoadingView({this.inList = false, super.key});

  final bool inList;

  @override
  Widget build(BuildContext context) {
    const spinner = Center(
      child: CircularProgressIndicator.adaptive(semanticsLabel: 'Loading'),
    );
    return inList
        ? const Padding(padding: EdgeInsets.all(32), child: spinner)
        : spinner;
  }
}

/// What shows when something could not load: [message], such as "Your
/// goals could not load.", and Try again.
class ErrorView extends StatelessWidget {
  const ErrorView(this.message, {required this.onRetry, super.key});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // Read out when it appears, as a screen reader would not
          // otherwise know the screen changed.
          Semantics(
            liveRegion: true,
            child: Text(
              message,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodyLarge,
            ),
          ),
          const SizedBox(height: 12),
          TextButton(onPressed: onRetry, child: const Text('Try again')),
        ],
      ),
    ),
  );
}

/// A short line where a list has nothing yet, such as "Sales show here."
class EmptyNote extends StatelessWidget {
  const EmptyNote(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    padding: const EdgeInsets.symmetric(vertical: 32),
    child: Text(
      text,
      textAlign: TextAlign.center,
      style: Theme.of(context).textTheme.bodyMedium!
          .copyWith(color: PesaColors.of(context).textMuted),
    ),
  );
}

/// A short message at the bottom of the screen, such as "Sale saved." It
/// replaces one already showing. A [problem], such as "The export was not
/// made. Try again.", is said in red, as a [ProblemNote].
void showNote(BuildContext context, String text, {bool problem = false}) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: problem ? ProblemNote(text) : Text(text)));
}

/// [showNote] on [messenger], for a note said once the screen or sheet
/// that asked has closed. With [action], such as Undo, it offers it for
/// [actionFor] (a few seconds unless a design says how long) and
/// [onAction] runs when it is tapped.
void showNoteOn(
  ScaffoldMessengerState messenger,
  String text, {
  String? action,
  VoidCallback? onAction,
  Duration actionFor = const Duration(seconds: 6),
}) {
  if (!messenger.mounted) return;
  final offers = action != null && onAction != null;
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(text),
        duration: offers ? actionFor : const Duration(seconds: 4),
        persist: offers ? false : null,
        action: offers
            ? SnackBarAction(label: action, onPressed: onAction)
            : null,
      ),
    );
}

/// The words of a note about something that went wrong, such as "The goal
/// could not be added.": in the red a screen uses for the same words
/// ("Setup could not be finished." above its button), which reads at 4.5:1
/// or more on the note in light and dark. The note itself looks like every
/// other one, from the theme.
class ProblemNote extends StatelessWidget {
  const ProblemNote(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) =>
      Text(text, style: TextStyle(color: Theme.of(context).colorScheme.error));
}
