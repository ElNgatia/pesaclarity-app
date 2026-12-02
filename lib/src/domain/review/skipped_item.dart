/// One item skipped: its key, when, and how the Skipped list names it.
typedef SkippedItem = ({
  String key,
  DateTime skippedAt,
  String title,
  String detail,
});

/// The key of transaction [id] in the skipped list.
String skippedTransactionKey(int id) => 'transaction:$id';

/// The key of message to check [id] in the skipped list.
String skippedMessageKey(int id) => 'message:$id';

/// The key of a thing in Things to sort, such as `check-in:2026-11-29`.
String skippedThingKey(String name) => 'thing:$name';
