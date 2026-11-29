import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pesaclarity/src/core/share/share_codec.dart';
import 'package:pesaclarity/src/data/repositories/share_repository.dart';
import 'package:pesaclarity/src/domain/sharing/share_model.dart';

import '../../helpers/share_phones.dart';
import '../../helpers/sync_batch_spec.dart';

/// [invite] with its Owner's key swapped for [key], and the space key in it
/// sealed as anyone could seal it for a key of small order: with the
/// all-zero secret.
Future<String> _withOwnerKey(String invite, List<int> key) async {
  final body = ShareCodec().readInvite(invite);
  final wrapKey = await Hkdf(hmac: Hmac.sha256(), outputLength: 32).deriveKey(
    secretKey: SecretKeyData(List.filled(32, 0)),
    nonce: utf8.encode('invite'),
    info: utf8.encode('pcshare v1 invite'),
  );
  final box = await AesGcm.with256bits().encrypt(
    randomBytes(32),
    secretKey: wrapKey,
    nonce: randomBytes(12),
    aad: utf8.encode('invite|${body['space']}'),
  );
  return '${ShareCodec.invitePrefix}${base64Url.encode(utf8.encode(jsonEncode({...body, 'ownerKey': base64Url.encode(key), 'wrap': base64Url.encode(box.concatenation())})))}';
}

void main() {
  test('a join request with a key of small order is refused, and nobody is '
      'added', () async {
    final me = Phone('Achieng');
    await me.repo.start(myName: me.name);
    final before = await me.repo.members();
    for (final key in smallOrderKeys()) {
      final request = ShareCodec().joinRequest(
        name: 'Mallory',
        publicKey: key,
        signKey: randomBytes(32),
      );
      // It reads as a join request; it is the invite that is refused.
      expect(ShareRepository.readJoinRequest(request).$1, 'Mallory');
      await expectLater(
        me.repo.invite(
          request: request,
          role: ShareRole.member,
          spaceName: 'Home at Kilimani',
        ),
        throwsA(isA<ShareFileException>()),
        reason: '$key',
      );
      expect((await me.repo.members()).keys, before.keys);
      expect(await me.repo.peers(), isEmpty);
    }
  });

  test("an invite whose Owner's key is of small order is not joined", () async {
    final me = Phone('Achieng');
    final jane = Phone('Jane Wairimu');
    await me.repo.start(myName: me.name);
    final (request, pair, _) = await ShareRepository.makeJoinRequest(jane.name);
    final (invite, _, _) = await me.repo.invite(
      request: request,
      role: ShareRole.member,
      spaceName: 'Home at Kilimani',
    );
    for (final key in smallOrderKeys()) {
      await expectLater(
        jane.repo.join(
          await _withOwnerKey(invite, key),
          mine: pair,
          myName: jane.name,
        ),
        throwsA(isA<ShareFileException>()),
        reason: '$key',
      );
      expect(await jane.repo.state(), isNull);
    }
    // The real invite still joins.
    await jane.repo.join(invite, mine: pair, myName: jane.name);
    expect((await jane.repo.state())!.ownerId, await me.id);
  });
}
