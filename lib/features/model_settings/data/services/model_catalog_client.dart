// 按模型协议显式发现目录，一次刷新内限制重定向、数据量与总时长。
import 'dart:async';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:nyx/core/storage/strict_json.dart';

import '../../domain/models/model_connection_failure.dart';
import '../../domain/models/model_connection_validation.dart';
import '../../domain/models/model_protocol.dart';
import '../../domain/models/model_request_parameters_validation.dart';
import '../../domain/repositories/model_connection_repository.dart';
import '../../domain/services/model_credential_guard.dart';

final class ModelCatalogClient {
  const ModelCatalogClient({
    this.clientFactory,
    this.requestTimeout = const Duration(seconds: 15),
  });
  static const maxResponseBytes = 1024 * 1024;
  static const maxModelIds = 512;
  static const _invalidResponse = ModelConnectionFailure(
    ModelConnectionFailureKind.invalidResponse,
  );
  static const _responseTooLarge = ModelConnectionFailure(
    ModelConnectionFailureKind.responseTooLarge,
  );
  final http.Client Function()? clientFactory;
  final Duration requestTimeout;

  Future<List<String>> fetch({
    required String baseUrl,
    required String apiKey,
    Map<String, String> headers = const {},
    ModelProtocol protocol = ModelProtocol.openAiChat,
  }) => start(
    baseUrl: baseUrl,
    apiKey: apiKey,
    headers: headers,
    protocol: protocol,
  ).result;

  ModelCatalogRequest start({
    required String baseUrl,
    required String apiKey,
    Map<String, String> headers = const {},
    ModelProtocol protocol = ModelProtocol.openAiChat,
  }) {
    final operation = _ModelCatalogRequest();
    final requestHeaders = Map<String, String>.of(headers);
    operation.result = Future<List<String>>.microtask(
      () => _fetch(operation, baseUrl, apiKey, requestHeaders, protocol),
    ).whenComplete(operation.close);
    return operation;
  }

  Future<List<String>> _fetch(
    _ModelCatalogRequest operation,
    String baseUrl,
    String apiKey,
    Map<String, String> headers,
    ModelProtocol protocol,
  ) async {
    operation.checkOpen();
    final endpoint = ModelConnectionValidation.modelsUri(
      baseUrl,
      protocol: protocol,
    );
    final key = ModelConnectionValidation.normalizeApiKey(apiKey);
    final normalizedHeaders = ModelRequestParametersValidation.normalizeHeaders(
      headers,
    );
    final authHeaders = switch (protocol) {
      ModelProtocol.openAiChat => {
        if (key.isNotEmpty) 'Authorization': 'Bearer $key',
      },
      ModelProtocol.anthropicMessages => {
        'anthropic-version': '2023-06-01',
        if (key.isNotEmpty) 'x-api-key': key,
      },
      ModelProtocol.geminiGenerateContent => {
        if (key.isNotEmpty) 'x-goog-api-key': key,
      },
    };
    try {
      final client = clientFactory?.call() ?? http.Client();
      operation.attachClient(client);
      final pages = _fetchPages(
        client,
        endpoint,
        protocol,
        operation,
        {
          'Accept': 'application/json',
          ...authHeaders,
          // 空值不覆盖默认鉴权。
          for (final entry in normalizedHeaders.entries)
            if (entry.value.isNotEmpty) entry.key: entry.value,
        },
        ModelCredentialGuard.variants([key, ...normalizedHeaders.values]),
      );
      return await operation.wait(pages).timeout(
        requestTimeout,
        onTimeout: () {
          operation.close();
          throw const ModelConnectionFailure(
            ModelConnectionFailureKind.timeout,
          );
        },
      );
    } on ModelConnectionFailure {
      rethrow;
    } catch (_) {
      throw const ModelConnectionFailure(ModelConnectionFailureKind.request);
    } finally {
      operation.close();
    }
  }

  Future<List<String>> _fetchPages(
    http.Client client,
    Uri endpoint,
    ModelProtocol protocol,
    _ModelCatalogRequest operation,
    Map<String, String> headers,
    Set<String> credentials,
  ) async {
    final ids = <String>{};
    final cursors = <String>{};
    var url = endpoint;
    var bytesLeft = maxResponseBytes;
    var entriesLeft = maxModelIds;
    while (true) {
      operation.checkOpen();
      final request = http.AbortableRequest(
        'GET',
        url,
        abortTrigger: operation.aborted,
      )
        ..followRedirects = false
        ..maxRedirects = 0
        ..headers.addAll(headers);
      final bytes = await _readPage(client, request, bytesLeft, operation);
      operation.checkOpen();
      bytesLeft -= bytes.length;
      final page = _decodePage(bytes);
      final entries = page[
        protocol == ModelProtocol.geminiGenerateContent ? 'models' : 'data'
      ];
      if (entries is! List) throw _invalidResponse;
      if (entries.length > entriesLeft) throw _responseTooLarge;
      entriesLeft -= entries.length;
      var skippedInvalid = false;
      for (final entry in entries) {
        final id = _readId(entry, protocol);
        if (id == null) continue;
        if (credentials.any(id.contains)) {
          throw _invalidResponse;
        }
        try {
          if (ModelConnectionValidation.normalizeModelId(id) != id) {
            skippedInvalid = true;
            continue;
          }
        } on ModelConnectionFailure {
          skippedInvalid = true;
          continue;
        }
        ids.add(id);
      }
      if (ids.isEmpty && skippedInvalid) {
        throw _invalidResponse;
      }
      final next = _nextPage(page, protocol);
      if (next == null) return List.unmodifiable(ids.toList()..sort());
      final (parameter, cursor) = next;
      // 不接受上游分页 URL，也不把回显凭据带入查询参数。
      if (!cursors.add(cursor) || credentials.any(cursor.contains)) {
        throw _invalidResponse;
      }
      url = endpoint.replace(queryParameters: {parameter: cursor});
    }
  }

