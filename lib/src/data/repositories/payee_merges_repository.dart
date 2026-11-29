import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/payees/payee_identifier.dart';
import '../../domain/payees/payee_merge.dart';
import '../database/app_database.dart';
import '../database/database_providers.dart';
import 'payees_repository.dart';

/// "Same person?" (`payee_merge.dart`): two payees the person says are one
/// made one payee, and split again with what each had; and two they said
/// are someone else each, so they are not asked about again.
///
/// A merge changes who transactions are from, never their money. The payee
/// that joins hands its numbers, and the transactions, debts and
/// subscriptions that pointed at it, to the one that stays, and its row is
/// kept as it was ([PayeeMerges]); a number no payee named becomes one of
/// the payee's. Transactions take the payee's category where none was set
/// on them, as a payee's category always applies. A split moves back what
/// the merge moved, and gives back the payee's row and category.
///
/// Payees are each phone's own, in a shared space too: the space shares
/// accounts, categories, transactions and the plan, and of a transaction
/// its money, kind, the category set on it, item and printed name, never
/// its payee. So a merge or a split changes no record the other members
/// see, and nothing waits for their approval.
class PayeeMergesRepository {
  PayeeMergesRepository(this._db);

  final AppDatabase _db;

  /// Payee [payeeId] as one side of "Same person?"; null when there is no
  /// such payee.
  Future<PayeeParty?> partyOfPayee(int payeeId) async {
    final payee = await _payee(payeeId);
    if (payee == null) return null;
    final count = _db.transactions.id.count();
    final transactions =
        await (_db.selectOnly(_db.transactions)
              ..addColumns([count])
              ..where(_db.transactions.payeeId.equals(payeeId)))
            .map((row) => row.read(count)!)
            .getSingle();
    return PayeeParty(
      payeeId: payee.id,
      name: payee.displayName,
      numbers: [for (final row in await _identifiersOf(payeeId)) _number(row)],
      transactionCount: transactions,
      categoryId: payee.defaultCategoryId,
      categoryName: await _categoryName(payee.defaultCategoryId),
      hasMerged: await _hasMerged(payeeId),
    );
  }

  /// Who [number] is: the payee it reaches, or else the number itself, by
  /// the name its latest message printed.
  Future<PayeeParty> partyOfNumber(PayeeIdentifier number) async {
    if ((await payeeDirectory(_db)).resolve(number) case final payee?) {
      if (await partyOfPayee(payee.id) case final party?) return party;
    }
    final unnamed = [
      for (final u in await _unnamed(number.kind))
        if (number.matches(u.number)) u,
    ];
    final named = unnamed.where((u) => u.name != null).toList()
      ..sort((a, b) => b.lastAt.compareTo(a.lastAt));
    final category = await _numberCategory(number);
    return PayeeParty(
      name: named.firstOrNull?.name ?? number.label,
      numbers: [number],
      transactionCount: unnamed.fold(0, (sum, u) => sum + u.count),
      categoryId: category,
      categoryName: await _categoryName(category),
    );
  }

  /// Whether the person said [a] and [b] are someone else each.
  Future<bool> areApart(PayeeParty a, PayeeParty b) async {
    final apart = _db.payeesApart;
    for (final (x, y) in numberPairs(a, b)) {
      final row = await (_db.select(
        apart,
      )..where((r) => r.a.equals(x) & r.b.equals(y))).getSingleOrNull();
      if (row != null) return true;
    }
    return false;
  }

  /// "Someone else": [a] and [b] are not one person, and are not asked
  /// about again.
  Future<void> markApart(PayeeParty a, PayeeParty b, {required DateTime at}) =>
      _db.transaction(() async {
        for (final (x, y) in numberPairs(a, b)) {
          await _db
              .into(_db.payeesApart)
              .insertOnConflictUpdate(
                PayeesApartCompanion.insert(a: x, b: y, saidAt: at),
              );
        }
      });

