import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../domain/institution.dart';

export '../domain/institution.dart';

final institutionCatalogueProvider = Provider<List<Institution>>(
  (ref) => institutionCatalogue,
);
