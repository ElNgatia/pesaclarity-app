import 'package:material_ui/material_ui.dart';

import '../../../domain/split/split_payment.dart';
import '../../../shared/widgets/amounts_hidden.dart';
import '../../../shared/widgets/app_sheet.dart';
import '../../../theme/pesa_colors.dart';

/// What the "Remember this split?" sheet says.
abstract final class RememberSplitText {
  static String title(String payee) => 'Split every $payee payment like this?';
  static const subtitle = "Next month's payment splits itself.";
  static const fixed = 'Fixed';
  static const rest = 'Rest';
  static const share = 'Share';
  static const theRest = 'the rest';
  static const askIfOff = 'Ask me if it looks off';
  static String askExample(String fixed) => 'e.g. the total is under $fixed';
  static const rememberIt = 'Remember it';
  static const justOnce = 'Just this once';
  static String sharePercent(int basisPoints) =>
      '${(basisPoints / 100).toStringAsFixed(basisPoints % 100 == 0 ? 0 : 1)}%';
}

/// Asks whether to split every payment to [payeeName] as [parts] split
/// [totalMinor]; [names] name the parts. Returns the rule to remember, or
/// null for "Just this once".
Future<SplitRule?> showRememberSplit(
  BuildContext context, {
  required String payeeName,
  required int totalMinor,
  required List<TransactionPart> parts,
  required List<String> names,
}) => showAppSheet<SplitRule>(
  context: context,
  builder: (context) => RememberSplitSheet(
    payeeName: payeeName,
    totalMinor: totalMinor,
    parts: parts,
    names: names,
  ),
);

class RememberSplitSheet extends StatefulWidget {
  const RememberSplitSheet({
    required this.payeeName,
    required this.totalMinor,
    required this.parts,
    required this.names,
    super.key,
  });

  final String payeeName;
  final int totalMinor;
  final List<TransactionPart> parts;
  final List<String> names;

  @override
  State<RememberSplitSheet> createState() => _RememberSplitSheetState();
}

class _RememberSplitSheetState extends State<RememberSplitSheet> {
  late final List<SplitRuleMode> _modes = [
    for (final p in SplitRule.suggestedFrom(widget.parts).parts) p.mode,
  ];
  var _askIfOff = true;

  SplitRule get _rule => SplitRule(
    askIfOff: _askIfOff,
    parts: [
      for (var i = 0; i < widget.parts.length; i++)
        SplitRulePart(
          mode: _modes[i],
          categoryId: widget.parts[i].categoryId,
          note: widget.parts[i].note,
          spaceId: widget.parts[i].spaceId,
          value: switch (_modes[i]) {
            SplitRuleMode.fixed => widget.parts[i].amountMinor,
            SplitRuleMode.share =>
              widget.totalMinor == 0
                  ? 0
                  : widget.parts[i].amountMinor * 10000 ~/ widget.totalMinor,
            SplitRuleMode.rest => 0,
          },
        ),
    ],
  );

  void _setMode(int i, SplitRuleMode mode) => setState(() {
    // One part takes the rest: choosing it for another moves it there.
    if (mode == SplitRuleMode.rest) {
      for (var j = 0; j < _modes.length; j++) {
        if (_modes[j] == SplitRuleMode.rest) _modes[j] = SplitRuleMode.fixed;
      }
    }
    _modes[i] = mode;
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodyMedium!.copyWith(
      color: PesaColors.of(context).textMuted,
    );
    final rule = _rule;
    return SheetBody(
      title: RememberSplitText.title(widget.payeeName),
      subtitle: RememberSplitText.subtitle,
      children: [
        for (var i = 0; i < widget.parts.length; i++) ...[
          Row(
            children: [
              Expanded(
                child: Text(
                  widget.names[i],
                  style: theme.textTheme.titleMedium,
                ),
              ),
              Flexible(
                child: Text(
                  switch (_modes[i]) {
                    SplitRuleMode.fixed => shownMoney(
                      context,
                      widget.parts[i].amountMinor,
                    ),
                    SplitRuleMode.rest => RememberSplitText.theRest,
                    SplitRuleMode.share => RememberSplitText.sharePercent(
                      rule.parts[i].value,
                    ),
                  },
                  textAlign: TextAlign.end,
                  style: muted,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          SegmentedButton<SplitRuleMode>(
            key: Key('remember-mode-$i'),
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(
                value: SplitRuleMode.fixed,
                label: Text(RememberSplitText.fixed),
              ),
              ButtonSegment(
                value: SplitRuleMode.rest,
                label: Text(RememberSplitText.rest),
              ),
              ButtonSegment(
                value: SplitRuleMode.share,
                label: Text(RememberSplitText.share),
              ),
            ],
            selected: {_modes[i]},
            onSelectionChanged: (s) => _setMode(i, s.single),
          ),
          const SizedBox(height: 16),
        ],
        SwitchListTile(
          key: const Key('remember-ask-if-off'),
          contentPadding: EdgeInsets.zero,
          title: const Text(RememberSplitText.askIfOff),
          subtitle: Text(
            RememberSplitText.askExample(shownMoney(context, rule.fixedMinor)),
          ),
          value: _askIfOff,
          onChanged: (v) => setState(() => _askIfOff = v),
        ),
        const SizedBox(height: 12),
        FilledButton(
          key: const Key('remember-it'),
          onPressed: () => Navigator.of(context).pop(rule),
          child: const Text(RememberSplitText.rememberIt),
        ),
        const SizedBox(height: 8),
        TextButton(
          key: const Key('remember-just-once'),
          onPressed: () => Navigator.of(context).pop(),
          child: const Text(RememberSplitText.justOnce),
        ),
      ],
    );
  }
}