  Future<Uint8List> _readPage(
    http.Client client,
    http.BaseRequest request,
    int bytesLeft,
    _ModelCatalogRequest operation,
  ) async {
    final response = await client.send(request);
    if (operation.closed) {
      _ModelCatalogRequest.discard(response.stream);
      operation.checkOpen();
    }
    final failure = switch (response.statusCode) {
      401 || 403 => ModelConnectionFailureKind.authentication,
      404 => ModelConnectionFailureKind.modelsNotFound,
      429 => ModelConnectionFailureKind.rateLimited,
      >= 300 && < 400 => ModelConnectionFailureKind.redirect,
      200 => null,
      _ => ModelConnectionFailureKind.request,
    };
    if (failure != null || (response.contentLength ?? 0) > bytesLeft) {
      _ModelCatalogRequest.discard(response.stream);
      throw failure == null ? _responseTooLarge : ModelConnectionFailure(failure);
    }
    final body = StreamIterator(response.stream);
    operation.body = body;
    final bytes = BytesBuilder(copy: false);
    try {
      while (await body.moveNext()) {
        operation.checkOpen();
        final chunk = body.current;
        if (chunk.length > bytesLeft - bytes.length) throw _responseTooLarge;
        bytes.add(chunk);
      }
      operation.checkOpen();
      return bytes.takeBytes();
    } finally {
      operation.body = null;
      _ModelCatalogRequest.cancelBody(body);
    }
  }

  Map<String, Object?> _decodePage(Uint8List bytes) {
    try {
      final decoded = decodeStrictJson(bytes, maxBytes: maxResponseBytes);
      if (decoded is Map<String, Object?>) return decoded;
    } catch (_) {
      // 解码错误可能含上游正文，不直接返回给界面。
    }
    throw _invalidResponse;
  }

  String? _readId(Object? entry, ModelProtocol protocol) {
    if (protocol == ModelProtocol.geminiGenerateContent) {
      if (entry case {
        'name': String name,
        'supportedGenerationMethods': List methods,
      } when name.startsWith('models/')) {
        return methods.contains('generateContent')
            ? name.substring('models/'.length)
            : null;
      }
    } else if (entry case {'id': String id}) {
      return id;
    }
    throw _invalidResponse;
  }

  (String, String)? _nextPage(
    Map<String, Object?> page,
    ModelProtocol protocol,
  ) => switch (protocol) {
    ModelProtocol.openAiChat => null,
    ModelProtocol.anthropicMessages => switch (page) {
      {'has_more': false} => null,
      {'has_more': true, 'last_id': String id} when id.isNotEmpty =>
        ('after_id', id),
      _ => throw _invalidResponse,
    },
    ModelProtocol.geminiGenerateContent => switch (page['nextPageToken']) {
      null || '' => null,
      String token => ('pageToken', token),
      _ => throw _invalidResponse,
    },
  };
}

/// 每次刷新独占客户端、取消信号与当前响应体，避免取消波及其他消费者。
final class _ModelCatalogRequest implements ModelCatalogRequest {
  final _abort = Completer<void>();
  http.Client? _client;
  StreamIterator<List<int>>? body;
  bool closed = false;
  late final Future<Never> _cancelled = () {
    final future = aborted.then<Never>((_) {
      throw const ModelConnectionFailure(ModelConnectionFailureKind.request);
    });
    // 正常刷新结束调用 close() 时 _abort 会完成；挂载静默错误兜底，避免无监听者时产生未处理异步异常。
    unawaited(future.then<void>((_) {}, onError: (Object _) {}));
    return future;
  }();

  @override
  late final Future<List<String>> result;

  Future<void> get aborted => _abort.future;

  void checkOpen() {
    if (closed) {
      throw const ModelConnectionFailure(ModelConnectionFailureKind.request);
    }
  }

  void attachClient(http.Client client) {
    if (closed) {
      _closeClient(client);
      checkOpen();
    }
    _client = client;
  }

  Future<T> wait<T>(Future<T> pending) => Future.any<T>([pending, _cancelled]);

  @override
  void close() {
    if (closed) return;
    closed = true;
    _abort.complete();
    final currentBody = body;
    body = null;
    if (currentBody != null) cancelBody(currentBody);
    final client = _client;
    _client = null;
    if (client != null) _closeClient(client);
  }

  static void cancelBody(StreamIterator<List<int>> body) {
    try {
      unawaited(body.cancel().then<void>((_) {}, onError: (Object _) {}));
    } catch (_) {
      // 清理失败不泄露底层请求、凭据或响应诊断。
    }
  }

  static void discard(Stream<List<int>> stream) {
    try {
      final subscription = stream.listen((_) {}, onError: (Object _) {});
      unawaited(
        subscription.cancel().then<void>((_) {}, onError: (Object _) {}),
      );
    } catch (_) {
      // 拒绝或迟到的正文仅取消，不读取或保留内容。
    }
  }

  static void _closeClient(http.Client client) {
    try {
      client.close();
    } catch (_) {
      // 清理异常不得透出含凭据的请求诊断。
    }
  }
}
