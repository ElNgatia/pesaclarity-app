import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pesaclarity/src/core/share/share_codec.dart';
import 'package:pesaclarity/src/core/share/sync_batch.dart';

import '../../helpers/sync_batch_spec.dart';

const _space = 'made-up-space-0001-kilimani';

/// [n] bytes that say nothing, from a fixed seed so a failure repeats.
List<int> _filler(int n, [int seed = 7]) {
  final r = Random(seed);
  return List<int>.generate(n, (_) => r.nextInt(256));
}

/// Whether [needle] appears anywhere in [haystack].
bool _contains(List<int> haystack, List<int> needle) {
  outer:
  for (var i = 0; i + needle.length <= haystack.length; i++) {
    for (var j = 0; j < needle.length; j++) {
      if (haystack[i + j] != needle[j]) continue outer;
    }
    return true;
  }
  return false;
}

void main() {
  late ShareKeyPair achieng;
  late ShareKeyPair jane;
  late ShareKeyPair brian;

  setUpAll(() async {
    achieng = await ShareKeyPair.fromSeed(_filler(32, 1));
    jane = await ShareKeyPair.fromSeed(_filler(32, 2));
    brian = await ShareKeyPair.fromSeed(_filler(32, 3));
  });

  Future<Uint8List> seal(List<int> file, {String space = _space}) =>
      sealSyncBatch(
        file,
        space: space,
        me: achieng,
        theirPublic: jane.publicKey,
      );

  Future<Uint8List?> open(
    List<int> batch, {
    ShareKeyPair? me,
    List<int>? from,
    String space = _space,
  }) => openSyncBatch(
    batch,
    space: space,
    me: me ?? jane,
    theirPublic: from ?? achieng.publicKey,
  );

  test(
    'every size step holds what fits it, and opens to the same file',
    () async {
      for (final (i, step) in syncSizeSteps.indexed) {
        final fits = step - syncBatchOverhead;
        for (final n in [if (i == 0) 0, if (i == 0) 1, fits]) {
          final file = _filler(n, i);
          final batch = await seal(file);
          expect(batch.length, step, reason: '$n bytes');
          expect(batch[0], syncBatchFormat);
          expect(isSyncBatch(batch), isTrue);
          expect(await open(batch), file, reason: '$n bytes');
        }
        // One byte more takes the next step.
        if (i + 1 < syncSizeSteps.length) {
          final batch = await seal(_filler(fits + 1, i));
          expect(batch.length, syncSizeSteps[i + 1]);
        }
      }
      expect(largestSyncFile, (1 << 20) - 37);
      expect(
        () => seal(_filler(largestSyncFile + 1)),
        throwsA(isA<ArgumentError>()),
      );
    },
  );

  test('two batches of the same file share nothing but the format', () async {
    final file = utf8.encode('the same file, sealed twice');
    final a = await seal(file);
    final b = await seal(file);
    expect(a[0], b[0]);
    // A new salt for each, so a new key and nonce: nothing else lines up.
    var same = 0;
    for (var i = 1; i < a.length; i++) {
      if (a[i] == b[i]) same++;
    }
    expect(same, lessThan(a.length ~/ 64));
    expect(await open(a), file);
    expect(await open(b), file);
  });

  test('only its recipient opens it, from its sender, in its space', () async {
    final file = utf8.encode('for Jane alone');
    final batch = await seal(file);
    expect(await open(batch), file);
    // Brian, another member, with the sender's key or his own.
    expect(await open(batch, me: brian), isNull);
    expect(await open(batch, me: brian, from: jane.publicKey), isNull);
    // Jane, told it is from someone else.
    expect(await open(batch, from: brian.publicKey), isNull);
    // The sender, as if it came back from Jane: the direction is sealed in.
    expect(await open(batch, me: achieng, from: jane.publicKey), isNull);
    // The same two members in another space.
    expect(await open(batch, space: 'made-up-space-0002-other'), isNull);
  });

  test('a change to any byte, or to its length, fails', () async {
    final batch = await seal(_filler(600));
    expect(batch.length, 1024);
    for (var i = 0; i < batch.length; i++) {
      final changed = Uint8List.fromList(batch)..[i] ^= 0x01;
      expect(await open(changed), isNull, reason: 'byte $i');
    }
    // Cut short, made longer, or moved to another step with zeros.
    expect(await open(batch.sublist(0, 1023)), isNull);
    expect(await open([...batch, 0]), isNull);
    expect(await open([...batch, ...List.filled(1024, 0)]), isNull);
    expect(await open(const []), isNull);
    // A big one: the format, the salt, the start, middle and end of the
    // ciphertext, and the tag.
    final big = await seal(_filler(300 * 1024));
    expect(big.length, 512 * 1024);
    for (final i in [
      0,
      1,
      16,
      17,
      18,
      big.length ~/ 2,
      big.length - 17,
      big.length - 16,
      big.length - 1,
    ]) {
      final changed = Uint8List.fromList(big)..[i] ^= 0x80;
      expect(await open(changed), isNull, reason: 'byte $i');
    }
    expect(await open(big), hasLength(300 * 1024));
  });

  test('follows decision 0037 to the byte, and its prefix is the associated '
      'data', () async {
    final file = utf8.encode('PCSHARE an update, as the record has it');
    final batch = await seal(file);
    final (key, nonce) = await specKeyAndNonce(
      secret: await rawX25519(jane.seed, achieng.publicKey),
      salt: batch.sublist(1, 17),
      space: _space,
      sender: achieng.publicKey,
      recipient: jane.publicKey,
    );
    Future<List<int>> decrypt(List<int> aad) => AesGcm.with256bits().decrypt(
      SecretBox(
        batch.sublist(17, batch.length - 16),
        nonce: nonce,
        mac: Mac(batch.sublist(batch.length - 16)),
      ),
      secretKey: SecretKeyData(key),
      aad: aad,
    );
    expect(await decrypt(batch.sublist(0, 17)), specPlain(file, 1024));
    // The right key and nonce, other associated data: it does not open.
    for (final aad in [
      <int>[],
      [3, ...batch.sublist(1, 17)],
      [2, ...batch.sublist(1, 16), batch[16] ^ 1],
    ]) {
      await expectLater(
        decrypt(aad),
        throwsA(isA<SecretBoxAuthenticationError>()),
      );
    }
  });

  test('opens nothing sealed with the right key under other associated '
      'data', () async {
    final secret = await rawX25519(achieng.seed, jane.publicKey);
    Future<Uint8List> forged({List<int>? aad}) => forgeSyncBatch(
      specPlain([7, 7, 7], 1024),
      secret: secret,
      space: _space,
      sender: achieng.publicKey,
      recipient: jane.publicKey,
      aad: aad,
    );
    // Made the record's way, it opens: the forging is right.
    expect(await open(await forged()), [7, 7, 7]);
    expect(await open(await forged(aad: const [])), isNull);
    expect(await open(await forged(aad: List.filled(17, 2))), isNull);
  });

  test(
    'passes over a length that runs past its end, with the right key',
    () async {
      final secret = await rawX25519(achieng.seed, jane.publicKey);
      Future<Uint8List?> withLength(int length) async => open(
        await forgeSyncBatch(
          specPlain([7, 7, 7], 1024, length: length),
          secret: secret,
          space: _space,
          sender: achieng.publicKey,
          recipient: jane.publicKey,
        ),
      );
      const room = 1024 - syncBatchOverhead;
      expect(await withLength(room), hasLength(room));
      expect(await withLength(room + 1), isNull);
      expect(await withLength(0xffffffff), isNull);
    },
  );

  test('every key of small order, and every encoding of one, is neither '
      'sealed to nor opened from', () async {
    final weak = smallOrderKeys();
    expect(weak, hasLength(14));
    for (final key in weak) {
      expect(await rawX25519(jane.seed, key), List.filled(32, 0));
      expect(await memberSecret(jane.seed, key), isNull, reason: '$key');
      await expectLater(
        sealSyncBatch([1, 2, 3], space: _space, me: achieng, theirPublic: key),
        throwsA(isA<ArgumentError>()),
        reason: '$key',
      );
      // What anyone could make for such a key: sealed with the all-zero
      // secret, the record's way.
      final forged = await forgeSyncBatch(
        specPlain([9, 9, 9], 1024),
        secret: List.filled(32, 0),
        space: _space,
        sender: key,
        recipient: jane.publicKey,
      );
      expect(await open(forged, from: key), isNull, reason: '$key');
    }
    expect(await memberSecret(jane.seed, [1, 2, 3]), isNull);
    expect(await open(await seal([1, 2, 3]), from: [1, 2, 3]), isNull);
    expect(await memberSecret(jane.seed, achieng.publicKey), hasLength(32));
  });

  test('says nothing of its file: no length, no header, no repeat of the '
      'file', () async {
    // A file with a header in clear, as a `.pcshare` file has.
    final header = utf8.encode(
      '{"space":"$_space","file":"made-up-file-0001","from":"member-achieng",'
      '"to":"member-jane","epoch":3}',
    );
    final file = [...ascii.encode('PCSHARE'), 1, ...header, ..._filler(700)];
    final batch = await seal(file);
    final length = Uint8List(4);
    ByteData.sublistView(length).setUint32(0, file.length);
    for (final needle in [
      ascii.encode('PCSHARE'),
      utf8.encode(_space),
      utf8.encode('member-achieng'),
      utf8.encode('member-jane'),
      utf8.encode('made-up-file-0001'),
      utf8.encode('epoch'),
      length,
      file.sublist(file.length - 16),
    ]) {
      expect(_contains(batch, needle), isFalse, reason: '$needle');
    }
    expect(await open(batch), file);
  });

  test("format 1 (the file's length in clear) is not a batch", () {
    final file = [...ascii.encode('PCSHARE'), 1, ..._filler(100)];
    final old = Uint8List(1024);
    ByteData.sublistView(old).setUint32(0, file.length);
    old.setRange(4, 4 + file.length, file);
    expect(old[0], 0);
    expect(isSyncBatch(old), isFalse);
    expect(isSyncBatch(file), isFalse);
  });
}
