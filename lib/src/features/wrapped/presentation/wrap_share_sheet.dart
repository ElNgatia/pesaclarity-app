import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../domain/wrapped/year_review.dart';
import '../../../shared/widgets/app_sheet.dart';
import '../../../theme/layout.dart';
import '../../../theme/pesa_colors.dart';
import '../application/wrapped_providers.dart';
import 'wrap_compare_screen.dart';
import 'wrapped_cards.dart';

/// The sizes a share card comes in, in pixels.
enum ShareSize {
  status('Status', '9:16', 1080, 1920),
  post('Post', '1:1', 1080, 1080),
  wide('Wide', '16:9', 1920, 1080);

  const ShareSize(this.label, this.ratioText, this.width, this.height);

  final String label;
  final String ratioText;
  final int width;
  final int height;

  double get aspectRatio => width / height;
}

/// Opens the sheet that shares [review]'s card.
Future<void> showWrapShareSheet(BuildContext context, YearReview review) =>
    showAppSheet<void>(
      context: context,
      builder: (_) => WrapShareSheet(review: review),
    );

/// Share my year: the card's size, whether amounts and names are hidden
/// (they are, until the person says otherwise), comparing with a friend,
/// and the button that shares the card as a picture of that size.
class WrapShareSheet extends ConsumerStatefulWidget {
  const WrapShareSheet({super.key, required this.review});

  final YearReview review;

  @override
  ConsumerState<WrapShareSheet> createState() => _WrapShareSheetState();
}

class _WrapShareSheetState extends ConsumerState<WrapShareSheet> {
  final _cardKey = GlobalKey();
  var _size = ShareSize.status;
  var _hidden = true;
  var _sharing = false;

  Future<void> _share() async {
    final boundary =
        _cardKey.currentContext?.findRenderObject() as RenderRepaintBoundary?;
    if (boundary == null) return;
    setState(() => _sharing = true);
    try {
      final image = await boundary.toImage(
        pixelRatio: _size.width / boundary.size.width,
      );
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      if (data == null) return;
      await ref.read(shareYearCardProvider)(
        data.buffer.asUint8List(),
        widget.review.year,
      );
    } finally {
      if (mounted) setState(() => _sharing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final r = widget.review;
    final muted = PesaColors.of(context).textMuted;
    final type = r.now.moneyType.type;
    final colours = wrapPalette[wrapColourOf(type)];
    return SheetBody(
      title: 'Share my ${r.year}',
      children: [
        Row(
          children: [
            for (final s in ShareSize.values)
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: _SizeChoice(
                    size: s,
                    selected: s == _size,
                    onTap: () => setState(() => _size = s),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 16),
        Semantics(
          label:
              'Preview, ${_size.label} ${_size.ratioText}. '
              '${_hidden ? 'Amounts and names are hidden.' : 'Amounts and names are shown.'}',
          image: true,
          excludeSemantics: true,
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 300),
              child: AspectRatio(
                aspectRatio: _size.aspectRatio,
                child: RepaintBoundary(
                  key: _cardKey,
                  child: DecoratedBox(
                    key: const Key('share-picture'),
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [colours.$1, colours.$2],
                      ),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: FittedBox(
                        child: SizedBox(
                          width: 300,
                          child: MediaQuery.withNoTextScaling(
                            child: ShareCardBox(review: r, hidden: _hidden),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 8),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          value: _hidden,
          onChanged: (v) => setState(() => _hidden = v),
          title: const Text('Hide amounts and names'),
          subtitle: Text(
            'A supermarket instead of its name, dots for amounts',
            style: TextStyle(color: muted),
          ),
        ),
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Compare with a friend'),
          subtitle: Text(
            'Swap money types by QR code. No amounts.',
            style: TextStyle(color: muted),
          ),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => WrapCompareScreen(review: r),
            ),
          ),
        ),
        const SizedBox(height: 12),
        FilledButton(
          style: FilledButton.styleFrom(
            minimumSize: const Size.fromHeight(Layout.minTouch),
          ),
          onPressed: _sharing ? null : _share,
          child: const Text('Share'),
        ),
      ],
    );
  }
}

class _SizeChoice extends StatelessWidget {
  const _SizeChoice({
    required this.size,
    required this.selected,
    required this.onTap,
  });

  final ShareSize size;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Semantics(
      button: true,
      selected: selected,
      label: '${size.label}, ${size.ratioText}',
      excludeSemantics: true,
      child: Material(
        color: selected ? scheme.primaryContainer : scheme.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(
            color: selected ? scheme.primary : scheme.outline,
            width: selected ? 2 : 1,
          ),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 64),
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Column(
                  children: [
                    Text(
                      size.label,
                      style: theme.textTheme.titleSmall!.copyWith(
                        color: selected
                            ? scheme.onPrimaryContainer
                            : scheme.onSurface,
                      ),
                    ),
                    Text(
                      size.ratioText,
                      style: theme.textTheme.bodySmall!.copyWith(
                        color: selected
                            ? scheme.onPrimaryContainer
                            : scheme.onSurface,
                      ),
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
