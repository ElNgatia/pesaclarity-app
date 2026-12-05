import 'package:drift/drift.dart';

import '../../../data/database/app_database.dart';

/// Fires each time [db] changes a table that reminders are worked out
/// from: bills, budgets, categories, transactions, payees, subscriptions,
/// loans, contracts and settings.
Stream<Set<TableUpdate>> reminderSourcesChanged(AppDatabase db) =>
    db.tableUpdates(
      TableUpdateQuery.onAllTables([
        db.recurring,
        db.budgetItems,
        db.categories,
        db.transactions,
        db.payees,
        db.subscriptions,
        db.lentLoans,
        db.loanPayments,
        db.appSettings,
        db.contracts,
      ]),
    );
