import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/time/clock.dart';
import '../../../data/repositories/stock_repository.dart';
import '../../../data/repositories/transactions_repository.dart';
import '../../../domain/enums.dart';
import '../../../domain/stock/measure.dart';
import '../../../domain/stock/stock.dart';
import '../../../domain/time/calendar.dart';

/// Days of sales that set an item's usual pace.
const paceDays = 14;

/// What the open business sells, following every change.
final itemsProvider = FutureProvider<List<Item>>((ref) {
  ref.watch(ledgerChangesProvider);
  return ref.watch(stockRepositoryProvider).items();
});

/// One item's stock history, newest first.
final itemMovesProvider = FutureProvider.family<List<StockMove>, int>((
  ref,
  itemId,
) {
  ref.watch(ledgerChangesProvider);
  return ref.watch(stockRepositoryProvider).moves(itemId);
});

/// How much of an item sold in the last [paceDays], a day.
final itemPaceProvider = FutureProvider.family<double, int>((
  ref,
  itemId,
) async {
  ref.watch(ledgerChangesProvider);
  final today = CalendarDate.local(ref.watch(clockProvider)());
  final sold = await ref
      .watch(stockRepositoryProvider)
      .soldSince(itemId, today.addDays(-paceDays + 1).startInstant);
  return sold / paceDays;
});

/// Every other way each item sells or is bought, by item, smallest first.
final measuresProvider = FutureProvider<Map<int, List<Measure>>>((ref) {
  ref.watch(ledgerChangesProvider);
  return ref.watch(stockRepositoryProvider).measures();
});

/// What the person does with items and their stock. Each is the
/// repository's own step (see [StockRepository]); the screens ask for it
/// here.
class StockActions {
  StockActions(this._ref);

  final Ref _ref;

  StockRepository get _repo => _ref.read(stockRepositoryProvider);

  /// Adds an item; its id.
  Future<int> add({
    required ItemKind kind,
    required String name,
    required DateTime at,
    String? unit,
    int? priceMinor,
    int costMinor = 0,
    int stockMilli = 0,
    int? warnBelowMilli,
    String? grouping,
  }) => _repo.add(
    kind: kind,
    name: name,
    at: at,
    unit: unit,
    priceMinor: priceMinor,
    costMinor: costMinor,
    stockMilli: stockMilli,
    warnBelowMilli: warnBelowMilli,
    grouping: grouping,
  );

  /// Adds a way to sell or buy [itemId]; its id.
  Future<int> addMeasure(
    int itemId, {
    required String name,
    required int units,
    required int bases,
    int? priceMinor,
  }) => _repo.addMeasure(
    itemId,
    name: name,
    units: units,
    bases: bases,
    priceMinor: priceMinor,
  );

  /// Saves [measure]'s name, size and price.
  Future<void> updateMeasure(Measure measure) => _repo.updateMeasure(measure);

  /// Stops selling or buying [measureId].
  Future<void> removeMeasure(int measureId) => _repo.removeMeasure(measureId);

  /// The counted stock of [itemId] is [countedMilli], for [reason].
  Future<void> count(
    int itemId, {
    required int countedMilli,
    required CountReason reason,
    required DateTime at,
  }) => _repo.count(itemId, countedMilli: countedMilli, reason: reason, at: at);
}

final stockActionsProvider = Provider<StockActions>(StockActions.new);
