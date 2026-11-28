// 仅在显式请求时发现真实模型目录，保留路径并限制重定向、响应大小与总时长。
import 'dart:async';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:nyx/core/storage/strict_json.dart';

import '../../domain/models/model_connection_failure.dart';
import '../../domain/models/model_connection_validation.dart';
import '../../domain/models/model_request_parameters_validation.dart';
import '../../domain/services/model_credential_guard.dart';

final class ModelCatalogClient {
  const ModelCatalogClient({
    this.clientFactory,
    this.requestTimeout = const Duration(seconds: 15),
  });
  static const maxResponseBytes = 1024 * 1024;
  static const maxModelIds = 512;
  final http.Client Function()? clientFactory;
  final Duration requestTimeout;

  Future<List<String>> fetch({
    required String baseUrl,
    required String apiKey,
    Map<String, String> headers = const {},
  }) async {
    final endpoint = ModelConnectionValidation.modelsUri(baseUrl);
    final key = ModelConnectionValidation.normalizeApiKey(apiKey);
    final normalizedHeaders = ModelRequestParametersValidation.normalizeHeaders(
      headers,
    );
    final abort = Completer<void>();
    final request =
        http.AbortableRequest('GET', endpoint, abortTrigger: abort.future)
          ..followRedirects = false
          ..maxRedirects = 0
          ..headers['Accept'] = 'application/json';
    if (key.isNotEmpty) {
      request.headers['Authorization'] = 'Bearer $key';
    }
    // Empty values are unfilled credentials: omit them and preserve default
    // Bearer authorization. Nonempty custom values still override it.
    request.headers.addAll({
      for (final entry in normalizedHeaders.entries)
        if (entry.value.isNotEmpty) entry.key: entry.value,
    });
    http.Client? client;
    try {
      client = clientFactory?.call() ?? http.Client();
      return await _request(client, request, [
        key,
        ...normalizedHeaders.values,
      ]).timeout(
        requestTimeout,
        onTimeout: () {
          if (!abort.isCompleted) abort.complete();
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
      if (!abort.isCompleted) abort.complete();
      try {
        client?.close();
      } catch (_) {
        // Cleanup must not expose diagnostics containing request credentials.
      }
    }
  }

  Future<List<String>> _request(
    http.Client client,
    http.BaseRequest request,
    List<String> credentials,
  ) async {
    final response = await client.send(request);
    final failure = switch (response.statusCode) {
      401 || 403 => ModelConnectionFailureKind.authentication,
      404 => ModelConnectionFailureKind.modelsNotFound,
      429 => ModelConnectionFailureKind.rateLimited,
      >= 300 && < 400 => ModelConnectionFailureKind.redirect,
      200 => null,
      _ => ModelConnectionFailureKind.request,
    };
    if (failure != null || (response.contentLength ?? 0) > maxResponseBytes) {
      await response.stream.listen((_) {}, onError: (_) {}).cancel();
      throw ModelConnectionFailure(
        failure ?? ModelConnectionFailureKind.responseTooLarge,
      );
    }
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in response.stream) {
      if (chunk.length > maxResponseBytes - bytes.length) {
        throw const ModelConnectionFailure(
          ModelConnectionFailureKind.responseTooLarge,
        );
      }
      bytes.add(chunk);
    }
    return _parse(bytes.takeBytes(), ModelCredentialGuard.variants(credentials));
  }

  List<String> _parse(Uint8List bytes, Set<String> credentials) {
    try {
      final decoded = decodeStrictJson(bytes, maxBytes: maxResponseBytes);
      if (decoded case {'data': List entries}) {
        if (entries.length > maxModelIds) {
          throw const ModelConnectionFailure(
            ModelConnectionFailureKind.responseTooLarge,
          );
        }
        final ids = <String>{};
        for (final entry in entries) {
          if (entry case {'id': String id}) {
            if (ModelConnectionValidation.normalizeModelId(id) != id ||
                credentials.any(
                  (secret) => secret.isNotEmpty && id.contains(secret),
                )) {
              throw const ModelConnectionFailure(
                ModelConnectionFailureKind.invalidResponse,
              );
            }
            ids.add(id);
          } else {
            throw const ModelConnectionFailure(
              ModelConnectionFailureKind.invalidResponse,
            );
          }
        }
        return List.unmodifiable(ids.toList()..sort());
      }
    } on ModelConnectionFailure catch (error) {
      if (error.kind == ModelConnectionFailureKind.responseTooLarge) rethrow;
    } catch (_) {
      // Ignore all parser diagnostics; they may contain the server response.
    }
    throw const ModelConnectionFailure(
      ModelConnectionFailureKind.invalidResponse,
    );
  }
}
