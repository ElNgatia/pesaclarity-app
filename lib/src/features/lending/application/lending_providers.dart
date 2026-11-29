import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/time/clock.dart';
import '../../../data/repositories/debts_repository.dart';
import '../../../data/repositories/lending_repository.dart';
import '../../../data/repositories/loan_links_repository.dart';
import '../../../domain/debts/debt.dart';
import '../../../domain/debts/family_loan.dart';
import '../../../domain/lending/lent_loan.dart';
import '../../../domain/time/calendar.dart';
import '../data/reminder_sharer.dart';

/// A family or friend loan the user owes, with where it stands.
class BorrowedLoan {
  const BorrowedLoan(this.debt, this.status);

  /// What is owed now, from the debt planner.
  final Debt debt;

  /// Agreed instalments and payments; drives the next due date and overdue.
  final FamilyLoanStatus status;

  bool get isCleared => debt.balanceMinor == 0;
}

/// Who owes whom among friends and family.
class LendingOverview {
  const LendingOverview({
    required this.today,
    required this.lent,
    required this.borrowed,
  });

  final CalendarDate today;

  /// Money the user lent, newest first.
  final List<LentLoan> lent;

  /// Family and friend loans the user owes, oldest first.
  final List<BorrowedLoan> borrowed;

  int get owedToYouMinor =>
      lent.fold(0, (sum, l) => sum + l.status(today).remainingMinor);

  int get youOweMinor =>
      borrowed.fold(0, (sum, b) => sum + b.debt.balanceMinor);

  bool get isEmpty => lent.isEmpty && borrowed.isEmpty;
}

final lendingOverviewProvider = FutureProvider<LendingOverview>((ref) async {
  final today = CalendarDate.local(ref.watch(clockProvider)());
  final debts = ref.watch(debtsRepositoryProvider);
  final borrowed = <BorrowedLoan>[];
  for (final debt in await debts.debts(today: today)) {
    if (debt.isFormal) continue;
    final status = await debts.familyStatus(debt.id, today);
    if (status != null) borrowed.add(BorrowedLoan(debt, status));
  }
  return LendingOverview(
    today: today,
    lent: await ref.watch(lendingRepositoryProvider).lent(),
    borrowed: borrowed,
  );
});

/// Each transaction linked to a loan in Lent and borrowed, by id: what it
/// is ("I lent this", "A loan to me" ...) and the loan's name.
final loanLinksProvider = StreamProvider<Map<int, LoanLinkOf>>(
  (ref) => ref.watch(loanLinksRepositoryProvider).watchLinks(),
);

/// What the person does with money lent and borrowed between friends and
/// family. Each is the repository's own step (see [LendingRepository] and
/// [LoanLinksRepository]); the screens ask for it here, and reload with
/// `refreshGoals` after. Money borrowed is a debt: see `DebtActions`.
class LendingActions {
  LendingActions(this._ref);

  final Ref _ref;

  LendingRepository get _lending => _ref.read(lendingRepositoryProvider);

  LoanLinksRepository get _links => _ref.read(loanLinksRepositoryProvider);

  /// "I lent" [amountMinor] to [person]; its id.
  Future<int> add({
    required String person,
    required int amountMinor,
    required CalendarDate lentOn,
    CalendarDate? dueDate,
    String? note,
  }) => _lending.add(
    person: person,
    amountMinor: amountMinor,
    lentOn: lentOn,
    dueDate: dueDate,
    note: note,
  );

  /// Saves [loan]'s person, amount, dates and note.
  Future<void> update(LentLoan loan) => _lending.update(loan);

  /// A payment back on lent loan [loanId].
  Future<void> recordPayment(int loanId, DateTime paidAt, int amountMinor) =>
      _lending.recordPayment(loanId, paidAt, amountMinor);

  /// Deletes lent loan [loanId] and its payments.
  Future<void> remove(int loanId) => _lending.remove(loanId);

  /// "I lent this": [transactionId] as money lent to [person]; the loan's
  /// id.
  Future<int> lend(
    int transactionId, {
    required String person,
    required int amountMinor,
    required CalendarDate lentOn,
    CalendarDate? dueDate,
    String? note,
  }) => _links.lend(
    transactionId,
    person: person,
    amountMinor: amountMinor,
    lentOn: lentOn,
    dueDate: dueDate,
    note: note,
  );

  /// "Paying back what I borrowed"; false when nothing is still owed.
  Future<bool> payBack(int transactionId) => _links.payBack(transactionId);

  /// "I borrowed this".
  Future<void> borrow(int transactionId) => _links.borrow(transactionId);

  /// "Paying me back"; false when nothing lent is still owed.
  Future<bool> paidBack(int transactionId) => _links.paidBack(transactionId);

  /// Hands a reminder to the phone's share sheet, for the person to send.
  Future<void> shareReminder(String message) =>
      _ref.read(reminderSharerProvider).share(message);
}

final lendingActionsProvider = Provider<LendingActions>(LendingActions.new);
