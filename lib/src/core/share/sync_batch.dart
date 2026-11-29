import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

import 'share_codec.dart';

/// The sizes a sync batch is, so its length says little: 1 KiB to 1 MiB.
final List<int> syncSizeSteps = [for (var i = 0; i <= 10; i++) 1024 << i];

/// The first byte of a sealed batch. Format 1 began with the file's length
/// in clear, so its first byte was always 0.
const int syncBatchFormat = 2;

const _saltLength = 16;
const _prefixLength = 1 + _saltLength;
const _tagLength = 16;

/// What a batch holds besides the file: the format, the salt, the tag and
/// the file's length.
const int syncBatchOverhead = _prefixLength + _tagLength + 4;

/// The largest `.pcshare` file one batch holds.
final int largestSyncFile = syncSizeSteps.last - syncBatchOverhead;

final _aes = AesGcm.with256bits();
final _hkdf = Hkdf(hmac: Hmac.sha256(), outputLength: 44);

/// Opens a batch as [openSyncBatch] does.
typedef SyncBatchOpener = Future<Uint8List?> Function(
  List<int> body, {
  required String space,
  required ShareKeyPair me,
  required List<int> theirPublic,
});

/// Whether [body] has the shape of a sealed batch: exactly a size step, in
/// this format. Says nothing of whether it opens.
bool isSyncBatch(List<int> body) =>
    syncSizeSteps.contains(body.length) && body[0] == syncBatchFormat;

/// A `.pcshare` [file] sealed whole for the sync server, from [me] to the
/// member whose X25519 key is [theirPublic] (decision 0037), so the server
/// and whoever reads its storage see neither the file's length nor its
/// header.
///
/// The batch is exactly one of [syncSizeSteps]: [syncBatchFormat], a new
/// 16-byte random salt, then AES-256-GCM over the file's length (4 bytes,
/// big-endian), the file and zeros, and the 16-byte tag. The key and the
/// nonce are HKDF-SHA256 over the X25519 secret of the two members, salted
/// with the salt, with the space and both public keys, sender's first, in
/// the info; the format and the salt are the associated data. So only the
/// two members can open it, only in that space and that direction. A new
/// salt makes a new key for every batch, and each key seals one batch, so
/// its nonce is never used twice.
Future<Uint8List> sealSyncBatch(
  List<int> file, {
  required String space,
  required ShareKeyPair me,
  required List<int> theirPublic,
  Random? random,
}) async {
  if (file.length > largestSyncFile) {
    throw ArgumentError('Update too big to sync');
  }
  final size = syncSizeSteps.firstWhere(
    (s) => s >= file.length + syncBatchOverhead,
  );
  final prefix = Uint8List(_prefixLength)
    ..[0] = syncBatchFormat
    ..setRange(1, _prefixLength, randomBytes(_saltLength, random));
  final keys = await _keyAndNonce(
    me.seed,
    theirPublic,
    salt: Uint8List.sublistView(prefix, 1),
    info: _info(space, sender: me.publicKey, recipient: theirPublic),
  );
  if (keys == null) throw ArgumentError('Not a member key');
  final plain = Uint8List(size - _prefixLength - _tagLength);
  ByteData.sublistView(plain).setUint32(0, file.length);
  plain.setRange(4, 4 + file.length, file);
  final box = await _aes.encrypt(
    plain,
    secretKey: keys.$1,
    nonce: keys.$2,
    aad: prefix,
  );
  return (BytesBuilder(copy: false)
        ..add(prefix)
        ..add(box.cipherText)
        ..add(box.mac.bytes))
      .toBytes();
}

/// The `.pcshare` file in [body], when it is a batch sealed by the member
/// whose X25519 key is [theirPublic] for [me] in [space]; null when it is
/// not, or was changed in any way.
Future<Uint8List?> openSyncBatch(
  List<int> body, {
  required String space,
  required ShareKeyPair me,
  required List<int> theirPublic,
}) async {
  if (!isSyncBatch(body)) return null;
  final bytes = Uint8List.fromList(body);
  final keys = await _keyAndNonce(
    me.seed,
    theirPublic,
    salt: Uint8List.sublistView(bytes, 1, _prefixLength),
    info: _info(space, sender: theirPublic, recipient: me.publicKey),
  );
  if (keys == null) return null;
  final List<int> opened;
  try {
    opened = await _aes.decrypt(
      SecretBox(
        Uint8List.sublistView(bytes, _prefixLength, bytes.length - _tagLength),
        nonce: keys.$2,
        mac: Mac(Uint8List.sublistView(bytes, bytes.length - _tagLength)),
      ),
      secretKey: keys.$1,
      aad: Uint8List.sublistView(bytes, 0, _prefixLength),
    );
  } on SecretBoxAuthenticationError {
    return null;
  }
  final plain = Uint8List.fromList(opened);
  final length = ByteData.sublistView(plain).getUint32(0);
  if (length > plain.length - 4) return null;
  return Uint8List.sublistView(plain, 4, 4 + length);
}

List<int> _info(
  String space, {
  required List<int> sender,
  required List<int> recipient,
}) => [
  ...utf8.encode('pcsync v2 batch'),
  0,
  ...utf8.encode(space),
  0,
  ...sender,
  ...recipient,
];

/// The batch's key and nonce, or null for a key that is not a member's
/// ([memberSecret]).
Future<(SecretKey, List<int>)?> _keyAndNonce(
  List<int> mySeed,
  List<int> theirPublic, {
  required List<int> salt,
  required List<int> info,
}) async {
  final secret = await memberSecret(mySeed, theirPublic);
  if (secret == null) return null;
  final out = await (await _hkdf.deriveKey(
    secretKey: SecretKeyData(secret),
    nonce: salt,
    info: info,
  )).extractBytes();
  return (SecretKeyData(out.sublist(0, 32)), out.sublist(32));
}