  /// Payee [payeeId]'s numbers, with the transactions each reaches and the
  /// merge it joined by, and its namesakes ([namesakesOf]), following
  /// every change; null when there is no such payee.
  Stream<PayeeNumbers?> watchNumbers(int payeeId) => _db
      .customSelect(
        'SELECT 1',
        readsFrom: {
          _db.payees,
          _db.payeeIdentifiers,
          _db.payeeMerges,
          _db.payeesApart,
          _db.transactions,
          _db.categories,
          _db.categoryCorrections,
        },
      )
      .watch()
      .asyncMap((_) => numbersOf(payeeId));

  /// [watchNumbers], once; null when there is no such payee.
  Future<PayeeNumbers?> numbersOf(int payeeId) async {
    final payee = await partyOfPayee(payeeId);
    if (payee == null) return null;
    final rows = await _identifiersOf(payeeId);
    final counts = await _countsByNumber(payeeId, rows);
    final m = _db.payeeMerges;
    final moves = _db.payeeMergeMoves;
    final joined = {
      for (final row
          in await (_db.select(moves).join([
                innerJoin(m, m.id.equalsExp(moves.mergeId)),
              ])..where(
                m.payeeId.equals(payeeId) &
                    moves.kind.equalsValue(PayeeMergeMoveKind.identifier),
              ))
              .get())
        row.readTable(moves).rowId: row.readTable(moves).mergeId,
    };
    return PayeeNumbers(
      payee: payee,
      numbers: [
        for (final row in rows)
          PayeeNumber(
            number: _number(row),
            transactionCount: counts[row.id] ?? 0,
            mergeId: joined[row.id],
          ),
      ],
      namesakes: await _namesakesOf(payee),
    );
  }

  /// The payees and numbers no payee names that have payee [payeeId]'s
  /// name ([sameName]), each a person's on another number, that it could
  /// be made one with ([planMerge]) and that the person has not said are
  /// someone else. None for a payee with no person's number.
  Future<List<PayeeParty>> namesakesOf(int payeeId) async =>
      switch (await partyOfPayee(payeeId)) {
        final payee? => _namesakesOf(payee),
        null => const [],
      };

  Future<List<PayeeParty>> _namesakesOf(PayeeParty payee) async {
    if (!payee.hasPersonNumber) return const [];
    final payeeId = payee.payeeId;
    final found = <PayeeParty>[];
    Future<void> consider(PayeeParty other) async {
      if (!other.hasPersonNumber ||
          found.any(other.isSameAs) ||
          planMerge(payee, other) == null ||
          await areApart(payee, other)) {
        return;
      }
      found.add(other);
    }

    for (final other in await _db.select(_db.payees).get()) {
      if (other.id == payeeId || !sameName(other.displayName, payee.name)) {
        continue;
      }
      if (await partyOfPayee(other.id) case final party?) {
        await consider(party);
      }
    }
    for (final kind in [
      PayeeIdentifierKind.phone,
      PayeeIdentifierKind.account,
    ]) {
      for (final u in await _unnamed(kind)) {
        final name = u.name;
        if (name == null || !sameName(name, payee.name)) continue;
        await consider(await partyOfNumber(u.number));
      }
    }
    return found;
  }

