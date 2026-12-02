import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/pdf_text_extractor.dart';

/// Whether this build can import statement PDFs: the F-Droid build has no
/// PDF engine.
final canImportStatementsProvider = Provider<bool>(
  (ref) => ref.watch(statementImportAvailableProvider),
);
