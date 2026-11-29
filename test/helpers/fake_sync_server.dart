import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pesaclarity/src/core/share/share_codec.dart';
import 'package:pesaclarity/src/core/share/sync_batch.dart';

String _b64(List<int> b) => base64Url.encode(b).replaceAll('=', '');

/// The sync server's rules for one space, in memory: signed requests,
/// members, batches of a size step by cursor (never opened), read-only
/// when the licence is out and renewal. Cursors start at [firstCursor], a
/// large number as on the real server, and a cursor the space never gave
/// out starts the pull again from the beginning.
class FakeSyncServer {
  FakeSyncServer({this.firstCursor = 140737488367673})
    : lastCursor = firstCursor;

  final int firstCursor;
  int lastCursor;
  final members = <String>{};
  final batches = <Map<String, Object?>>[];
  final nonces = <String>{};
  bool readOnly = false;

  /// Licences a renewal is accepted with.
  final licences = <String>{};

  /// What was asked, in order, as the method and the end of the path:
  /// `POST batches`, `PUT members/a-key`, `PUT licence`, `GET
  /// batches?since=0`.
  final calls = <String>[];

  /// Answers a request in place of the server, when it returns one.
  http.Response? Function(http.Request request)? instead;

  late final client = MockClient(_handle);

  /// Puts [bytes] on the server as a batch from [from], exactly as given:
  /// what a member with their own client could push.
  void put(String from, List<int> bytes, {String? to, String? id}) {
    lastCursor++;
    batches.add({
      'cursor': lastCursor,
      'id': id ?? 'put-${batches.length}-0000000000',
      'from': from,
      'to': to,
      'at': 0,
      'data': _b64(bytes),
    });
  }

  Future<http.Response> _handle(http.Request r) async {
    final key = r.headers['x-pc-key']!;
    final hash = _b64((await Sha256().hash(r.bodyBytes)).bytes);
    final path = r.url.hasQuery ? '${r.url.path}?${r.url.query}' : r.url.path;
    final message = [
      'pcsync v1',
      r.method,
      path,
      r.headers['x-pc-time'],
      r.headers['x-pc-nonce'],
      hash,
    ].join('\n');
    final ok = await ShareSigner.verify(
      base64Url.decode(base64Url.normalize(key)),
      message,
      base64Url.normalize(r.headers['x-pc-sig']!),
    );
    if (!ok || !nonces.add(r.headers['x-pc-nonce']!)) {
      return _err(401, 'unauthorized');
    }
    final tail = r.url.pathSegments.skip(3).join('/');
    calls.add('${r.method} $tail${r.url.hasQuery ? '?${r.url.query}' : ''}');
    final swapped = instead?.call(r);
    if (swapped != null) return swapped;
    if (r.method == 'POST' && tail.isEmpty) {
      // The owner makes the space: it is there already after the first.
      return members.add(key)
          ? _ok({'space': 'made'}, 201)
          : _err(409, 'exists');
    }
    if (!members.contains(key)) return _err(403, 'not_member');

    if (tail.startsWith('members/')) {
      final member = tail.substring('members/'.length);
      if (r.method == 'DELETE') {
        members.remove(member);
        return _ok({'removed': true});
      }
      if (members.contains(member)) return _ok({'added': false});
      if (readOnly) return _err(403, 'read_only');
      members.add(member);
      return _ok({'added': true, 'cursor': lastCursor}, 201);
    }
    if (r.method == 'PUT' && tail == 'licence') {
      final licence = (jsonDecode(r.body) as Map)['licence'];
      if (!licences.contains(licence)) return _err(402, 'licence_expired');
      readOnly = false;
      return _ok({'validUntil': 1});
    }
    if (r.method == 'POST' && tail == 'batches') {
      if (readOnly) return _err(403, 'read_only');
      final to = r.headers['x-pc-to'];
      if (to != null && !members.contains(to)) {
        return _err(400, 'bad_recipient');
      }
      if (!syncSizeSteps.contains(r.bodyBytes.length)) {
        return _err(400, 'not_padded');
      }
      final id = r.headers['x-pc-batch']!;
      final existing = batches.where((b) => b['id'] == id).firstOrNull;
      if (existing != null) {
        return _ok({'cursor': existing['cursor'], 'duplicate': true});
      }
      put(key, r.bodyBytes, to: to, id: id);
      return _ok({'cursor': lastCursor, 'duplicate': false}, 201);
    }
    if (r.method == 'GET' && tail == 'batches') {
      var since = int.parse(r.url.queryParameters['since']!);
      // Not a cursor of this space: the pull starts from the beginning.
      if (since != 0 && (since < firstCursor || since > lastCursor)) since = 0;
      final mine = [
        for (final b in batches)
          if ((b['cursor']! as int) > since &&
              b['from'] != key &&
              (b['to'] == null || b['to'] == key))
            b,
      ];
      return _ok({
        'batches': mine,
        'next': lastCursor,
        'more': false,
        'readOnly': readOnly,
      });
    }
    return _err(404, 'not_found');
  }

  http.Response _ok(Object body, [int status = 200]) =>
      http.Response(jsonEncode(body), status);
  http.Response _err(int status, String code) =>
      http.Response(jsonEncode({'error': code}), status);
}

/// Answers for [FakeSyncServer.instead]: the server's `{"error": code}`,
/// and a 200 with [body].
http.Response syncError(int status, String code) =>
    http.Response(jsonEncode({'error': code}), status);

http.Response syncAnswer(Object body) => http.Response(jsonEncode(body), 200);