  /// Makes [plan]'s two one payee: [PayeeMergePlan.joining] becomes part
  /// of [PayeeMergePlan.kept], with its numbers, and their transactions
  /// take [PayeeMergePlan.categoryId] where none was set on them. New
  /// messages from any of the numbers then reach the payee.
  Future<PayeeMerged> merge(PayeeMergePlan plan, {required DateTime at}) =>
      _db.transaction(() async {
        final keptId = plan.kept.payeeId;
        final kept = keptId == null ? null : await _payee(keptId);
        if (kept == null) throw StateError('The payee that stays is gone');
        final moved = <(PayeeMergeMoveKind, int)>[];
        final kinds = <PayeeIdentifierKind>{};
        final int mergeId;
        final int? joiningCategory;
        if (plan.joining.payeeId case final formerId?) {
          final former = await _payee(formerId);
          if (former == null || await _hasMerged(formerId)) {
            throw StateError('Payee $formerId cannot join another');
          }
          joiningCategory = former.defaultCategoryId;
          mergeId = await _db
              .into(_db.payeeMerges)
              .insert(
                PayeeMergesCompanion.insert(
                  payeeId: kept.id,
                  formerPayeeId: Value(former.id),
                  formerName: former.displayName,
                  formerCategoryId: Value(former.defaultCategoryId),
                  formerLeakType: Value(former.leakType),
                  formerAskPurpose: Value(former.askPurpose),
                  categoryBefore: Value(kept.defaultCategoryId),
                  mergedAt: at,
                ),
              );
          moved.addAll(await _handOver(former.id, kept.id, kinds));
          await (_db.delete(
            _db.payees,
          )..where((p) => p.id.equals(former.id))).go();
        } else {
          final number = plan.joining.numbers.single;
          final taken =
              await (_db.select(_db.payeeIdentifiers)..where(
                    (r) =>
                        r.kind.equalsValue(number.kind) &
                        r.value.equals(number.value),
                  ))
                  .getSingleOrNull();
          if (taken != null) throw StateError('$number has a payee already');
          joiningCategory = await _numberCategory(number);
          mergeId = await _db
              .into(_db.payeeMerges)
              .insert(
                PayeeMergesCompanion.insert(
                  payeeId: kept.id,
                  formerName: plan.joining.name,
                  formerCategoryId: Value(joiningCategory),
                  categoryBefore: Value(kept.defaultCategoryId),
                  mergedAt: at,
                ),
              );
          final row = await _db
              .into(_db.payeeIdentifiers)
              .insert(
                PayeeIdentifiersCompanion.insert(
                  payeeId: kept.id,
                  kind: number.kind,
                  value: number.value,
                ),
              );
          moved.add((PayeeMergeMoveKind.identifier, row));
          kinds.add(number.kind);
        }
        final category = kept.defaultCategoryId ?? joiningCategory;
        await (_db.update(_db.payees)..where((p) => p.id.equals(kept.id)))
            .write(PayeesCompanion(defaultCategoryId: Value(category)));
        await (_db.update(_db.payeeMerges)..where((r) => r.id.equals(mergeId)))
            .write(PayeeMergesCompanion(categoryAfter: Value(category)));
        for (final (kind, rowId) in moved) {
          await _db
              .into(_db.payeeMergeMoves)
              .insert(
                PayeeMergeMovesCompanion.insert(
                  mergeId: mergeId,
                  kind: kind,
                  rowId: rowId,
                ),
              );
        }
        for (final kind in kinds) {
          await relinkTransactions(_db, kind);
        }
        return PayeeMerged(
          mergeId: mergeId,
          payeeName: kept.displayName,
          numberCount: (await _identifiersOf(kept.id)).length,
        );
      });

  /// Moves what points at payee [from] to payee [to] and says what it
  /// moved: its numbers ([kinds] gets theirs), the transactions no number
  /// reaches, its debts, and its subscriptions (none for [to] when it has
  /// one: a payee is tracked once).
  Future<List<(PayeeMergeMoveKind, int)>> _handOver(
    int from,
    int to,
    Set<PayeeIdentifierKind> kinds,
  ) async {
    final moved = <(PayeeMergeMoveKind, int)>[];
    for (final row in await _identifiersOf(from)) {
      moved.add((PayeeMergeMoveKind.identifier, row.id));
      kinds.add(row.kind);
    }
    await (_db.update(_db.payeeIdentifiers)
          ..where((r) => r.payeeId.equals(from)))
        .write(PayeeIdentifiersCompanion(payeeId: Value(to)));
    final t = _db.transactions;
    for (final row
        in await (_db.select(t)..where(
              (r) =>
                  r.payeeId.equals(from) &
                  (r.counterpartyKind.isNull() | r.counterpartyValue.isNull()),
            ))
            .get()) {
      moved.add((PayeeMergeMoveKind.transaction, row.id));
    }
    await (_db.update(t)..where((r) => r.payeeId.equals(from))).write(
      TransactionsCompanion(payeeId: Value(to)),
    );
    for (final row in await (_db.select(
      _db.debts,
    )..where((d) => d.payeeId.equals(from))).get()) {
      moved.add((PayeeMergeMoveKind.debt, row.id));
    }
    await (_db.update(_db.debts)..where((d) => d.payeeId.equals(from))).write(
      DebtsCompanion(payeeId: Value(to)),
    );
    final s = _db.subscriptions;
    final tracked = await (_db.select(
      s,
    )..where((r) => r.payeeId.equals(to))).get();
    for (final row in await (_db.select(
      s,
    )..where((r) => r.payeeId.equals(from))).get()) {
      moved.add((PayeeMergeMoveKind.subscription, row.id));
    }
    await (_db.update(s)..where((r) => r.payeeId.equals(from))).write(
      SubscriptionsCompanion(payeeId: Value(tracked.isEmpty ? to : null)),
    );
    return moved;
  }

