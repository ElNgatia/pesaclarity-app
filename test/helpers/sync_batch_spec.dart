import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:pesaclarity/src/core/share/share_codec.dart';
import 'package:pesaclarity/src/core/share/sync_batch.dart';

// Decision 0037's batch worked out from the record alone, with none of the
// app's code but its constants and random bytes, for tests that need
// batches the app would never make.

/// The raw X25519 secret of [seed] with [theirPublic], all zeros or not.
Future<List<int>> rawX25519(List<int> seed, List<int> theirPublic) async {
  final x25519 = X25519();
  final shared = await x25519.sharedSecretKey(
    keyPair: await x25519.newKeyPairFromSeed(seed),
    remotePublicKey: SimplePublicKey(theirPublic, type: KeyPairType.x25519),
  );
  return shared.extractBytes();
}

/// The key and nonce the record gives a batch: HKDF-SHA256 over [secret],
/// salted with [salt], with "pcsync v2 batch" 0 space 0 sender recipient
/// as the info; 32 bytes of key, then 12 of nonce.
Future<(List<int>, List<int>)> specKeyAndNonce({
  required List<int> secret,
  required List<int> salt,
  required String space,
  required List<int> sender,
  required List<int> recipient,
}) async {
  final out =
      await (await Hkdf(hmac: Hmac.sha256(), outputLength: 44).deriveKey(
        secretKey: SecretKeyData(secret),
        nonce: salt,
        info: [
          ...utf8.encode('pcsync v2 batch'),
          0,
          ...utf8.encode(space),
          0,
          ...sender,
          ...recipient,
        ],
      )).extractBytes();
  return (out.sublist(0, 32), out.sublist(32));
}

/// The plaintext of a batch of [size] bytes: [length] (the file's, unless
/// given), the file, zeros.
Uint8List specPlain(List<int> file, int size, {int? length}) {
  final plain = Uint8List(size - syncBatchOverhead + 4);
  ByteData.sublistView(plain).setUint32(0, length ?? file.length);
  return plain..setRange(4, 4 + file.length, file);
}

/// [plain] sealed as a batch from [sender] to [recipient] with [secret],
/// the associated data [aad] in place of the prefix when it is given.
Future<Uint8List> forgeSyncBatch(
  List<int> plain, {
  required List<int> secret,
  required String space,
  required List<int> sender,
  required List<int> recipient,
  List<int>? aad,
}) async {
  final prefix = [syncBatchFormat, ...randomBytes(16)];
  final (key, nonce) = await specKeyAndNonce(
    secret: secret,
    salt: prefix.sublist(1),
    space: space,
    sender: sender,
    recipient: recipient,
  );
  final box = await AesGcm.with256bits().encrypt(
    plain,
    secretKey: SecretKeyData(key),
    nonce: nonce,
    aad: aad ?? prefix,
  );
  return Uint8List.fromList([...prefix, ...box.cipherText, ...box.mac.bytes]);
}

/// The X25519 keys anyone can name whose secret with every key is all
/// zeros: the points of small order, and the encodings past the field's
/// prime that come to them, each with and without the top bit set.
List<List<int>> smallOrderKeys() {
  final p = (BigInt.one << 255) - BigInt.from(19);
  final out = <List<int>>[];
  for (final u in [
    BigInt.zero,
    BigInt.one,
    BigInt.parse(
      '325606250916557431795983626356110631294008115727848805560023387167927233504',
    ),
    BigInt.parse(
      '39382357235489614581723060781553021112529911719440698176882885853963445705823',
    ),
    p - BigInt.one,
    p,
    p + BigInt.one,
  ]) {
    for (final top in [false, true]) {
      final bytes = List<int>.filled(32, 0);
      var x = u;
      for (var i = 0; i < 32; i++) {
        bytes[i] = (x & BigInt.from(0xff)).toInt();
        x >>= 8;
      }
      if (top) bytes[31] |= 0x80;
      out.add(bytes);
    }
  }
  return out;
}
