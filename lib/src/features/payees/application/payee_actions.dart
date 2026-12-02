import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../data/database/app_database.dart';
import '../../../data/repositories/categories_repository.dart' as categories;
import '../../../data/repositories/categories_repository.dart';
import '../../../data/repositories/documents_repository.dart';
import '../../../data/repositories/fuliza_tracking.dart' as fuliza;
import '../../../data/repositories/payees_repository.dart';
import '../../../data/repositories/purpose_repository.dart';
import '../../../data/repositories/space_move_repository.dart';
import '../../../data/repositories/tags_repository.dart';
import '../../../data/repositories/tax_repository.dart';
import '../../../data/repositories/transactions_repository.dart';
import '../../../domain/payees/payee_identifier.dart';
import '../data/payee_edits.dart';

/// A category name another category already has.
typedef CategoryNameTaken = categories.CategoryNameTaken;

/// The key of the Fuliza repayment category.
const fulizaRepaymentCategoryKey = fuliza.fulizaRepaymentCategoryKey;

/// Whether [kind] is a Fuliza draw or repayment.
bool isFulizaKind(TransactionKind? kind) => fuliza.isFulizaKind(kind);

/// Whether the open space shows Fuliza rows, or [orElse] while that loads.
bool fulizaShown(WidgetRef ref, {required bool orElse}) =>
    ref.watch(fuliza.fulizaTrackingProvider).value?.shown ?? orElse;

/// The categories, for choosing and changing one.
final categoryEditsProvider = Provider<CategoriesRepository>(
  (ref) => ref.watch(categoriesRepositoryProvider),
);

/// Adds a category; throws [CategoryNameTaken] when the name is used.
Future<int> createCategory(
  WidgetRef ref, {
  required String name,
  required CategoryType type,
  int? parentId,
}) => ref
    .read(categoriesRepositoryProvider)
    .create(name: name, type: type, parentId: parentId);

/// Renames category [id]; throws [CategoryNameTaken] when the name is used.
Future<void> renameCategory(WidgetRef ref, int id, String name) =>
    ref.read(categoriesRepositoryProvider).rename(id, name);

/// Deletes subcategory [id], moving what it held to its parent.
Future<void> deleteSubcategory(WidgetRef ref, int id) =>
    ref.read(categoriesRepositoryProvider).deleteSubcategory(id);

/// Notes [categoryId] as what transaction [transactionId] was for.
Future<void> noteCategoryChoice(
  WidgetRef ref,
  int transactionId,
  int categoryId,
) => ref.read(purposeRepositoryProvider).noteChoice(transactionId, categoryId);

/// Saves payee [payeeId]: its name, category, leak type and, when
/// [askPurpose] is given, whether money from it asks what it was.
Future<void> updatePayee(
  WidgetRef ref,
  int payeeId, {
  required String displayName,
  required int? defaultCategoryId,
  required LeakType leakType,
  bool? askPurpose,
}) async {
  await savePayeeDetails(
    ref.read(payeesRepositoryProvider),
    payeeId,
    displayName: displayName,
    defaultCategoryId: defaultCategoryId,
    leakType: leakType,
  );
  if (askPurpose != null) {
    await ref
        .read(purposeRepositoryProvider)
        .setAskPurpose(payeeId, ask: askPurpose);
  }
}

/// Names the party behind [identifier] as a new payee; returns its id.
Future<int> namePayee(
  WidgetRef ref,
  PayeeIdentifier identifier, {
  required String displayName,
  required int? defaultCategoryId,
  required LeakType leakType,
}) => ref
    .read(payeesRepositoryProvider)
    .name(
      identifier,
      displayName: displayName,
      defaultCategoryId: defaultCategoryId,
      leakType: leakType,
    );

/// Puts tag [name] on transaction [transactionId], making it when new.
Future<void> addTag(WidgetRef ref, int transactionId, String name) async {
  final repo = ref.read(tagsRepositoryProvider);
  final id = await repo.findOrCreate(name);
  await repo.tag(transactionId, id);
}

/// Puts tag [tagId] on transaction [transactionId].
Future<void> tagTransaction(WidgetRef ref, int transactionId, int tagId) =>
    ref.read(tagsRepositoryProvider).tag(transactionId, tagId);

/// Takes tag [tagId] off transaction [transactionId].
Future<void> untagTransaction(WidgetRef ref, int transactionId, int tagId) =>
    ref.read(tagsRepositoryProvider).untag(transactionId, tagId);

/// Moves transaction [transactionId] to space [spaceId].
Future<void> moveToSpace(
  WidgetRef ref,
  int transactionId,
  String spaceId, {
  int? toCategoryId,
}) => ref
    .read(spaceMoveRepositoryProvider)
    .move(transactionId, spaceId, toCategoryId: toCategoryId);

/// "This was for me": the business paid the person.
Future<void> paidForMe(WidgetRef ref, int transactionId) =>
    ref.read(spaceMoveRepositoryProvider).forMe(transactionId);

/// The categories in space [spaceId], for moving into it.
Future<List<({int id, String name})>> categoriesInSpace(
  WidgetRef ref,
  String spaceId,
) => ref.read(spaceMoveRepositoryProvider).categoriesIn(spaceId);

/// The sale a business's money came from, for sharing its receipt again.
final saleOfTransactionProvider = FutureProvider.family<int?, int>(
  (ref, transactionId) =>
      ref.watch(documentsRepositoryProvider).saleOf(transactionId),
);

/// Whether a business's cost has an eTIMS invoice, for the Tax screen.
final etimsCostsProvider = FutureProvider<Set<int>>((ref) {
  ref.watch(ledgerChangesProvider);
  return ref.watch(taxRepositoryProvider).etimsCosts();
});

/// Marks whether transaction [transactionId] has an eTIMS invoice.
Future<void> setEtims(WidgetRef ref, int transactionId, {required bool has}) =>
    ref.read(taxRepositoryProvider).setEtims(transactionId, has: has);