  /// What splitting merge [mergeId] off its payee puts back, for the sheet
  /// that asks; null when it was split already.
  Future<PayeeSplit?> splitOf(int mergeId) async {
    final merge = await (_db.select(
      _db.payeeMerges,
    )..where((m) => m.id.equals(mergeId))).getSingleOrNull();
    final payee = merge == null ? null : await _payee(merge.payeeId);
    if (merge == null || payee == null) return null;
    final moves = await _moves(mergeId);
    final rows = [
      for (final row in await _identifiersOf(payee.id))
        if (moves[PayeeMergeMoveKind.identifier]!.contains(row.id)) row,
    ];
    final counts = await _countsByNumber(payee.id, rows);
    final t = _db.transactions;
    final unreached =
        await (_db.select(t)..where(
              (r) =>
                  r.id.isIn(moves[PayeeMergeMoveKind.transaction]!) &
                  r.payeeId.equals(payee.id),
            ))
            .get();
    return PayeeSplit(
      mergeId: mergeId,
      payeeName: payee.displayName,
      numbers: [for (final row in rows) _number(row)],
      transactionCount:
          counts.values.fold(0, (sum, n) => sum + n) + unreached.length,
      formerName: merge.formerName,
      formerWasPayee: merge.formerPayeeId != null,
      categoryName: await _categoryName(payee.defaultCategoryId),
      formerCategoryName: await _categoryName(merge.formerCategoryId),
    );
  }

