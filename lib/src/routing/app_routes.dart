import '../domain/ledger/activity_feed.dart';

/// Route paths. Deeper screens nest under the tab they open from.
abstract final class AppRoutes {
  static const launch = '/';

  static const onboarding = '/onboarding';
  static const onboardingCurrency = '/onboarding/currency';
  static const onboardingIncome = '/onboarding/income';
  static const onboardingAccounts = '/onboarding/accounts';
  static const onboardingScan = '/onboarding/accounts/scan';
  static const onboardingFirstInsight = '/onboarding/accounts/scan/insight';
  static const onboardingBankBalances = '/onboarding/accounts/scan/balances';

  /// About you, offered on the last setup screen.
  static const onboardingAboutYou = '/onboarding/accounts/scan/insight/about';

  /// iPhone setup: paste M-Pesa or bank messages.
  static const onboardingPaste = '/onboarding/accounts/scan/paste';

  static const home = '/home';

  /// "Your year" for [year], played as a story.
  static String yourYear(int year) => '/your-year/$year';

  /// Every year with transactions, each with its story.
  static const yourYears = '/your-years';

  /// "Which space?" after unlocking, when the app is set to ask.
  static const chooseSpace = '/choose-space';

  /// Statement import, opened from the Home + button and from Profile.
  static const importStatement = '/home/import';

  /// Messages no parser rule read, and one of them by review item id.
  static const review = '/home/review';

  /// Adding a space, such as a business.
  static const addSpace = '/home/spaces/add';

  /// A business: products, services or both.
  static const whatYouSell = '/home/spaces/sells';

  /// A business: opening balances.
  static const startRecords = '/home/spaces/start';

  /// A services business: how it charges its clients.
  static const howYouCharge = '/home/spaces/charge';

  /// A business: which accounts are business, personal or both.
  static const businessOrPersonal = '/home/spaces/routing';

  /// Business and gigs: this week against a usual one, and the fund.
  static const weekByWeek = '/home/week';

  /// Personal Home: everything that wants a moment, in one list.
  static const thingsToSort = '/home/sort';

  /// Not yet sorted: spending with no category, money in with no name.
  static const notYetSorted = '/home/sort/unsorted';

  static String reviewMessage(int id) => '/home/review/$id';
  static const profile = '/home/profile';

  /// Profile › Sorting, and what was skipped.
  static const sorting = '/home/profile/sorting';
  static const skipped = '/home/profile/sorting/skipped';
  static const myAccounts = '/home/profile/accounts';

  /// Every account's balance, and the balance check.
  static const balances = '/home/profile/balances';
  static const balanceCheck = '/home/profile/balances/check';
  static const chooseAccounts = '/home/profile/accounts/choose';

  /// iPhone: paste messages Shortcuts missed.
  static const pasteMessages = '/home/profile/accounts/paste';

  /// Three questions that start Plan and suggest a goal.
  static const aboutYou = '/home/profile/about';
  static const backup = '/home/profile/backup';
  static const backupSetup = '/home/profile/backup/setup';

  /// Sending to the person's own Firefly III (decision 0029).
  static const firefly = '/home/profile/firefly';
  static const privacy = '/home/profile/privacy';
  static const support = '/home/profile/support';
  static const spaces = '/home/profile/spaces';
  static const recentlyDeleted = '/home/profile/spaces/deleted';

  /// Transactions typed in and deleted in the open space (decision 0036).
  static const recentlyDeletedTransactions =
      '/home/profile/spaces/deleted-transactions';
  static const deleteAll = '/home/profile/spaces/delete-all';
  static String spaceSettings(String id) => '/home/profile/spaces/$id';
  static String clearSpace(String id) => '/home/profile/spaces/$id/clear';
  static String shareSpace(String id) => '/home/profile/spaces/$id/share';
  static String spaceHistory(String id) =>
      '/home/profile/spaces/$id/share/history';
  static String shareApprovals(String id) =>
      '/home/profile/spaces/$id/share/approvals';
  static String shareRules(String id) => '/home/profile/spaces/$id/share/rules';
  static const joinSpace = '/home/profile/spaces/join';
  static const joinRequest = '/home/profile/spaces/join-request';
  static const supportGifts = '/home/profile/support/gifts';
  static const signIn = '/home/profile/sign-in';
  static const devices = '/home/profile/devices';
  static const privacyPolicy = '/home/profile/privacy/policy';
  static const terms = '/home/profile/privacy/terms';
  static const payees = '/home/profile/payees';
  static const baseCurrency = '/home/profile/currency';
  static const converter = '/home/profile/currency/converter';
  static const incomeSources = '/home/profile/income';
  static const subscriptions = '/home/profile/subscriptions';

  /// A business's receipts and invoices: details, numbering, how to pay.
  static const documentSettings = '/home/profile/documents';

  /// iPhone: the Shortcuts automation that passes messages.
  static const connectMessages = '/home/profile/connect';

  static const activity = '/activity';

