import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../data/repositories/contacts_repository.dart';
import '../../../domain/people/contact.dart';

/// The phones and reminder choices kept for customers and suppliers, as the
/// reminder, receipt and invoice sheets read and keep them. Each is the
/// repository's own step (see [ContactsRepository]).
class ContactActions {
  ContactActions(this._ref);

  final Ref _ref;

  ContactsRepository get _repo => _ref.read(contactsRepositoryProvider);

  /// [name]'s phone and how to remind them; null when none is kept.
  Future<Contact?> byName(String name) => _repo.byName(name);

  /// Keeps [contact]'s phone and how to remind them.
  Future<void> save(Contact contact) => _repo.save(contact);
}

final contactActionsProvider = Provider<ContactActions>(ContactActions.new);