  /// Splits merge [mergeId]: what joined the payee has what it had again.
  /// A payee that joined comes back as it was, with its numbers, the
  /// transactions they reach, and its debts and subscriptions; a number
  /// no payee named goes back to its printed name. The payee that stayed
  /// gets back its category, unless the person has changed it since.
  /// Nothing happens when it was split already.
  Future<void> split(int mergeId) => _db.transaction(() async {
    final merge = await (_db.select(
      _db.payeeMerges,
    )..where((m) => m.id.equals(mergeId))).getSingleOrNull();
    if (merge == null) return;
    final keptId = merge.payeeId;
    final moves = await _moves(mergeId);
    final numbers = moves[PayeeMergeMoveKind.identifier]!;
    final i = _db.payeeIdentifiers;
    final kinds = {
      for (final row in await (_db.select(
        i,
      )..where((r) => r.id.isIn(numbers) & r.payeeId.equals(keptId))).get())
        row.kind,
    };
    if (merge.formerPayeeId case final formerId?) {
      final category = merge.formerCategoryId;
      final kept = category != null && await _categoryName(category) != null;
      await _db
          .into(_db.payees)
          .insert(
            PayeesCompanion.insert(
              id: Value(formerId),
              displayName: merge.formerName,
              defaultCategoryId: Value(kept ? category : null),
              leakType: Value(merge.formerLeakType ?? LeakType.none),
              askPurpose: Value(merge.formerAskPurpose),
            ),
          );
      await (_db.update(i)
            ..where((r) => r.id.isIn(numbers) & r.payeeId.equals(keptId)))
          .write(PayeeIdentifiersCompanion(payeeId: Value(formerId)));
      final t = _db.transactions;
      await (_db.update(t)..where(
            (r) =>
                r.id.isIn(moves[PayeeMergeMoveKind.transaction]!) &
                r.payeeId.equals(keptId),
          ))
          .write(TransactionsCompanion(payeeId: Value(formerId)));
      await (_db.update(_db.debts)..where(
            (d) =>
                d.id.isIn(moves[PayeeMergeMoveKind.debt]!) &
                d.payeeId.equals(keptId),
          ))
          .write(DebtsCompanion(payeeId: Value(formerId)));
      await (_db.update(_db.subscriptions)..where(
            (s) =>
                s.id.isIn(moves[PayeeMergeMoveKind.subscription]!) &
                (s.payeeId.equals(keptId) | s.payeeId.isNull()),
          ))
          .write(SubscriptionsCompanion(payeeId: Value(formerId)));
    } else {
      await (_db.delete(
        i,
      )..where((r) => r.id.isIn(numbers) & r.payeeId.equals(keptId))).go();
    }
    if (merge.categoryAfter != merge.categoryBefore) {
      final after = merge.categoryAfter;
      await (_db.update(_db.payees)..where(
            (p) =>
                p.id.equals(keptId) &
                (after == null
                    ? p.defaultCategoryId.isNull()
                    : p.defaultCategoryId.equals(after)),
          ))
          .write(
            PayeesCompanion(defaultCategoryId: Value(merge.categoryBefore)),
          );
    }
    await (_db.delete(
      _db.payeeMerges,
    )..where((m) => m.id.equals(mergeId))).go();
    for (final kind in kinds) {
      await relinkTransactions(_db, kind);
    }
  });

  Future<Payee?> _payee(int id) =>
      (_db.select(_db.payees)..where((p) => p.id.equals(id))).getSingleOrNull();

  Future<List<PayeeIdentifierRow>> _identifiersOf(int payeeId) =>
      (_db.select(_db.payeeIdentifiers)
            ..where((r) => r.payeeId.equals(payeeId))
            ..orderBy([(r) => OrderingTerm.asc(r.id)]))
          .get();

  static PayeeIdentifier _number(PayeeIdentifierRow row) =>
      PayeeIdentifier.stored(row.kind, row.value);

  Future<bool> _hasMerged(int payeeId) async =>
      await (_db.select(_db.payeeMerges)
            ..where((m) => m.payeeId.equals(payeeId))
            ..limit(1))
          .getSingleOrNull() !=
      null;

  Future<String?> _categoryName(int? id) async => id == null
      ? null
      : (await (_db.select(
          _db.categories,
        )..where((c) => c.id.equals(id))).getSingleOrNull())?.name;

  /// The row ids merge [mergeId] moved, by kind; every kind is there.
  Future<Map<PayeeMergeMoveKind, List<int>>> _moves(int mergeId) async {
    final out = {for (final kind in PayeeMergeMoveKind.values) kind: <int>[]};
    for (final row in await (_db.select(
      _db.payeeMergeMoves,
    )..where((r) => r.mergeId.equals(mergeId))).get()) {
      out[row.kind]!.add(row.rowId);
    }
    return out;
  }

  /// How many of payee [payeeId]'s transactions each of [rows] reaches, by
  /// row id: the number a transaction carries, else the first that
  /// matches it masked.
  Future<Map<int, int>> _countsByNumber(
    int payeeId,
    List<PayeeIdentifierRow> rows,
  ) async {
    final t = _db.transactions;
    final count = t.id.count();
    final counts = <int, int>{};
    for (final row
        in await (_db.selectOnly(t)
              ..addColumns([t.counterpartyKind, t.counterpartyValue, count])
              ..where(
                t.payeeId.equals(payeeId) &
                    t.counterpartyKind.isNotNull() &
                    t.counterpartyValue.isNotNull(),
              )
              ..groupBy([t.counterpartyKind, t.counterpartyValue]))
            .get()) {
      final kind = row.readWithConverter(t.counterpartyKind)!;
      final carried = PayeeIdentifier.stored(
        kind,
        row.read(t.counterpartyValue)!,
      );
      final reached =
          rows.where((r) => _number(r) == carried).firstOrNull ??
          rows.where((r) => _number(r).matches(carried)).firstOrNull;
      if (reached != null) {
        counts[reached.id] = (counts[reached.id] ?? 0) + row.read(count)!;
      }
    }
    return counts;
  }

