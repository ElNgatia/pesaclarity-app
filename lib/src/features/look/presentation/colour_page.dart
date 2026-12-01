import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../domain/look/accent.dart';
import '../../../theme/app_theme.dart';
import '../../../theme/pesa_colors.dart';
import '../application/look_providers.dart';
import 'look_sheet.dart';

/// Any accent colour: the presets, a square for strength and shade, a hue
/// slider and a colour code, with a preview drawn in the shade the app will
/// use and a line saying how that shade was made.
class ColourPage extends ConsumerStatefulWidget {
  const ColourPage({super.key});

  @override
  ConsumerState<ColourPage> createState() => _ColourPageState();
}

class _ColourPageState extends ConsumerState<ColourPage> {
  late Hsv _hsv;
  late int _pick;
  final _code = TextEditingController();
  final _codeFocus = FocusNode();
  String? _codeError;

  @override
  void initState() {
    super.initState();
    _pick = ref.read(currentLookProvider).accent;
    _hsv = rgbToHsv(_pick);
    _code.text = Accent.toHex(_pick);
    // The saved look may still be on its way from the database; follow it
    // until the person starts choosing.
    ref.listenManual(currentLookProvider, (_, next) {
      if (!_touched && next.accent != _pick) {
        _show(rgb: next.accent, touch: false);
      }
    });
  }

  /// Whether the person has changed anything on the page yet.
  var _touched = false;

  @override
  void dispose() {
    _code.dispose();
    _codeFocus.dispose();
    super.dispose();
  }

  /// Shows [hsv] (or [rgb]) now; with [save], keeps it too.
  void _show({Hsv? hsv, int? rgb, bool save = false, bool touch = true}) {
    _touched = _touched || touch;
    setState(() {
      if (hsv != null) {
        _hsv = hsv;
        _pick = hsvToRgb(hsv);
      } else if (rgb != null) {
        _pick = rgb;
        // Keep the hue where a grey or black has none to give.
        final next = rgbToHsv(rgb);
        _hsv = next.s == 0 || next.v == 0
            ? (h: _hsv.h, s: next.s, v: next.v)
            : next;
      }
      if (!_codeFocus.hasFocus) {
        _code.text = Accent.toHex(_pick);
        _codeError = null;
      }
    });
    if (save) _save();
  }

  Future<void> _save() {
    final look = ref.read(currentLookProvider);
    if (look.accent == _pick) return Future.value();
    return ref
        .read(lookSettingsProvider.notifier)
        .save(look.copyWith(accent: _pick));
  }

