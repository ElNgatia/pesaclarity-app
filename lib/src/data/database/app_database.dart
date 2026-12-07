import 'dart:convert';

import 'package:drift/drift.dart';

import '../../core/perf/startup_timeline.dart';
import '../../domain/books/books.dart';
import '../../domain/categories/default_categories.dart';
import '../../domain/enums.dart';
import '../../domain/people/reminder_text.dart';
import '../../domain/spaces/space.dart';
import '../../domain/spaces/space_categories.dart';
import '../repositories/firefly_triggers.dart';
import '../repositories/journal_repository.dart';
import '../repositories/sacco_links.dart';
import '../repositories/share_triggers.dart';
import 'tables.dart';

export '../../domain/enums.dart';
export '../../domain/people/reminder_text.dart' show SendWith;

part 'app_database.g.dart';

/// The on-phone database. Opened through [openEncryptedDatabase] in the app.
@DriftDatabase(
  tables: [
    Accounts,
    Categories,
    Tags,
    Payees,
    PayeeIdentifiers,
    PayeeMerges,
    PayeeMergeMoves,
    PayeesApart,
    Debts,
    DebtInstalments,
    Goals,
    LentLoans,
    LoanPayments,
    Transactions,
    MovedTransactions,
    SetAsideMessages,
    DeclinedTransfers,
    TransactionTags,
    Recurring,
    BudgetItems,
    BudgetSnapshots,
    Imports,
    ParserPacks,
    SelectedInstitutions,
    AppSettings,
    ReviewItems,
    ReaderTemplates,
    CategoryCorrections,
    CategoryConfirmations,
    Subscriptions,
    Sales,
    SalePayments,
    QuickRecords,
    Items,
    StockMoves,
    ItemMeasures,
    SaleLines,
    Tabs,
    TabLines,
    Contacts,
    DayCloses,
    WithheldTaxes,
    DocumentFiles,
    HourEntries,
    Contracts,
    ContractProjects,
    Engagements,
    Milestones,
    JobChanges,
    Invoices,
    InvoiceLines,
    InvoicePayments,
    EtimsCosts,
    RateSnapshots,
    JournalEntries,
    Postings,
    JournalDirty,
    AskConversations,
    AskMessages,
    AskShortcuts,
    SavingsPockets,
    SavingsEntries,
    SavingsReadings,
    BalanceRecords,
    FireflyOutbox,
    FireflySent,
    FireflyAccounts,
    SaccoDetails,
    ShareChanges,
    ShareState,
    SharePeers,
    ShareDirty,
    ShareSeen,
    ShareFiles,
    DeletedTransactions,
    DailyAmounts,
    SkippedItems,
    TransactionParts,
    SplitRules,
    BillParts,
  ],
)
class AppDatabase extends _$AppDatabase {
  AppDatabase(super.executor);

