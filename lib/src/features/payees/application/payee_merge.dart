import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/time/clock.dart';
import '../../../data/repositories/payee_merges_repository.dart';
import '../../../domain/categoriser/suggester.dart';
import '../../../domain/ledger/ledger_entry.dart';
import '../../../domain/payees/payee_merge.dart';

export '../../../domain/payees/payee_merge.dart';

/// "Same person?" about [current], the payee the person is looking at, and
/// [other], a namesake on another number, with what making them one does.
class SamePersonOffer {
  const SamePersonOffer({
    required this.current,
    required this.other,
    required this.plan,
  });

  final PayeeParty current;
  final PayeeParty other;
  final PayeeMergePlan plan;
}

/// Payee [payeeId]'s numbers and its namesakes, for its sheet.
final payeeNumbersProvider = StreamProvider.autoDispose
    .family<PayeeNumbers?, int>(
      (ref, payeeId) =>
          ref.watch(payeeMergesRepositoryProvider).watchNumbers(payeeId),
    );

/// What splitting merge [mergeId] off its payee puts back; null once it is
/// split.
final payeeSplitProvider = FutureProvider.autoDispose.family<PayeeSplit?, int>(
  (ref, mergeId) => ref.watch(payeeMergesRepositoryProvider).splitOf(mergeId),
);

/// What the person can do with "Same person?" and a merged payee.
class PayeeMergeActions {
  PayeeMergeActions(this._ref);

  final Ref _ref;

  PayeeMergesRepository get _repo => _ref.read(payeeMergesRepositoryProvider);

  /// "Same person?" for [entry] once the person took [suggestion], a
  /// namesake's category on another number: null when the suggestion is
  /// not such a one, the two cannot be made one ([planMerge]), or the
  /// person said they are someone else.
  Future<SamePersonOffer?> afterSuggestion(
    LedgerEntry entry,
    CategorySuggestion suggestion,
  ) async {
    final like = suggestion.likeNumber;
    if (!suggestion.otherNumber || like == null) return null;
    final payeeId = entry.payeeId;
    final number = personNumberOf(entry);
    final current = payeeId != null
        ? await _repo.partyOfPayee(payeeId)
        : number == null
        ? null
        : await _repo.partyOfNumber(number);
    if (current == null) return null;
    return _offer(current, await _repo.partyOfNumber(like));
  }

  /// "Same person?" from payee [current]'s sheet, about [other], one of its
  /// namesakes; null when they cannot be made one.
  SamePersonOffer? onSheet(PayeeParty current, PayeeParty other) =>
      switch (planMerge(current, other)) {
        final plan? => SamePersonOffer(
          current: current,
          other: other,
          plan: plan,
        ),
        null => null,
      };

  Future<SamePersonOffer?> _offer(PayeeParty current, PayeeParty other) async {
    final offer = onSheet(current, other);
    if (offer == null || await _repo.areApart(current, other)) return null;
    return offer;
  }

  /// "Same person": [offer]'s two become one payee.
  Future<PayeeMerged> samePerson(SamePersonOffer offer) =>
      _repo.merge(offer.plan, at: _ref.read(clockProvider)());

  /// "Someone else": they stay two, and are not asked about again.
  Future<void> someoneElse(SamePersonOffer offer) => _repo.markApart(
    offer.current,
    offer.other,
    at: _ref.read(clockProvider)(),
  );

  /// Splits merge [mergeId] off its payee: what joined has what it had.
  Future<void> split(int mergeId) => _repo.split(mergeId);
}

final payeeMergeActionsProvider = Provider<PayeeMergeActions>(
  PayeeMergeActions.new,
);
