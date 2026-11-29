import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/time/clock.dart';
import '../../../shared/adaptive/adaptive.dart';
import '../../../shared/widgets/states.dart';
import '../../../theme/pesa_colors.dart';
import '../application/app_lock_controller.dart';
import '../application/storage_way_out.dart';
import '../domain/unlock_delay.dart';
import 'pin_pad.dart';

/// Asks for the PIN, or a fingerprint, before anything else shows.
class LockScreen extends ConsumerStatefulWidget {
  const LockScreen({super.key});

  @override
  ConsumerState<LockScreen> createState() => _LockScreenState();
}

class _LockScreenState extends ConsumerState<LockScreen> {
  Timer? _ticker;
  bool _wrong = false;
  bool _waiting = true;

  @override
  void initState() {
    super.initState();
    // Rebuilds each second while a wait runs, and once more when it ends.
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      final waiting =
          ref.read(appLockControllerProvider.notifier).retryAt != null;
      if (waiting || _waiting) setState(() => _waiting = waiting);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _tryBiometric());
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  Future<void> _tryBiometric() async {
    if (!mounted) return;
    await ref.read(appLockControllerProvider.notifier).unlockWithBiometric();
  }

  Future<void> _onPin(String pin) async {
    final result = await ref
        .read(appLockControllerProvider.notifier)
        .enterPin(pin);
    if (mounted) setState(() => _wrong = result != PinCheck.correct);
  }