  @override
  int get schemaVersion => 62;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (m) async {
      await m.createAll();
      await createJournalTriggers(this);
      await createFireflyTriggers(this);
      await seedDefaultCategories();
      await createShareTriggers(this);
    },
    onUpgrade: (m, from, to) async {
      // Earlier steps read payees with every column, so this one goes first.
      if (from < 16 && await _exists('table', payees.actualTableName)) {
        await _addColumnIfMissing(m, payees, payees.askPurpose);
      }
      if (from < 2) {
        await m.addColumn(transactions, transactions.kind);
        await m.addColumn(transactions, transactions.feeMinor);
      }
      if (from < 3) {
        await m.alterTable(TableMigration(budgetSnapshots));
      }
      if (from < 4) {
        await m.addColumn(categories, categories.key);
        await m.create(categoriesKey);
        await m.alterTable(
          TableMigration(
            payees,
            columnTransformer: {
              payees.leakType: const CustomExpression<String>(
                "COALESCE(leak_type, 'none')",
              ),
            },
          ),
        );
        await m.addColumn(transactions, transactions.counterpartyKind);
        await m.addColumn(transactions, transactions.counterpartyValue);
        await m.create(transactionsCounterparty);
        await seedDefaultCategories();
      }
      if (from < 5) {
        await m.createTable(selectedInstitutions);
        await m.createTable(appSettings);
      }
      if (from < 6) await _addDebtPlanner(m);
      // Checks before each change, like the debt planner step, so it is
      // safe to run more than once.
      if (from < 7) {
        await _addColumnIfMissing(m, accounts, accounts.institutionId);
        await _createIndexIfMissing(m, accountsInstitution);
        await _addColumnIfMissing(
          m,
          transactions,
          transactions.counterpartyName,
        );
        await _addColumnIfMissing(m, transactions, transactions.dedupeKey);
        await _addColumnIfMissing(
          m,
          transactions,
          transactions.balanceAfterMinor,
        );
        await _createIndexIfMissing(m, transactionsDedupe);
        if (!await _exists('table', reviewItems.actualTableName)) {
          await m.createTable(reviewItems);
        }
      }
      if (from < 8) {
        for (final column in [
          imports.institutionId,
          imports.openingBalanceMinor,
          imports.transactionCount,
          imports.addedCount,
          imports.duplicateCount,
          imports.unreadCount,
          imports.result,
        ]) {
          await _addColumnIfMissing(m, imports, column);
        }
      }
      if (from < 9) await _addGoalsAndLending(m);
      if (from < 10) {
        for (final TableInfo<Table, Object?> table in [
          categoryCorrections,
          categoryConfirmations,
        ]) {
          if (!await _exists('table', table.actualTableName)) {
            await m.createTable(table);
          }
        }
      }
      if (from < 11) {
        if (!await _exists('table', subscriptions.actualTableName)) {
          await m.createTable(subscriptions);
        }
        await _createIndexIfMissing(m, subscriptionsPayee);
      }
      if (from < 12) await _splitLoansAndSnacks();
      if (from < 13) {
        await _addColumnIfMissing(m, transactions, transactions.autoCategoryId);
        await _addColumnIfMissing(
          m,
          transactions,
          transactions.autoCategorySource,
        );
        await _addColumnIfMissing(
          m,
          transactions,
          transactions.autoCategoryConfidence,
        );
      }
      if (from < 14 &&
          !await _exists('table', readerTemplates.actualTableName)) {
        await m.createTable(readerTemplates);
      }
      // Categories version 3: support, allowance and gifts as income.
      if (from < 15) await seedDefaultCategories();
      if (from < 18 &&
          !await _exists('table', movedTransactions.actualTableName)) {
        await m.createTable(movedTransactions);
      }
      if (from < 19 && !await _exists('table', sales.actualTableName)) {
        await m.createTable(sales);
        await m.createTable(salePayments);
        await m.create(salePaymentsTransaction);
      }
      if (from < 20 && !await _exists('table', quickRecords.actualTableName)) {
        await m.createTable(quickRecords);
        await m.create(quickRecordsTransaction);
      }
      if (from < 21 && !await _exists('table', items.actualTableName)) {
        await _addColumnIfMissing(m, quickRecords, quickRecords.itemId);
        await m.createTable(items);
        await m.createTable(stockMoves);
        await m.createTable(saleLines);
      }
      if (from < 22 && !await _exists('table', contacts.actualTableName)) {
        await m.createTable(contacts);
      }
      if (from < 23 && !await _exists('table', dayCloses.actualTableName)) {
        await m.createTable(dayCloses);
      }
      if (from < 24 && !await _exists('table', withheldTaxes.actualTableName)) {
        await m.createTable(withheldTaxes);
      }
      if (from < 25) {
        await _addColumnIfMissing(m, sales, sales.receiptNo);
        if (!await _exists('table', documentFiles.actualTableName)) {
          await m.createTable(documentFiles);
        }
      }
      if (from < 26 && !await _exists('table', hourEntries.actualTableName)) {
        await m.createTable(hourEntries);
      }
      if (from < 27) {
        await _addColumnIfMissing(m, documentFiles, documentFiles.invoiceId);
        await _addColumnIfMissing(m, documentFiles, documentFiles.position);
        if (!await _exists('table', invoices.actualTableName)) {
          await m.createTable(invoices);
        }
        if (!await _exists('table', invoiceLines.actualTableName)) {
          await m.createTable(invoiceLines);
        }
      }
      if (from < 28 && !await _exists('table', etimsCosts.actualTableName)) {
        await m.createTable(etimsCosts);
      }
      if (from < 29) {
        await _addColumnIfMissing(m, transactions, transactions.fxRateCurrency);
        if (!await _exists('table', rateSnapshots.actualTableName)) {
          await m.createTable(rateSnapshots);
        }
      }
      // Accounts at the same institution, told apart by account number.
      if (from < 30) {
        await _addColumnIfMissing(m, accounts, accounts.reference);
        await customStatement('DROP INDEX IF EXISTS accounts_institution');
        await m.createIndex(accountsInstitution);
      }
      if (from < 31) {
        await m.createTable(itemMeasures);
        await _addColumnIfMissing(m, saleLines, saleLines.measureId);
      }
      if (from < 32) {
        await m.createTable(tabs);
        await m.createTable(tabLines);
      }
      // Own transfers waiting for their other side, and pairs unmatched.
      if (from < 33) {
        await _addColumnIfMissing(
          m,
          transactions,
          transactions.transferAccountId,
        );
        if (!await _exists('table', declinedTransfers.actualTableName)) {
          await m.createTable(declinedTransfers);
        }
        // Balances saved from "Check this message" were the reader's guess
        // or typed by hand: they become claims, not checkpoints.
        await _addColumnIfMissing(
          m,
          transactions,
          transactions.claimedBalanceMinor,
        );
        await _addColumnIfMissing(m, transactions, transactions.owedAfterMinor);
        await _addColumnIfMissing(m, transactions, transactions.owedDueAt);
        await customStatement(
          'UPDATE transactions SET claimed_balance_minor = '
          'balance_after_minor, balance_after_minor = NULL '
          'WHERE balance_after_minor IS NOT NULL AND message_hash IN '
          '(SELECT message_hash FROM review_items)',
        );
      }
      // The double-entry journal (decision 0018), built from the records.
      if (from < 34) {
        for (final TableInfo<Table, Object?> table in [
          journalEntries,
          postings,
        ]) {
          if (!await _exists('table', table.actualTableName)) {
            await m.createTable(table);
          }
        }
        for (final index in [
          journalEntriesSource,
          journalEntriesReverses,
          postingsEntry,
          postingsAccount,
        ]) {
          await _createIndexIfMissing(m, index);
        }
      }
      // The journal syncs one account at a time (decision 0018, stage 2).
      if (from < 35) {
        await _addColumnIfMissing(m, journalEntries, journalEntries.accountId);
        await _createIndexIfMissing(m, journalEntriesAccount);
        if (!await _exists('table', journalDirty.actualTableName)) {
          await m.createTable(journalDirty);
        }
        await createJournalTriggers(this);
        if (from == 34) await JournalRepository.tagAccounts(this);
      }
      // Ask's conversations and shortcuts, kept on this phone only.
      if (from < 36) await _addAsk(m);
      // Reading messages again: which readers read each transaction, and
      // the messages the person set aside.
      if (from < 37) {
        await _addColumnIfMissing(m, transactions, transactions.readBy);
        await _createIndexIfMissing(m, transactionsMessage);
        if (!await _exists('table', setAsideMessages.actualTableName)) {
          await m.createTable(setAsideMessages);
        }
      }
      // Transactions by date, which most screens read them by.
      if (from < 38) {
        await _createIndexIfMissing(m, transactionsOccurredAt);
      }
      // Two messages about the same money kept as one transaction.
      if (from < 39) {
        await _addColumnIfMissing(
          m,
          transactions,
          transactions.twinMessageHash,
        );
      }
      // When a loan's next instalment is due, and where that came from.
      if (from < 40) {
        await _addColumnIfMissing(m, debts, debts.nextDueDay);
        await _addColumnIfMissing(m, debts, debts.nextDueSetAt);
        await _addColumnIfMissing(m, debts, debts.nextDueTransactionId);
      }
      // Savings accounts the app keeps from the payments into them.
      if (from < 41) await _addSavingsAccounts(m);
      // Sending to the person's own Firefly III (decision 0029).
      if (from < 42) await _addFirefly(m);
      // Money on one account that belongs to another space (decision 0027).
      if (from < 43) await addMoneyBetweenSpaces(m);
      // The other side's code a message prints, which pairs two sides of
      // one own transfer (decision 0030).
      if (from < 44) {
        await _addColumnIfMissing(
          m,
          transactions,
          transactions.linkedReceiptNo,
        );
      }
      // The M-Pesa family of accounts (decision 0026): a member's wallet,
      // M-Shwari's balance as M-Pesa's message prints it, and balances
      // from messages.
      if (from < 45) {
        await _addColumnIfMissing(m, accounts, accounts.familyOf);
        await _addColumnIfMissing(
          m,
          transactions,
          transactions.otherBalanceMinor,
        );
        await _addColumnIfMissing(
          m,
          savingsReadings,
          savingsReadings.fromMessage,
        );
      }
      // Money lent from a transaction, and money in that pays it back.
      if (from < 46) {
        await _addColumnIfMissing(m, transactions, transactions.lentLoanId);
      }
      // Editing accounts, and SACCOs as one account (deposits, shares
      // and their loan).
      if (from < 47) {
        await _addColumnIfMissing(m, accounts, accounts.hidden);
        await _addColumnIfMissing(m, accounts, accounts.countsOnHand);
        if (!await _exists('table', saccoDetails.actualTableName)) {
          await m.createTable(saccoDetails);
        }
        await mergeSaccos(this, DateTime.now());
      }
      // Sharing a space by file (decision 0031, stage 1): a stable id on
      // every record that can be shared, who added a transaction, and the
      // change log. Each step checks first, so it is safe to run twice.
      if (from < 48) {
        for (final (table, column)
            in <(TableInfo<Table, Object?>, GeneratedColumn<Object>)>[
              (accounts, accounts.shareUid),
              (categories, categories.shareUid),
              (budgetItems, budgetItems.shareUid),
              (transactions, transactions.shareUid),
              (transactions, transactions.addedBy),
              (transactions, transactions.recordedBy),
            ]) {
          await _addColumnIfMissing(m, table, column);
        }
        for (final TableInfo<Table, Object?> table in [
          shareChanges,
          shareState,
          sharePeers,
          shareDirty,
          shareSeen,
          shareFiles,
        ]) {
          if (!await _exists('table', table.actualTableName)) {
            await m.createTable(table);
          }
        }
        await createShareTriggers(this);
      }
      // Subcategories: a category can sit under another, such as Uber
      // under Transport. Every existing category stays top-level.
      if (from < 49) {
        await _addColumnIfMissing(m, categories, categories.parentId);
      }
      // Version 50 changes no table. An automatic category can now come
      // from a similar payee the person sorted
      // (`SuggestionSource.similarPayee`), a word earlier versions cannot
      // read: the new number keeps a backup with it out of them.
      // "Same person?": two payees made one and split again, and the
      // pairs the person said are someone else.
      if (from < 51) {
        for (final TableInfo<Table, Object?> table in [
          payeeMerges,
          payeeMergeMoves,
          payeesApart,
        ]) {
          if (!await _exists('table', table.actualTableName)) {
            await m.createTable(table);
          }
        }
      }
      // Rows hidden from totals (decision 0036).
      if (from < 52) {
        await _addColumnIfMissing(
          m,
          transactions,
          transactions.hiddenFromTotals,
        );
      }
      // Recently deleted transactions (decision 0036).
      if (from < 53 &&
          !await _exists('table', deletedTransactions.actualTableName)) {
        await m.createTable(deletedTransactions);
      }
      if (from < 54 && !await _exists('table', dailyAmounts.actualTableName)) {
        await m.createTable(dailyAmounts);
      }
      if (from < 55 && !await _exists('table', skippedItems.actualTableName)) {
        await m.createTable(skippedItems);
      }
      // Consultant contracts: contracts, their projects, the project hours
      // are logged on, and the account an invoice is paid into.
      if (from < 56) {
        for (final TableInfo<Table, Object?> table in [
          contracts,
          contractProjects,
        ]) {
          if (!await _exists('table', table.actualTableName)) {
            await m.createTable(table);
          }
        }
        await _addColumnIfMissing(m, hourEntries, hourEntries.projectId);
        await _addColumnIfMissing(m, invoices, invoices.payTo);
      }
      // The withholding rate an invoice was made with, such as a contract's.
      if (from < 57) {
        await _addColumnIfMissing(m, invoices, invoices.withholdingRate);
      }
      // Retainers, and jobs priced as a whole with milestones.
      if (from < 58) {
        for (final column in [
          contracts.feeMinor,
          contracts.includedMinutes,
          contracts.rollover,
          contracts.invoiceDay,
        ]) {
          await _addColumnIfMissing(m, contracts, column);
        }
        await _addColumnIfMissing(m, invoices, invoices.billsFor);
        for (final TableInfo<Table, Object?> table in [
          engagements,
          milestones,
          jobChanges,
        ]) {
          if (!await _exists('table', table.actualTableName)) {
            await m.createTable(table);
          }
        }
      }
      // Invoice payments with what a foreign one cost, the account an
      // invoice is paid into, and withholding certificates.
      if (from < 59) {
        await _addColumnIfMissing(m, invoices, invoices.payToAccountId);
        await _addColumnIfMissing(m, invoices, invoices.certificateOn);
        if (!await _exists('table', invoicePayments.actualTableName)) {
          await m.createTable(invoicePayments);
        }
      }
      // Split payments, remembered splits and bills with parts.
      if (from < 60) {
        for (final TableInfo<Table, Object?> table in [
          transactionParts,
          splitRules,
          billParts,
        ]) {
          if (!await _exists('table', table.actualTableName)) {
            await m.createTable(table);
          }
        }
      }
      // The journal posts a split payment one line per part: the accounts
      // of payments already split are posted again at the next sync.
      if (from < 61) {
        await customStatement(
          'INSERT INTO journal_dirty (account_id) SELECT DISTINCT '
          't.account_id FROM transactions t WHERE t.id IN (SELECT '
          'transaction_id FROM transaction_parts) AND t.account_id NOT IN '
          '(SELECT account_id FROM journal_dirty)',
        );
      }
      // An opening balance nobody knows is null, never 0: a bank or other
      // account opened at 0 that no balance anchors (no message printed
      // one, and the person set none) becomes unknown. A non-zero opening
      // was typed. M-Pesa, cash and savings keep their 0: M-Pesa's
      // messages carry its balance, cash starts from what the person
      // counts, and savings follow their own records.
      if (from < 62) {
        await _addColumnIfMissing(m, accounts, accounts.openingBalanceSource);
        await _addColumnIfMissing(
          m,
          transactions,
          transactions.availableBalanceMinor,
        );
        await _addColumnIfMissing(
          m,
          balanceRecords,
          balanceRecords.availableBalanceMinor,
        );
        // Rebuilt so the opening balance may be null.
        await m.alterTable(TableMigration(accounts));
        await customStatement(
          "UPDATE accounts SET opening_balance_source = 'userSet' "
          'WHERE opening_balance_minor IS NOT NULL '
          'AND opening_balance_minor <> 0 AND opening_balance_source IS NULL',
        );
        await customStatement(
          'UPDATE accounts SET opening_balance_minor = NULL, '
          "opening_balance_source = 'unknown' "
          "WHERE type IN ('bank', 'other') AND opening_balance_minor = 0 "
          'AND NOT EXISTS (SELECT 1 FROM transactions t WHERE '
          't.account_id = accounts.id AND t.balance_after_minor IS NOT NULL)',
        );
        // Rebuilding the table dropped its index and triggers.
        await _createIndexIfMissing(m, accountsInstitution);
        await createShareTriggers(this);
        await createJournalTriggers(this);
        await customStatement(
          'INSERT INTO journal_dirty (account_id) SELECT id FROM accounts '
          'WHERE id NOT IN (SELECT account_id FROM journal_dirty)',
        );
      }
      // Plain English names: the seeded giving category, unless renamed.
      if (from < 17) {
        await customStatement(
          "UPDATE categories SET name = 'Church, giving and fundraisers' "
          "WHERE key = 'giving' AND name = 'Church, giving and harambee' "
          'AND NOT EXISTS (SELECT 1 FROM categories '
          "WHERE name = 'Church, giving and fundraisers')",
        );
      }
    },
    beforeOpen: (details) async {
      // Opened and migrated, as far as startup is concerned.
      StartupTimeline.mark('database open');
      await customStatement('PRAGMA foreign_keys = ON');
      // The journal starts from every existing record, and version 35's
      // posting rules repost what version 34 posted.
      if (details.hadUpgrade && (details.versionBefore ?? 0) < 35) {
        await JournalRepository.backfill(this);
      }
    },
  );

  /// Debt balances, payees, custom order and family instalments.
  ///
  /// Safe to run more than once, so it holds whichever version number it
  /// ends up under when other migrations land beside it.
  Future<void> _addDebtPlanner(Migrator m) async {
    final existing = await customSelect('PRAGMA table_info(debts)')
        .map((row) => row.read<String>('name'))
        .get();
    for (final column in [
      debts.balanceMinor,
      debts.balanceAsOf,
      debts.payeeId,
      debts.customOrder,
    ]) {
      if (!existing.contains(column.name)) await m.addColumn(debts, column);
    }
    await m.createTable(debtInstalments);
  }

  /// Ask's conversations, messages and shortcuts. Safe to run more than
  /// once.
  Future<void> _addAsk(Migrator m) async {
    for (final TableInfo<Table, Object?> table in [
      askConversations,
      askMessages,
      askShortcuts,
    ]) {
      if (!await _exists('table', table.actualTableName)) {
        await m.createTable(table);
      }
    }
    await _createIndexIfMissing(m, askMessagesConversation);
  }

  /// Savings accounts the app keeps: the product an account is, its
  /// pockets, the entries on it and the balances typed for it, and the
  /// pocket a goal is saved in. Nothing is converted here: a savings
  /// account starts when the person adds one. Safe to run more than once.
  Future<void> _addSavingsAccounts(Migrator m) async {
    await _addColumnIfMissing(m, accounts, accounts.product);
    for (final TableInfo<Table, Object?> table in [
      savingsPockets,
      savingsEntries,
      savingsReadings,
    ]) {
      if (!await _exists('table', table.actualTableName)) {
        await m.createTable(table);
      }
    }
    await _createIndexIfMissing(m, savingsEntriesPocket);
    await _createIndexIfMissing(m, savingsReadingsPocket);
    await _addColumnIfMissing(m, goals, goals.savedInPocketId);
    await _createIndexIfMissing(m, goalsSavedInPocket);
  }

  /// Money between spaces (decision 0027): the links on accounts and
  /// transactions, and the balance records a switched payment leaves where
  /// its account lives, with the triggers that keep the journal in step.
  /// Safe to run more than once, so it holds whichever version number it
  /// ends up under when other migrations land beside it.
  Future<void> addMoneyBetweenSpaces(Migrator m) async {
    await _addColumnIfMissing(m, accounts, accounts.linkedSpaceId);
    await _addColumnIfMissing(m, accounts, accounts.linkedAccountId);
    await _addColumnIfMissing(m, transactions, transactions.linkId);
    await _addColumnIfMissing(m, transactions, transactions.linkedSpaceId);
    if (!await _exists('table', balanceRecords.actualTableName)) {
      await m.createTable(balanceRecords);
    }
    await _createIndexIfMissing(m, balanceRecordsAccount);
    await _createIndexIfMissing(m, balanceRecordsLink);
    await createJournalTriggers(this);
  }

  /// The Firefly III outbox, what was sent and its accounts, and the
  /// triggers that fill the outbox. Safe to run more than once.
  Future<void> _addFirefly(Migrator m) async {
    for (final TableInfo<Table, Object?> table in [
      fireflyOutbox,
      fireflySent,
      fireflyAccounts,
    ]) {
      if (!await _exists('table', table.actualTableName)) {
        await m.createTable(table);
      }
    }
    await createFireflyTriggers(this);
  }

  /// Tables only Ask uses. They stay on this phone: backups leave them
  /// empty.
  List<TableInfo<Table, Object?>> get askTables => [
    askMessages,
    askConversations,
    askShortcuts,
  ];

  /// Saved amounts on goals, money lent, and part payments on family loans.
  /// Safe to run more than once.
  Future<void> _addGoalsAndLending(Migrator m) async {
    await _addColumnIfMissing(m, goals, goals.savedMinor);
    for (final TableInfo<Table, Object?> table in [lentLoans, loanPayments]) {
      if (!await _exists('table', table.actualTableName)) {
        await m.createTable(table);
      }
    }
  }

  Future<bool> _exists(String type, String name) async => (await customSelect(
    'SELECT 1 FROM sqlite_master WHERE type = ? AND name = ?',
    variables: [Variable(type), Variable(name)],
  ).get()).isNotEmpty;

  Future<void> _addColumnIfMissing(
    Migrator m,
    TableInfo<Table, Object?> table,
    GeneratedColumn<Object> column,
  ) async {
    final columns = await customSelect(
      'PRAGMA table_info(${table.actualTableName})',
    ).map((row) => row.read<String>('name')).get();
    if (!columns.contains(column.name)) await m.addColumn(table, column);
  }

  Future<void> _createIndexIfMissing(Migrator m, Index index) async {
    if (!await _exists('index', index.entityName)) await m.create(index);
  }

  /// Adds the default categories that are missing by key or name. Runs once,
  /// when the database is created or upgraded, so a seeded category the user
  /// deletes stays deleted.
  /// Categories version 2: Fuliza apart from other loans, and snacks apart
  /// from eating out. The seeded loan category gets its new name unless the
  /// person renamed it, the new ones are added, and Fuliza repayments filed
  /// under loans move to Fuliza.
  Future<void> _splitLoansAndSnacks() async {
    await customStatement(
      "UPDATE categories SET name = 'Loan repayment' "
      "WHERE key = 'loan_repayment' AND name = 'Loan and Fuliza repayment' "
      "AND NOT EXISTS (SELECT 1 FROM categories WHERE name = 'Loan repayment')",
    );
    await seedDefaultCategories();
    await customStatement(
      'UPDATE transactions SET category_override_id = '
      "(SELECT id FROM categories WHERE key = 'fuliza_repayment') "
      "WHERE kind = 'fulizaRepayment' AND category_override_id = "
      "(SELECT id FROM categories WHERE key = 'loan_repayment') "
      "AND EXISTS (SELECT 1 FROM categories WHERE key = 'fuliza_repayment')",
    );
  }

  /// The setting that says what kind of space this database holds.
  static const spaceKindKey = 'space.kind';

  /// What kind of space this database holds; Personal when unset.
  Future<SpaceKind> spaceKind() async {
    // Early upgrade steps run before the settings table exists.
    if (!await _exists('table', appSettings.actualTableName)) {
      return SpaceKind.personal;
    }
    final row = await (select(
      appSettings,
    )..where((s) => s.key.equals(spaceKindKey))).getSingleOrNull();
    if (row == null) return SpaceKind.personal;
    try {
      final name = jsonDecode(row.value);
      return SpaceKind.values.asNameMap()[name] ?? SpaceKind.personal;
    } on FormatException {
      return SpaceKind.personal;
    }
  }

  /// Makes this new database a space of [kind]: records the kind and swaps
  /// the personal categories for the kind's own set. Categories already in
  /// use stay.
  Future<void> becomeSpace(SpaceKind kind) => transaction(() async {
    await into(appSettings).insertOnConflictUpdate(
      AppSettingsCompanion.insert(
        key: spaceKindKey,
        value: jsonEncode(kind.name),
      ),
    );
    final keep = {for (final s in categorySeedsFor(kind)) s.key};
    await customStatement(
      'DELETE FROM categories WHERE key IS NOT NULL '
      'AND key NOT IN (${List.filled(keep.length, '?').join(', ')}) '
      'AND id NOT IN (SELECT category_override_id FROM transactions '
      'WHERE category_override_id IS NOT NULL) '
      'AND id NOT IN (SELECT default_category_id FROM payees '
      'WHERE default_category_id IS NOT NULL)',
      [...keep],
    );
    await seedDefaultCategories();
  });

  Future<void> seedDefaultCategories() async {
    final existing = await select(categories).get();
    final seeds = categorySeedsFor(await spaceKind());
    for (final seed in missingSeeds([
      for (final c in existing) (key: c.key, name: c.name),
    ], seeds)) {
      await into(categories).insert(
        CategoriesCompanion.insert(
          key: Value(seed.key),
          name: seed.name,
          type: seed.type,
          isDailySpending: Value(seed.isDailySpending),
        ),
      );
    }
  }
}
