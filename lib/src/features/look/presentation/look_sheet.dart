import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../domain/look/accent.dart';
import '../../../domain/look/look_settings.dart';
import '../../../shared/adaptive/adaptive.dart';
import '../../../shared/widgets/app_sheet.dart';
import '../../../shared/widgets/choice_menu.dart';
import '../../../theme/pesa_colors.dart';
import '../application/look_providers.dart';
import 'colour_page.dart';

/// The Look sheet: theme, accent colour and text fields.
void showLookSheet(BuildContext context) {
  showAppSheet<void>(
    context: context,
    builder: (context) => Consumer(
      builder: (context, ref, _) {
        final look = ref.watch(currentLookProvider);
        final theme = Theme.of(context);
        final muted = PesaColors.of(context).textMuted;
        Future<void> save(LookSettings next) =>
            ref.read(lookSettingsProvider.notifier).save(next);
        return SheetBody(
          title: 'Look',
          children: [
            ChoiceTile<ThemeChoice>(
              contentPadding: EdgeInsets.zero,
              title: const Text('Theme'),
              subtitle: const Text('System follows your phone.'),
              trailing: ChoiceMenu<ThemeChoice>(
                key: const Key('look-theme'),
                name: 'Theme',
                options: [for (final t in ThemeChoice.values) (t, t.label)],
                value: look.theme,
                itemKey: (t) => Key('look-theme-${t.name}'),
                onChanged: (t) => save(look.copyWith(theme: t)),
              ),
            ),
            const SizedBox(height: 16),
            Text(
              'Colour',
              style: theme.textTheme.bodyMedium!.copyWith(color: muted),
            ),
            const SizedBox(height: 8),
            AccentPresetRow(
              selected: look.accent,
              onChanged: (rgb) => save(look.copyWith(accent: rgb)),
            ),
            ListTile(
              key: const Key('look-accent-more'),
              contentPadding: EdgeInsets.zero,
              title: const Text('More colours'),
              subtitle: Text(
                AccentPreset.of(look.accent) == null
                    ? look.accentLabel
                    : 'Any colour, or a colour code',
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => const ColourPage()),
              ),
            ),
            Text(
              'For the main button, chosen options and links. '
              'Problems always show in red.',
              style: theme.textTheme.bodySmall!.copyWith(color: muted),
            ),
            const SizedBox(height: 16),
            Text(
              'Text fields',
              style: theme.textTheme.bodyMedium!.copyWith(color: muted),
            ),
            const SizedBox(height: 8),
            AdaptiveSegmented<FieldStyle>(
              key: const Key('look-fields'),
              name: 'Text fields',
              segments: [for (final f in FieldStyle.values) (f, f.label)],
              segmentKey: (f) => Key('look-fields-${f.name}'),
              selected: look.fields,
              onChanged: (f) => save(look.copyWith(fields: f)),
            ),
            const SizedBox(height: 8),
            Text(
              'How boxes you type in look.',
              style: theme.textTheme.bodySmall!.copyWith(color: muted),
            ),
          ],
        );
      },
    ),
  );
}

/// The colour [AccentPreset] draws in this theme: its safe shade for text
/// in dark, its fill in light.
Color accentSwatch(BuildContext context, int rgb) {
  final shades = AccentShades.of(rgb);
  final dark = Theme.of(context).brightness == Brightness.dark;
  return Color(0xFF000000 | (dark ? shades.darkText : shades.light));
}

/// The five ready colours, each a round swatch with its name under it when
/// [showLabels]; the chosen one is ringed and ticked.
class AccentPresetRow extends StatelessWidget {
  const AccentPresetRow({
    super.key,
    required this.selected,
    required this.onChanged,
    this.showLabels = true,
  });

  final int selected;
  final ValueChanged<int> onChanged;
  final bool showLabels;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        for (final preset in AccentPreset.values)
          _Swatch(
            key: Key('look-accent-${preset.name}'),
            label: preset.label,
            color: accentSwatch(context, preset.rgb),
            chosen: preset.rgb == selected,
            showLabel: showLabels,
            ring: theme.colorScheme.onSurface,
            onTap: () => onChanged(preset.rgb),
          ),
      ],
    );
  }
}

class _Swatch extends StatelessWidget {
  const _Swatch({
    super.key,
    required this.label,
    required this.color,
    required this.chosen,
    required this.showLabel,
    required this.ring,
    required this.onTap,
  });

  final String label;
  final Color color;
  final bool chosen;
  final bool showLabel;
  final Color ring;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme.bodyMedium!;
    return Semantics(
      button: true,
      selected: chosen,
      label: label,
      excludeSemantics: true,
      child: InkResponse(
        onTap: onTap,
        radius: 32,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 52,
                height: 52,
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: chosen ? ring : Colors.transparent,
                    width: 2.5,
                  ),
                ),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: color,
                    shape: BoxShape.circle,
                  ),
                  child: chosen
                      ? Icon(
                          Icons.check,
                          size: 22,
                          color: color.computeLuminance() > 0.4
                              ? Colors.black
                              : Colors.white,
                        )
                      : null,
                ),
              ),
              if (showLabel) ...[
                const SizedBox(height: 4),
                Text(
                  label,
                  style: chosen
                      ? text.copyWith(fontWeight: FontWeight.w600)
                      : text.copyWith(color: PesaColors.of(context).textMuted),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
