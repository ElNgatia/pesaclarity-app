import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/share/share_codec.dart';
import '../../../data/database/database_providers.dart';
import '../../../data/repositories/app_settings_repository.dart';
import '../../../data/repositories/share_repository.dart' as share;
import '../../../domain/spaces/space.dart';
import '../../auth/application/auth_controller.dart';
import '../../spaces/application/spaces_providers.dart';
import 'share_providers.dart';

/// A space this phone shares out, with who it goes to.
typedef OutgoingShare = share.OutgoingShare;

/// A space shared with this phone.
typedef IncomingShare = share.IncomingShare;

/// One change in a shared space's history.
typedef HistoryLine = share.HistoryLine;

/// The history of one file in a shared space.
typedef HistoryGroup = share.HistoryGroup;

/// A change waiting for an approver.
typedef WaitingChange = share.WaitingChange;

/// Thrown when the space already has as many members as it may.
typedef ShareLimitReached = share.ShareLimitReached;

/// Every change by every member, grouped by file, newest first.
final spaceHistoryProvider = FutureProvider<List<HistoryGroup>>(
  (ref) => ref.watch(shareRepositoryProvider)!.history(),
);

/// Where the join request's key pair waits, on the invitee's phone, until
/// the invite comes: in the main database, which is encrypted.
const joinRequestKey = 'share.joinRequest';

/// The join request this phone is waiting on: its name and key pair.
final pendingJoinProvider = FutureProvider<(String, ShareKeyPair)?>((
  ref,
) async {
  final json = await ref
      .watch(mainSettingsRepositoryProvider)
      .readJson(joinRequestKey);
  final seed = json?['seed'];
  final name = json?['name'];
  if (seed is! String || name is! String) return null;
  return (name, await ShareKeyPair.fromSeed(base64Url.decode(seed)));
});

/// Makes this phone's key and join request for [name], and keeps the key
/// until the invite comes.
Future<void> makeJoinRequest(WidgetRef ref, String name) async {
  final (_, pair, _) = await share.ShareRepository.makeJoinRequest(name);
  await ref.read(mainSettingsRepositoryProvider).writeJson(joinRequestKey, {
    'name': name,
    'seed': base64Url.encode(pair.seed),
  });
  ref.invalidate(pendingJoinProvider);
}

/// Adds a space of [kind] named [name] and joins it with [invite]; returns
/// the new space's id.
Future<String> joinSharedSpace(
  WidgetRef ref, {
  required String name,
  required SpaceKind kind,
  required String invite,
  required ShareKeyPair mine,
  required String myName,
}) async {
  final settings = ref.read(mainSettingsRepositoryProvider);
  final id = await ref.read(spacesProvider.notifier).add(name, kind);
  final repo = share.ShareRepository(ref.read(appDatabaseProvider), kind: kind);
  await repo.join(
    invite,
    mine: mine,
    myName: myName,
    hasAccount: ref.read(authControllerProvider).value != null,
  );
  // The key now lives in the space's own database.
  await settings.writeJson(joinRequestKey, const {});
  ref
    ..invalidate(pendingJoinProvider)
    ..invalidate(shareOverviewProvider);
  return id;
}

/// What [invite] says: the space's name and kind, and who sent it.
Map<String, Object?> readInvite(String invite) =>
    share.ShareRepository.readInvite(invite);

/// The safety words both phones show for [invite].
List<String> inviteWords(String invite, ShareKeyPair mine) =>
    share.ShareRepository.inviteWords(invite, mine);

/// The name and safety words in a join [request].
(String, List<String>) readJoinRequest(String request) =>
    share.ShareRepository.readJoinRequest(request);
