import 'reminder_text.dart';

/// A person's phone and how to remind them.
class Contact {
  const Contact({required this.name, this.phone, this.sendWith});

  final String name;

  /// In full international form, such as +254712345678.
  final String? phone;
  final SendWith? sendWith;
}
