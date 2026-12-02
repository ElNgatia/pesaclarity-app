import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../data/repositories/categories_repository.dart';
import '../../../domain/categories/default_categories.dart';
import '../../../domain/lending/loan_link.dart';
import '../../../domain/lending/loan_subject.dart';
import '../data/reminder_sharer.dart';

/// [subject] as a loan when [categoryId], picked from the list, is Money
/// lent and [links] offer it: "I lent this" for money out, "Paying me
/// back" for money in. Null otherwise.
Future<LoanLink?> loanLinkOfCategory(
  CategoriesRepository categories,
  List<LoanLink> links,
  LoanSubject subject,
  int categoryId,
) async {
  final link = subject.outflow ? LoanLink.lent : LoanLink.repaidLent;
  if (!links.contains(link)) return null;
  final moneyLent = await categories.byKey(moneyLentSeed.key);
  return moneyLent?.id == categoryId ? link : null;
}

/// [loanLinkOfCategory] read with the open space's categories.
Future<LoanLink?> loanLinkOfChosenCategory(
  ProviderContainer container,
  List<LoanLink> links,
  LoanSubject subject,
  int categoryId,
) => loanLinkOfCategory(
  container.read(categoriesRepositoryProvider),
  links,
  subject,
  categoryId,
);

/// Hands [text] to the phone's share sheet, to send as a reminder.
Future<void> shareReminder(WidgetRef ref, String text) =>
    ref.read(reminderSharerProvider).share(text);
