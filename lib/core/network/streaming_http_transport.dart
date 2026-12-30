// 封装单次流式 HTTP 请求的客户端、取消信号及未领取的响应体。
import 'dart:async';

import 'package:http/http.dart' as http;

typedef HttpClientFactory = http.Client Function();

/// One POST without redirects or retries. Close to abort it at any stage.
abstract interface class StreamingHttpTransport {
  /// May return null if closed before delivering the response headers.
  Future<StreamingHttpResponseHead?> post(
    Uri url, {
    required Map<String, String> headers,
    required List<int> bodyBytes,
  });

  /// Transfers the body to the consumer once, after [post] returns headers.
  /// The consumer then owns its subscription and backpressure.
  Stream<List<int>> takeBody();

  /// Synchronously requests abort and discards any unclaimed body. Idempotent.
  void close();
}

final class StreamingHttpResponseHead {
  const StreamingHttpResponseHead({
    required this.statusCode,
    required this.headers,
    required this.contentLength,
  });

  final int statusCode;

  /// Lowercase header names so protocol consumers need no backend knowledge.
  final Map<String, String> headers;
  final int? contentLength;
}

final class PackageHttpStreamingTransport implements StreamingHttpTransport {
  PackageHttpStreamingTransport({this._clientFactory});

  final HttpClientFactory? _clientFactory;
  final _abort = Completer<void>();
  http.Client? _client;
  Stream<List<int>>? _unclaimedBody;
  bool _sent = false;
  bool _closed = false;

  @override
  Future<StreamingHttpResponseHead?> post(
    Uri url, {
    required Map<String, String> headers,
    required List<int> bodyBytes,
  }) async {
    if (_closed) return null;
    if (_sent) throw StateError('Transport only supports one request');
    _sent = true;
    final requestHeaders = Map<String, String>.of(headers);
    if (_clientFactory == null &&
        requestHeaders['Accept'] == 'text/event-stream' &&
        !requestHeaders.keys.any(
          (key) => key.toLowerCase() == 'accept-encoding',
        )) {
      // 阻止代理按 gzip 压缩块缓存 SSE 分片，确保流式增量实时送达。
      requestHeaders['Accept-Encoding'] = 'identity';
    }
    final request =
        http.AbortableRequest('POST', url, abortTrigger: _abort.future)
          ..followRedirects = false
          ..maxRedirects = 0
          ..headers.addAll(requestHeaders)
          ..bodyBytes = bodyBytes;
    final client = _clientFactory?.call() ?? http.Client();
    // The factory itself may synchronously trigger cancellation.
    if (_closed) {
      _closeClient(client);
      return null;
    }
    _client = client;
    final response = await client.send(request);
    if (_closed) {
      _discard(response.stream);
      return null;
    }
    _unclaimedBody = response.stream;
    return StreamingHttpResponseHead(
      statusCode: response.statusCode,
      headers: {
        for (final entry in response.headers.entries)
          entry.key.toLowerCase(): entry.value,
      },
      contentLength: response.contentLength,
    );
  }

  @override
  Stream<List<int>> takeBody() {
    final body = _unclaimedBody;
    if (body == null) throw StateError('Response body is unavailable');
    _unclaimedBody = null;
    return body;
  }

  @override
  void close() {
    if (_closed) return;
    _closed = true;
    final client = _client;
    _client = null;
    final body = _unclaimedBody;
    _unclaimedBody = null;
    _abort.complete();
    if (body != null) _discard(body);
    if (client != null) _closeClient(client);
  }

  static void _discard(Stream<List<int>> body) {
    try {
      final subscription = body.listen((_) {}, onError: (Object _) {});
      unawaited(
        subscription.cancel().then<void>((_) {}, onError: (Object _) {}),
      );
    } catch (_) {
      // Never read or retain a rejected or late response body.
    }
  }

  static void _closeClient(http.Client client) {
    try {
      client.close();
    } catch (_) {
      // Transport cleanup is best-effort and must not block output completion.
    }
  }
}
