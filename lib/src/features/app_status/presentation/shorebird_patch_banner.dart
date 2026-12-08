import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shorebird_code_push/shorebird_code_push.dart';

import '../../../config/flavor.dart';
import '../domain/app_status.dart';
import 'app_notice_cards.dart';

/// Shorebird's updater; tests replace it. tool/prepare_foss.sh swaps this
/// file for tool/foss/shorebird_patch_banner.dart, so the foss build has no
/// Shorebird package at all.
final shorebirdUpdaterProvider = Provider<ShorebirdUpdater>(
  (ref) => ShorebirdUpdater(),
);

/// The Play patch prompt, in the same card as the other Home notices. Shown
/// only in play builds made with PESACLARITY_SHOREBIRD=true.
class ShorebirdPatchBanner extends ConsumerWidget {
  const ShorebirdPatchBanner({this.enabled = _built, super.key});

  static const _built = bool.fromEnvironment('PESACLARITY_SHOREBIRD');

  final bool enabled;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!enabled || ref.watch(appFlavorProvider) != AppFlavor.play) {
      return const SizedBox.shrink();
    }
    return _PatchNotice(ref.watch(shorebirdUpdaterProvider));
  }
}

enum _PatchState { hidden, available, downloading, retry, ready }

class _PatchNotice extends StatefulWidget {
  const _PatchNotice(this.updater);

  final ShorebirdUpdater updater;

  @override
  State<_PatchNotice> createState() => _PatchNoticeState();
}

class _PatchNoticeState extends State<_PatchNotice> {
  late final AppLifecycleListener _lifecycle;
  var _state = _PatchState.hidden;
  var _working = false;
  var _dismissed = false;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: () => unawaited(_check()));
    unawaited(_check());
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  void _show(_PatchState next) {
    if (mounted && next != _state) setState(() => _state = next);
  }

  Future<void> _check() async {
    final updater = widget.updater;
    if (_working || _dismissed || !updater.isAvailable) return;
    _working = true;
    try {
      final status = await updater.checkForUpdate();
      _show(switch (status) {
        UpdateStatus.outdated => _PatchState.available,
        UpdateStatus.restartRequired => _PatchState.ready,
        _ => _PatchState.hidden,
      });
    } catch (_) {
      // Offline, or no Shorebird release: keep what is shown.
    } finally {
      _working = false;
    }
  }

  Future<void> _download() async {
    if (_working) return;
    _working = true;
    _show(_PatchState.downloading);
    try {
      await widget.updater.update();
      _show(_PatchState.ready);
    } catch (_) {
      _show(_PatchState.retry);
    } finally {
      _working = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_dismissed || _state == _PatchState.hidden) {
      return const SizedBox.shrink();
    }
    final (title, body, button, action) = switch (_state) {
      _PatchState.downloading => (
        'Downloading update',
        'You can keep using Pesa Clarity while it downloads.',
        '',
        null,
      ),
      _PatchState.retry => (
        'Couldn’t download the update',
        'Check your connection and try again.',
        'Try again',
        () => unawaited(_download()),
      ),
      _PatchState.ready => (
        'Update ready',
        'Close and reopen Pesa Clarity to apply it.',
        '',
        null,
      ),
      _ => (
        'A Pesa Clarity update is available',
        'Download it now; it applies the next time you open the app.',
        'Download',
        () => unawaited(_download()),
      ),
    };
    return AppNoticeCard(
      AppNotice(
        id: 'shorebird-patch',
        kind: AppNoticeKind.update,
        title: title,
        body: body,
      ),
      onUpdate: action,
      updateLabel: button,
      onClose: () => setState(() => _dismissed = true),
    );
  }
}
