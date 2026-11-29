import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// A response from the server: its status and decoded JSON body, if any.
class JsonResponse {
  const JsonResponse(this.statusCode, [this.body]);

  final int statusCode;
  final Object? body;

  /// FastAPI's error `detail`, when it is a plain message.
  String? get detail {
    final value = body;
    if (value is Map && value['detail'] is String) {
      return value['detail'] as String;
    }
    return null;
  }
}

/// Sends JSON requests. Throws an error that `isConnectionError` accepts
/// (such as [SocketException], [TimeoutException] or [TlsException]) when
/// the server cannot be reached.
abstract interface class JsonTransport {
  /// Sends one request. [timeout], when given, is how long to wait for each
  /// step of this one instead of the transport's own.
  Future<JsonResponse> send(
    String method,
    Uri url, {
    Object? body,
    String? bearer,
    Map<String, String> headers = const {},
    Duration? timeout,
  });
}

/// [JsonTransport] over `dart:io`, on a [client] from `HttpClientFactory`
/// so certificate pinning applies.
class IoJsonTransport implements JsonTransport {
  IoJsonTransport({
    required this._client,
    this.timeout = const Duration(seconds: 20),
  });

  final HttpClient _client;
  final Duration timeout;

  @override
  Future<JsonResponse> send(
    String method,
    Uri url, {
    Object? body,
    String? bearer,
    Map<String, String> headers = const {},
    Duration? timeout,
  }) async {
    final wait = timeout ?? this.timeout;
    final request = await _client.openUrl(method, url).timeout(wait);
    request.followRedirects = false;
    request.headers.set(HttpHeaders.acceptHeader, 'application/json');
    if (bearer != null) {
      request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $bearer');
    }
    headers.forEach(request.headers.set);
    if (body != null) {
      request.headers.contentType = ContentType.json;
      request.add(utf8.encode(jsonEncode(body)));
    }
    final response = await request.close().timeout(wait);
    final text = await response.transform(utf8.decoder).join().timeout(wait);
    Object? decoded;
    if (text.isNotEmpty) {
      try {
        decoded = jsonDecode(text);
      } on FormatException {
        decoded = null;
      }
    }
    return JsonResponse(response.statusCode, decoded);
  }
}
