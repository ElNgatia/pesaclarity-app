import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdf/pdf.dart';
import 'package:pesaclarity/src/core/export/pdf_palette.dart';
import 'package:pesaclarity/src/theme/brand_tokens.dart';
import 'package:pesaclarity/src/theme/pesa_colors.dart';

int _argb(PdfColor c) => c.toInt();
int _theme(Color c) => c.toARGB32();

void main() {
  test('the light PDF palette holds the light theme colours it was built '
      'from', () {
    final p = PdfPalette.light;
    final expected = <String, (int, int)>{
      'accent': (_argb(p.accent), _theme(BrandTokens.brand)),
      'onAccent': (_argb(p.onAccent), _theme(BrandTokens.onBrand)),
      'text': (_argb(p.text), _theme(BrandTokens.text)),
      'muted': (_argb(p.muted), _theme(PesaColors.light.textMuted)),
      'line': (_argb(p.line), _theme(PesaColors.lightHighContrast.border)),
      'headerFill': (_argb(p.headerFill!), _theme(PesaColors.light.selected)),
      'panel': (_argb(p.panel!), _theme(BrandTokens.background)),
      'bar': (_argb(p.bar), _theme(BrandTokens.text)),
      'barTrack': (_argb(p.barTrack!), _theme(PesaColors.light.selected)),
      'success': (_argb(p.success), _theme(PesaColors.light.successText)),
      'successFill': (
        _argb(p.successFill!),
        _theme(PesaColors.light.successSoft),
      ),
      'warning': (_argb(p.warning), _theme(PesaColors.light.warning)),
    };
    for (final MapEntry(:key, value: (got, want)) in expected.entries) {
      expect(got, want, reason: key);
    }
    expect(PdfPalette.formal.accent, p.text);
  });
}
