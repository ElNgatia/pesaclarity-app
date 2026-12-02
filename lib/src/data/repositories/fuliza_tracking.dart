import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/ledger/fuliza_tracking.dart';
import '../database/app_database.dart';
import '../database/database_providers.dart';
import 'app_settings_repository.dart';
import 'transactions_repository.dart';

export '../../domain/ledger/fuliza_tracking.dart';

/// Where the space that reads M-Pesa keeps whether to track Fuliza, as it
/// keeps "Which line was this?".
const trackFulizaKey = 'mpesa.trackFuliza';

/// The seeded category Fuliza repayments are filed under.
const fulizaRepaymentCategoryKey = 'fuliza_repayment';

/// A Fuliza draw or repayment.
bool isFulizaKind(TransactionKind? kind) =>
    kind == TransactionKind.fulizaDraw ||
    kind == TransactionKind.fulizaRepayment;

/// Whether [db] holds a Fuliza message: a draw or a repayment, read from a
/// message or a statement, or typed in.
Future<bool> fulizaSeenIn(AppDatabase db) async =>
    (await _fulizaQuery(db).get()).isNotEmpty;

Selectable<QueryRow> _fulizaQuery(AppDatabase db) => db.customSelect(
  'SELECT 1 FROM transactions WHERE kind IN (?, ?) LIMIT 1',
  variables: [
    Variable<String>(TransactionKind.fulizaDraw.name),
    Variable<String>(TransactionKind.fulizaRepayment.name),
  ],
  readsFrom: {db.transactions},
);

/// The "Track Fuliza" switch as saved in [settings]: on unless switched off.
Future<bool> fulizaTrackedIn(AppSettingsRepository settings) async =>
    (await settings.readJson(trackFulizaKey))?['track'] != false;

/// [db]'s space's Fuliza tracking, for a space that need not be open, such
/// as one Firefly III is sent from.
Future<FulizaTracking> readFulizaTracking(AppDatabase db) async =>
    FulizaTracking(
      seen: await fulizaSeenIn(db),
      tracked: await fulizaTrackedIn(DriftAppSettingsRepository(db)),
    );

/// The open space's "Track Fuliza" switch, on unless switched off.
///
/// It depends on nothing that changes with the ledger, so the journal's
/// readers (`readJournal`) can follow it without rebuilding on every
/// change; they look for a Fuliza message themselves each time they read.
class FulizaTrackedController extends AsyncNotifier<bool> {
  @override
  Future<bool> build() =>
      fulizaTrackedIn(ref.watch(appSettingsRepositoryProvider));

  /// Off hides Fuliza; on shows it again, with everything kept in the
  /// meantime.
  Future<void> setTracked(bool track) async {
    await ref.read(appSettingsRepositoryProvider).writeJson(trackFulizaKey, {
      'track': track,
    });
    state = AsyncData(track);
  }
}

final fulizaTrackedProvider =
    AsyncNotifierProvider<FulizaTrackedController, bool>(
      FulizaTrackedController.new,
    );

/// Whether the open space shows Fuliza, from its records and the switch
/// ([fulizaTrackedProvider]): for screens, which follow the ledger.
final fulizaTrackingProvider = FutureProvider<FulizaTracking>((ref) async {
  ref.watch(ledgerChangesProvider);
  final tracked = ref.watch(fulizaTrackedProvider.future);
  return FulizaTracking(
    seen: await fulizaSeenIn(ref.watch(appDatabaseProvider)),
    tracked: await tracked,
  );
});