  void _typed(String text) {
    final rgb = Accent.parseHex(text);
    if (rgb == null) {
      setState(
        () => _codeError = text.replaceAll('#', '').length < 6
            ? null
            : 'Use six characters, 0 to 9 and A to F',
      );
      return;
    }
    setState(() => _codeError = null);
    _show(rgb: rgb, save: true);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = PesaColors.of(context).textMuted;
    final dark = theme.brightness == Brightness.dark;
    final note = AccentAdvice.nearNote(_pick);
    final small = theme.textTheme.bodyMedium!.copyWith(color: muted);
    return Scaffold(
      appBar: AppBar(title: const Text('Colour')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
        children: [
          AccentPresetRow(
            selected: _pick,
            showLabels: false,
            onChanged: (rgb) => _show(rgb: rgb, save: true),
          ),
          const SizedBox(height: 16),
          _ShadeSquare(
            hsv: _hsv,
            onChanged: (hsv) => _show(hsv: hsv),
            onDone: _save,
          ),
          const SizedBox(height: 24),
          Text('Hue', style: small),
          const SizedBox(height: 4),
          _HueSlider(
            hue: _hsv.h,
            onChanged: (h) => _show(hsv: (h: h, s: _hsv.s, v: _hsv.v)),
            onDone: _save,
          ),
          const SizedBox(height: 16),
          TextField(
            key: const Key('colour-code'),
            controller: _code,
            focusNode: _codeFocus,
            decoration: InputDecoration(
              labelText: 'Colour code',
              errorText: _codeError,
            ),
            textCapitalization: TextCapitalization.characters,
            autocorrect: false,
            enableSuggestions: false,
            inputFormatters: [
              FilteringTextInputFormatter.allow(RegExp('[#0-9a-fA-F]')),
              LengthLimitingTextInputFormatter(7),
            ],
            onChanged: _typed,
            onSubmitted: (_) => _show(rgb: _pick),
          ),
          const SizedBox(height: 20),
          _Preview(pick: _pick),
          const SizedBox(height: 12),
          Text(
            AccentAdvice.shadeLine(_pick, dark: dark),
            key: const Key('colour-shade-line'),
            style: small,
          ),
          if (note != null) ...[
            const SizedBox(height: 8),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.info_outline, size: 20, color: muted),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    note,
                    key: const Key('colour-near-note'),
                    style: small,
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// The preview card, drawn in [pick]'s theme for the current brightness:
/// a selected option, a link and the main button.
class _Preview extends StatelessWidget {
  const _Preview({required this.pick});

  final int pick;

  @override
  Widget build(BuildContext context) {
    final current = Theme.of(context);
    final themes = AppTheme.forAccent(pick);
    final contrast = MediaQuery.highContrastOf(context);
    final base = current.brightness == Brightness.dark
        ? (contrast ? themes.darkHighContrast : themes.dark)
        : (contrast ? themes.lightHighContrast : themes.light);
    // Keep the page's text sizes and field style; take only the colours.
    final theme = current.copyWith(
      colorScheme: base.colorScheme,
      extensions: base.extensions.values,
      segmentedButtonTheme: base.segmentedButtonTheme,
    );
    final link = theme.extension<PesaColors>()!.link;
    return Theme(
      data: theme,
      child: Card(
        key: const Key('colour-preview'),
        child: Padding(
          padding: const EdgeInsets.all(20),
          // The preview only shows how the colours look, so it takes no taps.
          child: IgnorePointer(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('Preview', style: theme.textTheme.titleMedium),
                const SizedBox(height: 16),
                ExcludeFocus(
                  child: SegmentedButton<int>(
                    segments: const [
                      ButtonSegment(value: 0, label: Text('Week')),
                      ButtonSegment(value: 1, label: Text('Month')),
                    ],
                    selected: const {1},
                    onSelectionChanged: (_) {},
                  ),
                ),
                const SizedBox(height: 12),
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: TextButton(
                    style: TextButton.styleFrom(foregroundColor: link),
                    onPressed: () {},
                    child: const Text('See all spending'),
                  ),
                ),
                const SizedBox(height: 8),
                FilledButton(onPressed: () {}, child: const Text('Save goal')),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Strength across, shade down, for one hue.
class _ShadeSquare extends StatelessWidget {
  const _ShadeSquare({
    required this.hsv,
    required this.onChanged,
    required this.onDone,
  });

  final Hsv hsv;
  final ValueChanged<Hsv> onChanged;
  final VoidCallback onDone;

  static const _step = 0.05;

  @override
  Widget build(BuildContext context) {
    final hue = Color(0xFF000000 | hsvToRgb((h: hsv.h, s: 1, v: 1)));
    void at(Offset p, Size size) => onChanged((
      h: hsv.h,
      s: (p.dx / size.width).clamp(0.0, 1.0),
      v: 1 - (p.dy / size.height).clamp(0.0, 1.0),
    ));
    void nudge(double ds, double dv) {
      onChanged((
        h: hsv.h,
        s: (hsv.s + ds).clamp(0.0, 1.0),
        v: (hsv.v + dv).clamp(0.0, 1.0),
      ));
      onDone();
    }

    return Semantics(
      label: 'Strength and shade',
      value: Accent.toHex(hsvToRgb(hsv)),
      increasedValue: 'Lighter',
      decreasedValue: 'Darker',
      onIncrease: () => nudge(0, _step),
      onDecrease: () => nudge(0, -_step),
      child: AspectRatio(
        aspectRatio: 2.15,
        child: LayoutBuilder(
          builder: (context, box) {
            final size = box.biggest;
            return GestureDetector(
              key: const Key('colour-square'),
              behavior: HitTestBehavior.opaque,
              onTapDown: (d) => at(d.localPosition, size),
              onTapUp: (_) => onDone(),
              onPanStart: (d) => at(d.localPosition, size),
              onPanUpdate: (d) => at(d.localPosition, size),
              onPanEnd: (_) => onDone(),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(16),
                child: Stack(
                  children: [
                    Positioned.fill(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(colors: [Colors.white, hue]),
                        ),
                      ),
                    ),
                    const Positioned.fill(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [Color(0x00000000), Color(0xFF000000)],
                          ),
                        ),
                      ),
                    ),
                    Positioned(
                      left: hsv.s * size.width - 14,
                      top: (1 - hsv.v) * size.height - 14,
                      child: _Thumb(color: Color(0xFF000000 | hsvToRgb(hsv))),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

/// The hue, round the colour wheel from red back to red.
class _HueSlider extends StatelessWidget {
  const _HueSlider({
    required this.hue,
    required this.onChanged,
    required this.onDone,
  });

  final double hue;
  final ValueChanged<double> onChanged;
  final VoidCallback onDone;

  static const _rainbow = [
    Color(0xFFFF0000),
    Color(0xFFFFFF00),
    Color(0xFF00FF00),
    Color(0xFF00FFFF),
    Color(0xFF0000FF),
    Color(0xFFFF00FF),
    Color(0xFFFF0000),
  ];

  @override
  Widget build(BuildContext context) {
    void nudge(double by) {
      onChanged((hue + by) % 360);
      onDone();
    }

    return Semantics(
      label: 'Hue',
      value: '${hue.round()} degrees',
      increasedValue: '${((hue + 10) % 360).round()} degrees',
      decreasedValue: '${((hue - 10) % 360).round()} degrees',
      onIncrease: () => nudge(10),
      onDecrease: () => nudge(-10),
      child: SizedBox(
        height: 48,
        child: LayoutBuilder(
          builder: (context, box) {
            const inset = 16.0;
            final width = box.maxWidth - 2 * inset;
            void at(Offset p) =>
                onChanged(((p.dx - inset) / width).clamp(0.0, 0.9999) * 360);
            return GestureDetector(
              key: const Key('colour-hue'),
              behavior: HitTestBehavior.opaque,
              onTapDown: (d) => at(d.localPosition),
              onTapUp: (_) => onDone(),
              onHorizontalDragStart: (d) => at(d.localPosition),
              onHorizontalDragUpdate: (d) => at(d.localPosition),
              onHorizontalDragEnd: (_) => onDone(),
              child: Stack(
                alignment: Alignment.centerLeft,
                children: [
                  Positioned(
                    left: inset,
                    right: inset,
                    child: Container(
                      height: 14,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(7),
                        gradient: const LinearGradient(colors: _rainbow),
                      ),
                    ),
                  ),
                  Positioned(
                    left: inset + hue / 360 * width - 14,
                    child: _Thumb(
                      color: Color(0xFF000000 | hsvToRgb((h: hue, s: 1, v: 1))),
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

class _Thumb extends StatelessWidget {
  const _Thumb({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) => Container(
    width: 28,
    height: 28,
    decoration: BoxDecoration(
      color: color,
      shape: BoxShape.circle,
      border: Border.all(color: Colors.white, width: 3),
      boxShadow: const [BoxShadow(color: Color(0x40000000), blurRadius: 3)],
    ),
  );
}
