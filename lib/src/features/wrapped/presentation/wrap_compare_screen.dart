import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/share/share_codec.dart';
import '../../../domain/wrapped/year_compare.dart';
import '../../../domain/wrapped/year_review.dart';
import '../../../theme/layout.dart';
import '../../../theme/pesa_colors.dart';
import '../../sharing/presentation/share_scanner.dart';
import '../../sharing/presentation/share_screens.dart' show ShareQrCode;

/// Why a scanned [text] is not a friend's year, or null when it is.
String? yearCodeProblem(String? text) => YearCompareCard.decode(text) == null
    ? "That code isn't a Pesa Clarity year."
    : null;

/// Reads a friend's year code with the camera; null if the person backs
/// out. Tests swap it.
final wrapCompareScanProvider =
    Provider<Future<String?> Function(BuildContext context)>(
      (ref) =>
          (context) => Navigator.of(context).push<String>(
            MaterialPageRoute(
              builder: (_) => const ShareScanScreen(
                expect: ShareCodeKind.invite,
                title: 'Scan their year',
                problemOf: yearCodeProblem,
              ),
            ),
          ),
    );

/// Compare with a friend: each phone shows its QR code, holding only the
/// money type and a few percents, and scans the other's. Then "The X meets
/// The Y" and what the two years have in common.
class WrapCompareScreen extends ConsumerStatefulWidget {
  const WrapCompareScreen({super.key, required this.review, this.theirs});

  final YearReview review;

  /// A friend's card already read, for screenshots.
  final YearCompareCard? theirs;

  @override
  ConsumerState<WrapCompareScreen> createState() => _WrapCompareScreenState();
}

class _WrapCompareScreenState extends ConsumerState<WrapCompareScreen> {
  late final _mine = YearCompareCard.of(widget.review.now);
  late YearCompareCard? _theirs = widget.theirs;
  String? _problem;

  Future<void> _scan() async {
    final text = await ref.read(wrapCompareScanProvider)(context);
    if (text == null || !mounted) return;
    final card = YearCompareCard.decode(text);
    setState(() {
      _theirs = card ?? _theirs;
      _problem = card == null ? yearCodeProblem(text) : null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = PesaColors.of(context).textMuted;
    final theirs = _theirs;
    return Scaffold(
      appBar: AppBar(title: const Text('Compare with a friend')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(
          Layout.gutter,
          8,
          Layout.gutter,
          Layout.screenBottom,
        ),
        children: [
          if (theirs != null) ...[
            Card(
              margin: EdgeInsets.zero,
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Semantics(
                      header: true,
                      child: Text(
                        '${_mine.type.label} meets ${theirs.type.label}',
                        key: const Key('compare-title'),
                        style: theme.textTheme.titleLarge,
                      ),
                    ),
                    const SizedBox(height: 8),
                    for (final line in compareLines(_mine, theirs))
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Text(line, style: theme.textTheme.bodyLarge),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 24),
          ],
          Text(
            'Show this to your friend, then scan theirs. It holds your money '
            'type and a few percents: no amounts, no names.',
            style: theme.textTheme.bodyMedium!.copyWith(color: muted),
          ),
          const SizedBox(height: 16),
          ShareQrCode(_mine.encode(), size: 200),
          const SizedBox(height: 16),
          if (_problem != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Text(
                _problem!,
                key: const Key('compare-problem'),
                style: theme.textTheme.bodyMedium,
              ),
            ),
          FilledButton.icon(
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(Layout.minTouch),
            ),
            onPressed: _scan,
            icon: const Icon(Icons.qr_code_scanner),
            label: Text(theirs == null ? 'Scan their code' : 'Scan another'),
          ),
        ],
      ),
    );
  }
}
