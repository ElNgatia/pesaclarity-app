import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../data/repositories/debts_repository.dart';
import '../../../domain/debts/debt.dart';
import '../../../domain/time/calendar.dart';

/// What the person does with a debt. Each is the repository's own step (see
/// [DebtsRepository]); the screens ask for it here, and reload with
/// `refreshDebts` or `refreshGoals` after.
class DebtActions {
  DebtActions(this._ref);

  final Ref _ref;

  DebtsRepository get _repo => _ref.read(debtsRepositoryProvider);

  /// Adds a debt as the person typed it; its id.
  Future<int> add(DebtDetails details, {required int startingBalanceMinor}) =>
      _repo.addDetails(details, startingBalanceMinor: startingBalanceMinor);

  /// "I borrowed" from [lender], a family member or friend; its id.
  Future<int> addFamilyLoan({
    required String lender,
    required int startingBalanceMinor,
  }) => _repo.addFamilyLoan(
    lender: lender,
    startingBalanceMinor: startingBalanceMinor,
  );

  /// Saves [details] as the person typed them for [debtId].
  Future<void> update(int debtId, DebtDetails details) =>
      _repo.updateDetails(debtId, details);

  /// When [debtId]'s next instalment is due, typed on [setAt], or none.
  Future<void> setNextDue(int debtId, CalendarDate? date, DateTime setAt) =>
      _repo.setNextDue(debtId, date, setAt);

  /// The balance the person confirmed on [asOf].
  Future<void> confirmBalance(int debtId, int balanceMinor, DateTime asOf) =>
      _repo.confirmBalance(debtId, balanceMinor, asOf);

  /// The instalments agreed on a family or friend loan.
  Future<void> setInstalments(int debtId, Iterable<DebtInstalment> agreed) =>
      _repo.setInstalments(debtId, agreed);

  /// The person's own payoff order.
  Future<void> setCustomOrder(List<int> debtIds) =>
      _repo.setCustomOrder(debtIds);

  /// A payment made by hand that no message shows.
  Future<void> recordPayment(int debtId, DateTime paidAt, int amountMinor) =>
      _repo.recordPayment(debtId, paidAt, amountMinor);

  /// Deletes the debt; its payments go back to plain spending.
  Future<void> remove(int debtId) => _repo.remove(debtId);
}

final debtActionsProvider = Provider<DebtActions>(DebtActions.new);