  /// Activity opened with [filter] applied.
  static String activityWith(ActivityFilter filter) {
    final query = filter.toQuery();
    if (query.isEmpty) return activity;
    return Uri(path: activity, queryParameters: query).toString();
  }

  static const plan = '/plan';
  static const payday = '/plan/payday';

  /// Plan › My plan: how long money must last, the pace and what to protect.
  static const myPlan = '/plan/my-plan';
  static const goals = '/goals';
  static const debts = '/goals/debts';
  static const lending = '/goals/lending';
  static const insights = '/insights';

  /// Insights scrolled to its leakage card, and to its health index.
  static const insightsLeakage = '/insights?show=leakage';
  static const insightsHealth = '/insights?show=health';

  /// A business's profit and loss, cash book, customers and suppliers.
  static const fullRecords = '/insights/records';

  /// A business report to share as a PDF or CSV.
  static const makeReport = '/insights/report';

  /// What the business may owe in tax, as an estimate.
  static const tax = '/insights/tax';

  /// Insights › a category's spending by subcategory.
  static String categoryBreakdown(int categoryId) =>
      '/insights/category/$categoryId';

  /// Profile › Categories.
  static const categories = '/home/profile/categories';

  /// Profile › Categories › one category and its subcategories.
  static String category(int categoryId) =>
      '/home/profile/categories/$categoryId';

  /// A business's cash book.
  static const money = '/money';

  /// A business's customers and suppliers.
  static const people = '/people';

  /// What one customer owes and has paid.
  static String customerStatement(String name) =>
      Uri(path: '/people/customer', queryParameters: {'name': name}).toString();

  /// The business's reminder messages, app, till and daily nudge.
  static const reminderMessages = '/people/messages';

  /// The business's invoices and their status.
  static const invoices = '/people/invoices';

  /// A new invoice, for [client] when known.
  static String newInvoice({String? client}) => Uri(
    path: '/people/invoices/new',
    queryParameters: client == null ? null : {'client': client},
  ).toString();

  /// Recording a payment on [invoiceIds], with the money in
  /// [transactionId] when known.
  static String invoicePayment(
    Iterable<int> invoiceIds, {
    int? transactionId,
  }) => Uri(
    path: '/people/invoices/payment',
    queryParameters: {
      'ids': invoiceIds.join(','),
      'money': ?transactionId?.toString(),
    },
  ).toString();

  /// A client's contract, new or to edit.
  static String contract(String client) => Uri(
    path: '/people/contract',
    queryParameters: {'client': client},
  ).toString();

  /// A job priced as a whole with milestones: [id]'s to edit, or a new
  /// one for [client].
  static String jobForm({String client = '', int? id}) => Uri(
    path: '/people/job',
    queryParameters: {'client': client, 'id': ?id?.toString()},
  ).toString();

  /// A job's milestones, paid and to invoice.
  static String job(int id) =>
      Uri(path: '/stock/job', queryParameters: {'id': '$id'}).toString();

  /// A retainer's [month], a `YearMonth` key.
  static String retainer(int contractId, int month) => Uri(
    path: '/stock/retainer',
    queryParameters: {'contract': '$contractId', 'month': '$month'},
  ).toString();

  /// What the business owes one supplier, and has paid.
  static String supplierStatement(int debtId) => '/people/supplier/$debtId';

  /// What a business sells, and its stock.
  static const stock = '/stock';

  /// One item: stock, price, cost and history.
  static String item(int id) => '/stock/item/$id';

  /// Count stock against the records.
  static const countStock = '/stock/count';

  /// A services business's services, under its Time tab.
  static const services = '/stock/services';

  /// A contract's invoice for [month], a `YearMonth` key such as 202611,
  /// in [currency] (null for the contract's).
  static String contractInvoice(
    int contractId,
    int month, {
    String? currency,
  }) => Uri(
    path: '/stock/contract-invoice',
    queryParameters: {
      'contract': '$contractId',
      'month': '$month',
      'currency': ?currency,
    },
  ).toString();

  /// A services business's cash book, under its Invoices tab.
  static const servicesMoney = '/money/book';

  /// Hours logged for clients, by day.
  static const hours = '/stock/hours';

  /// Hours logged for clients, by week.
  static const hoursWeek = '/stock/hours?view=week';

  /// A business: count the drawer and match the day's payments.
  static const closeDay = '/close-day';

  /// A business: sell, then pay. Full screen, over the tabs.
  static const sell = '/sell';

  /// Ask about the open space's money; with [categoryId] or [month] from
  /// "Ask about this".
  static const ask = '/ask';
  static String askAbout({
    int? categoryId,
    String? month,
    String? from,
    String? to,
  }) => Uri(
    path: ask,
    queryParameters: {
      if (categoryId != null) 'category': '$categoryId',
      'month': ?month,
      'from': ?from,
      'to': ?to,
    },
  ).toString();
  static const askConversations = '/ask/conversations';
  static String askConversation(int id) => '/ask/conversations/$id';
  static const askSettings = '/ask/settings';
}
