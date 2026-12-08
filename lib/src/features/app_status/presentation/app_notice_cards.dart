import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shorebird_updater/services/shorebird_service.dart';
import 'package:shorebird_updater/shorebird_updater.dart';

import '../../../config/flavor.dart';
import '../../../theme/layout.dart';
import '../../../theme/pesa_colors.dart';
import '../application/app_status_providers.dart';
import '../application/update_links.dart';
import '../domain/app_status.dart';

/// Home's cards under the lead card: "Pesa Clarity 0.4.0 is ready" with an
/// Update button, and news from the team, such as a bank changing its
/// messages. Each can be closed; an update comes back when a newer one is
/// out. Feed notices appear after the response has been verified.
class AppNoticeCards extends ConsumerWidget {
  const AppNoticeCards({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final view = ref.watch(appStatusProvider).value;
    if (view?.blocking != null) return const SizedBox.shrink();
    final cards = view?.cards ?? const <AppNotice>[];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const _ShorebirdUpdateBanner(),
        for (final notice in cards)
          AppNoticeCard(
            notice,
            onUpdate: notice.kind == AppNoticeKind.update
                ? () => openUpdate(ref)
                : null,
            onClose: () => ref.read(appStatusProvider.notifier).dismiss(notice),
          ),
      ],
    );
  }
}

/// One notice: its title and text, a close button, and Update for an
/// update.
class AppNoticeCard extends StatelessWidget {
  const AppNoticeCard(
    this.notice, {
    required this.onClose,
    this.onUpdate,
    this.updateLabel = 'Update',
    super.key,
  });

  final AppNotice notice;
  final VoidCallback onClose;

  /// Null hides the Update button, as for news.
  final VoidCallback? onUpdate;
  final String updateLabel;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = PesaColors.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: Layout.cardGap),
      child: Card(
        key: Key('app-notice-${notice.id}'),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            Layout.cardPadding + 4,
            Layout.cardPadding,
            4,
            Layout.cardPadding,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            notice.title,
                            style: theme.textTheme.bodyLarge!.copyWith(
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            notice.body,
                            style: theme.textTheme.bodyMedium!.copyWith(
                              color: colors.textMuted,
                              height: 1.4,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Close',
                    onPressed: onClose,
                    visualDensity: VisualDensity.compact,
                    icon: Icon(Icons.close, size: 20, color: colors.textMuted),
                  ),
                ],
              ),
              if (onUpdate != null) ...[
                const SizedBox(height: 10),
                FilledButton(
                  onPressed: onUpdate,
                  style: FilledButton.styleFrom(
                    // Neutral, so red stays for the lead card.
                    backgroundColor: colors.selected,
                    foregroundColor: theme.colorScheme.onSurface,
                    minimumSize: const Size(0, 44),
                    padding: const EdgeInsets.symmetric(horizontal: 18),
                  ),
                  child: Text(updateLabel),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// The Play patch prompt uses the same card as the other Home notices.
class _ShorebirdUpdateBanner extends ConsumerWidget {
  const _ShorebirdUpdateBanner();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    const enabled = bool.fromEnvironment('PESACLARITY_SHOREBIRD');
    if (!enabled || ref.watch(appFlavorProvider) != AppFlavor.play) {
      return const SizedBox.shrink();
    }
    return const _PatchNotice();
  }
}

enum _PatchState { hidden, available, downloading, retry, ready }

class _PatchNotice extends StatefulWidget {
  const _PatchNotice();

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
    _lifecycle = AppLifecycleListener(onResume: () => unawaited(_refresh()));
    unawaited(_refresh());
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  Future<void> _refresh({bool download = false}) async {
    if (_working || _dismissed) return;
    _working = true;
    if (download) setState(() => _state = _PatchState.downloading);
    var next = _PatchState.hidden;
    try {
      final service = ShorebirdService.instance;
      if (download) {
        try {
          await service.downloadUpdate();
        } catch (_) {
          // The background updater may have staged the same patch already.
        }
        final current = await service.currentPatchNumber();
        final staged = await service.nextPatchNumber();
        next = current != staged ? _PatchState.ready : _PatchState.retry;
      } else {
        final info = await service.getUpdateInfo();
        next = switch (info) {
          _ when info.currentPatchNumber != info.nextPatchNumber =>
            _PatchState.ready,
          _ when info.isAvailable => _PatchState.available,
          _ => _PatchState.hidden,
        };
      }
    } catch (_) {
      // A patch check can fail offline or on an ordinary Flutter build.
      next = download ? _PatchState.retry : _state;
    } finally {
      _working = false;
      if (mounted && next != _state) setState(() => _state = next);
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
        () => unawaited(_refresh(download: true)),
      ),
      _PatchState.ready => (
        'Update ready',
        'Save your work, then close and reopen Pesa Clarity to apply it.',
        'Close app',
        () => unawaited(ShorebirdUpdater.restartApp()),
      ),
      _ => (
        'A Pesa Clarity update is available',
        'Download the update and apply it the next time you open the app.',
        'Download',
        () => unawaited(_refresh(download: true)),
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