  /// The numbers of [kind] that no payee names, as the Payees list counts
  /// them: own transfers left out.
  Future<List<_Unnamed>> _unnamed(PayeeIdentifierKind kind) async {
    const where =
        'payee_id IS NULL AND transfer_pair_id IS NULL '
        'AND counterparty_kind = ? AND counterparty_value IS NOT NULL';
    final counts = await _db
        .customSelect(
          'SELECT counterparty_value AS value, COUNT(*) AS n, '
          'MAX(occurred_at) AS last FROM transactions WHERE $where '
          'GROUP BY counterparty_value',
          variables: [Variable.withString(kind.name)],
          readsFrom: {_db.transactions},
        )
        .get();
    // SQLite gives the other columns of the row that has the MAX.
    final names = {
      for (final row
          in await _db
              .customSelect(
                'SELECT counterparty_value AS value, counterparty_name AS name, '
                'MAX(occurred_at) FROM transactions WHERE $where '
                'AND counterparty_name IS NOT NULL GROUP BY counterparty_value',
                variables: [Variable.withString(kind.name)],
                readsFrom: {_db.transactions},
              )
              .get())
        row.read<String>('value'): row.read<String>('name'),
    };
    return [
      for (final row in counts)
        _Unnamed(
          PayeeIdentifier.stored(kind, row.read<String>('value')),
          count: row.read<int>('n'),
          lastAt: row.read<int>('last'),
          name: names[row.read<String>('value')],
        ),
    ];
  }

  /// The category the person chose for [number] while no payee named it:
  /// "Use for all" on it, else the one they set most on its transactions
  /// (none when two tie). Never what a loan, a debt or an own transfer set.
  Future<int?> _numberCategory(PayeeIdentifier number) async {
    final chosen =
        await (_db.select(_db.categoryCorrections)..where(
              (c) =>
                  c.payeeKey.equals('id:${number.kind.name}:${number.value}'),
            ))
            .getSingleOrNull();
    if (chosen != null) return chosen.categoryId;
    final rows = await _db
        .customSelect(
          'SELECT category_override_id AS category, COUNT(*) AS n '
          'FROM transactions WHERE payee_id IS NULL '
          'AND counterparty_kind = ? AND counterparty_value = ? '
          'AND category_override_id IS NOT NULL AND lent_loan_id IS NULL '
          'AND debt_id IS NULL AND transfer_pair_id IS NULL '
          'AND transfer_account_id IS NULL '
          'GROUP BY category_override_id ORDER BY n DESC LIMIT 2',
          variables: [
            Variable.withString(number.kind.name),
            Variable.withString(number.value),
          ],
          readsFrom: {_db.transactions},
        )
        .get();
    if (rows.isEmpty) return null;
    if (rows.length > 1 && rows[0].read<int>('n') == rows[1].read<int>('n')) {
      return null;
    }
    return rows.first.read<int>('category');
  }
}

/// A number no payee names, with its transactions.
class _Unnamed {
  const _Unnamed(
    this.number, {
    required this.count,
    required this.lastAt,
    this.name,
  });

  final PayeeIdentifier number;
  final int count;

  /// When its latest transaction was, as stored.
  final int lastAt;

  /// The name its latest message printed.
  final String? name;
}

final payeeMergesRepositoryProvider = Provider<PayeeMergesRepository>(
  (ref) => PayeeMergesRepository(ref.watch(appDatabaseProvider)),
);