  @override
  Widget build(BuildContext context) {
    final lock = ref.watch(appLockControllerProvider);
    final controller = ref.read(appLockControllerProvider.notifier);
    final retryAt = controller.retryAt;
    final colors = PesaColors.of(context);

    final String? message;
    if (retryAt != null) {
      final now = ref.read(clockProvider)();
      message =
          'Too many wrong PINs. Try again in '
          '${_countdown(retryAt.difference(now))}.';
    } else if (_wrong) {
      final left = freePinAttempts - lock.attempts.failed;
      message = left > 0
          ? "That PIN didn't match. $left ${left == 1 ? 'try' : 'tries'} "
                'left before a wait.'
          : "That PIN didn't match. Try again.";
    } else {
      message = null;
    }

    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
            child: Column(
              children: [
                Icon(
                  Icons.lock_outline,
                  size: 32,
                  color: PesaColors.of(context).link,
                ),
                const SizedBox(height: 16),
                PinPad(
                  title: 'Enter your PIN',
                  message: message,
                  messageIsError: message != null,
                  enabled: retryAt == null,
                  onCompleted: _onPin,
                  extraKey: lock.settings.biometricEnabled
                      ? IconButton(
                          tooltip: 'Use fingerprint',
                          onPressed: _tryBiometric,
                          icon: const Icon(Icons.fingerprint, size: 32),
                        )
                      : null,
                  footer: Text(
                    'Forgot your PIN? Reinstall the app and restore '
                    'from your backup.',
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.bodySmall!
                        .copyWith(color: colors.textMuted),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

String _countdown(Duration left) {
  final seconds = left.inSeconds + (left.inMilliseconds % 1000 > 0 ? 1 : 0);
  return '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';
}

/// Covers the app with [LockScreen] while locked, keeping the screens
/// underneath in place for when the person unlocks.
class AppLockGate extends ConsumerWidget {
  const AppLockGate({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = ref.watch(
      appLockControllerProvider.select((state) => state.status),
    );
    return switch (status) {
      LockStatus.loading || LockStatus.unlocked => child,
      LockStatus.locked => Stack(
        children: [
          Offstage(child: TickerMode(enabled: false, child: child)),
          const _LockOverlay(),
        ],
      ),
      LockStatus.failed => const _LockFailedNavigator(),
    };
  }
}

/// Gives [LockScreen] its own overlay, since it sits above the router's
/// navigator; tooltips and ink need one.
class _LockOverlay extends StatefulWidget {
  const _LockOverlay();

  @override
  State<_LockOverlay> createState() => _LockOverlayState();
}

class _LockOverlayState extends State<_LockOverlay> {
  final _entry = OverlayEntry(builder: (_) => const LockScreen());

  @override
  void dispose() {
    _entry
      ..remove()
      ..dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Overlay(initialEntries: [_entry]);
}

/// Gives [_LockFailedScreen] a navigator of its own, since it sits above
/// the router's; its confirmations need one. Back closes a confirmation,
/// and otherwise leaves the app as before.
class _LockFailedNavigator extends StatefulWidget {
  const _LockFailedNavigator();

  @override
  State<_LockFailedNavigator> createState() => _LockFailedNavigatorState();
}

class _LockFailedNavigatorState extends State<_LockFailedNavigator>
    with WidgetsBindingObserver {
  final _navigator = GlobalKey<NavigatorState>();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Future<bool> didPopRoute() async =>
      await _navigator.currentState?.maybePop() ?? false;

  @override
  Widget build(BuildContext context) => Navigator(
    key: _navigator,
    onGenerateRoute: (_) => PageRouteBuilder<void>(
      pageBuilder: (_, _, _) => const _LockFailedScreen(),
    ),
  );
}

/// Pesa Clarity could not open its secure storage: Try again, and once that
/// has failed, Restore from backup or Start again, each asked first.
class _LockFailedScreen extends ConsumerStatefulWidget {
  const _LockFailedScreen();

  @override
  ConsumerState<_LockFailedScreen> createState() => _LockFailedScreenState();
}

class _LockFailedScreenState extends ConsumerState<_LockFailedScreen> {
  bool _busy = false;

  Future<void> _restore() async {
    final yes = await confirmDelete(
      context,
      title: 'Restore from a backup?',
      body:
          'The records on this phone cannot be opened, so they are erased '
          'and replaced by your backup. Pesa Clarity then closes: open it '
          'again, set it up, and Backup and restore opens. You need the '
          "backup's passphrase or recovery key, and for a vault backup, to "
          'sign in during setup.',
      action: 'Erase and restore',
    );
    if (yes) await _erase(ref.read(storageWayOutProvider).restoreFromBackup);
  }

  Future<void> _startAgain() async {
    final yes = await confirmDelete(
      context,
      title: 'Start again?',
      body:
          'Everything on this phone is erased: every space, record and '
          'setting. Pesa Clarity then closes and opens at setup. Your online '
          'backups and your sign-in stay as they are.',
      action: 'Erase everything',
    );
    if (yes) await _erase(ref.read(storageWayOutProvider).startAgain);
  }

  Future<void> _erase(Future<void> Function() wayOut) async {
    if (!mounted) return;
    setState(() => _busy = true);
    try {
      await wayOut();
    } on Object catch (error, stack) {
      debugPrint('The phone could not be erased: $error\n$stack');
      if (!mounted) return;
      setState(() => _busy = false);
      showNote(
        context,
        'Pesa Clarity could not erase everything. Remove the app and '
        'install it again; your online backups stay as they are.',
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final failedRetries = ref.watch(
      appLockControllerProvider.select((state) => state.failedRetries),
    );
    return Scaffold(
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) => SingleChildScrollView(
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: constraints.maxHeight),
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    ErrorView(
                      'Pesa Clarity could not open its secure storage.',
                      onRetry: () {
                        if (_busy) return;
                        ref.read(appLockControllerProvider.notifier).retry();
                      },
                    ),
                    if (failedRetries > 0)
                      _WaysOut(
                        onRestore: _busy ? null : _restore,
                        onStartAgain: _busy ? null : _startAgain,
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// What may have happened, and the two ways out, under Try again.
class _WaysOut extends StatelessWidget {
  const _WaysOut({required this.onRestore, required this.onStartAgain});

  final VoidCallback? onRestore;
  final VoidCallback? onStartAgain;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Semantics(
          liveRegion: true,
          child: Text(
            'It still did not open. If it keeps failing, the phone may have '
            'lost its key, and the records on this phone may not open again.',
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodyMedium!
                .copyWith(color: PesaColors.of(context).textMuted),
          ),
        ),
        const SizedBox(height: 12),
        TextButton(
          key: const Key('storage-restore'),
          onPressed: onRestore,
          child: const Text('Restore from backup', textAlign: TextAlign.center),
        ),
        TextButton(
          key: const Key('storage-start-again'),
          onPressed: onStartAgain,
          child: const Text('Start again', textAlign: TextAlign.center),
        ),
      ],
    ),
  );
}
