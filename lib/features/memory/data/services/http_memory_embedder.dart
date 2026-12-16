// 通过 OpenAI 兼容 /embeddings 或 Gemini embedContent 接口计算文本向量，限制批量、响应大小与时长。
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:nyx/core/storage/strict_json.dart';
import 'package:nyx/features/model_settings/domain/models/model_connection.dart';
import 'package:nyx/features/model_settings/domain/models/model_connection_validation.dart';
import 'package:nyx/features/model_settings/domain/models/model_protocol.dart';
import 'package:nyx/features/model_settings/domain/models/model_request_parameters_validation.dart';

import '../../domain/repositories/memory_embedder.dart';

final class HttpMemoryEmbedder implements MemoryEmbedder {
  HttpMemoryEmbedder({
    required this.model,
    required ModelConnection connection,
    this.clientFactory,
    Duration? timeout,
  }) : _connection = connection,
       timeout =
           timeout ??
           Duration(seconds: connection.requestTimeoutSeconds ?? 60) {
    if (connection.protocol == ModelProtocol.anthropicMessages) {
      throw const MemoryEmbeddingException('unsupported protocol');
    }
  }

  static const maxBatch = 32;
  static const maxResponseBytes = 16 * 1024 * 1024;
  static const maxDims = 8192;

  @override
  final String model;
  final ModelConnection _connection;
  final http.Client Function()? clientFactory;
  final Duration timeout;

  @override
  Future<List<List<double>>> embed(List<String> texts) async {
    if (texts.isEmpty) return const [];
    final client = clientFactory?.call() ?? http.Client();
    try {
      final result = <List<double>>[];
      for (var start = 0; start < texts.length; start += maxBatch) {
        final batch = texts.sublist(
          start,
          start + maxBatch > texts.length ? texts.length : start + maxBatch,
        );
        final vectors = await _request(client, batch).timeout(
          timeout,
          onTimeout: () => throw const MemoryEmbeddingException('timeout'),
        );
        result.addAll(vectors);
      }
      return result;
    } finally {
      client.close();
    }
  }

  Future<List<List<double>>> _request(
    http.Client client,
    List<String> texts,
  ) async {
    final connection = _connection;
    final base = ModelConnectionValidation.normalizeBaseUrl(connection.baseUrl);
    final key = ModelConnectionValidation.normalizeApiKey(connection.apiKey);
    final modelId = ModelConnectionValidation.normalizeModelId(
      connection.modelId,
    );
    final custom = ModelRequestParametersValidation.normalizeHeaders(
      connection.headers,
    );
    final gemini = connection.protocol == ModelProtocol.geminiGenerateContent;
    final Uri uri;
    final Object body;
    if (gemini) {
      final path = Uri.parse(base).path;
      final version = path.endsWith('/v1beta') || path.endsWith('/v1')
          ? ''
          : '/v1beta';
      final name = 'models/$modelId';
      if (texts.length == 1) {
        uri = Uri.parse('$base$version/$name:embedContent');
        body = {
          'model': name,
          'content': {
            'parts': [
              {'text': texts.single},
            ],
          },
        };
      } else {
        // batchEmbedContents 是 embedContent 的批量形式，请求体逐项相同。
        uri = Uri.parse('$base$version/$name:batchEmbedContents');
        body = {
          'requests': [
            for (final text in texts)
              {
                'model': name,
                'content': {
                  'parts': [
                    {'text': text},
                  ],
                },
              },
          ],
        };
      }
    } else {
      uri = Uri.parse('$base/embeddings');
      body = {'model': modelId, 'input': texts};
    }
    final request = http.Request('POST', uri)
      ..followRedirects = false
      ..headers.addAll({
        'Content-Type': 'application/json',
        'Accept': 'application/json',
        if (key.isNotEmpty)
          if (gemini) 'x-goog-api-key': key else 'Authorization': 'Bearer $key',
        for (final entry in custom.entries)
          if (entry.value.isNotEmpty) entry.key: entry.value,
      })
      ..body = jsonEncode(body);
    final response = await client.send(request);
    if (response.statusCode != 200) {
      unawaited(response.stream.drain<void>().catchError((_) {}));
      throw MemoryEmbeddingException('status ${response.statusCode}');
    }
    final bytes = await _read(response);
    final Object? decoded;
    try {
      decoded = decodeStrictJson(
        bytes,
        maxBytes: maxResponseBytes,
        maxDepth: 8,
      );
    } catch (_) {
      throw const MemoryEmbeddingException('invalid response');
    }
    final vectors = gemini ? _readGemini(decoded) : _readOpenAi(decoded);
    if (vectors.length != texts.length) {
      throw const MemoryEmbeddingException('count mismatch');
    }
    if (vectors.any((vector) => vector.length != vectors.first.length)) {
      throw const MemoryEmbeddingException('inconsistent dimensions');
    }
    return vectors;
  }

  Future<Uint8List> _read(http.StreamedResponse response) async {
    if ((response.contentLength ?? 0) > maxResponseBytes) {
      unawaited(response.stream.drain<void>().catchError((_) {}));
      throw const MemoryEmbeddingException('response too large');
    }
    final builder = BytesBuilder(copy: false);
    await for (final chunk in response.stream) {
      if (builder.length + chunk.length > maxResponseBytes) {
        throw const MemoryEmbeddingException('response too large');
      }
      builder.add(chunk);
    }
    return builder.takeBytes();
  }

  static List<List<double>> _readOpenAi(Object? decoded) {
    if (decoded case {'data': List data}) {
      final indexed = <(int, List<double>)>[];
      final seen = <int>{};
      for (final (position, item) in data.indexed) {
        if (item case {'embedding': List values}) {
          final rawIndex = item['index'];
          final index = rawIndex ?? position;
          if (index is! int ||
              index < 0 ||
              index >= data.length ||
              !seen.add(index)) {
            throw const MemoryEmbeddingException('invalid index');
          }
          indexed.add((index, _numbers(values)));
        } else {
          throw const MemoryEmbeddingException('invalid response');
        }
      }
      indexed.sort((a, b) => a.$1.compareTo(b.$1));
      return [for (final item in indexed) item.$2];
    }
    throw const MemoryEmbeddingException('invalid response');
  }

  static List<List<double>> _readGemini(Object? decoded) {
    if (decoded case {'embedding': {'values': List values}}) {
      return [_numbers(values)];
    }
    if (decoded case {'embeddings': List items}) {
      return [
        for (final item in items)
          if (item case {'values': List values})
            _numbers(values)
          else
            throw const MemoryEmbeddingException('invalid response'),
      ];
    }
    throw const MemoryEmbeddingException('invalid response');
  }

  static List<double> _numbers(List values) {
    if (values.isEmpty || values.length > maxDims) {
      throw const MemoryEmbeddingException('invalid dimensions');
    }
    return [
      for (final value in values)
        if (value is num && value.isFinite)
          value.toDouble()
        else
          throw const MemoryEmbeddingException('invalid response'),
    ];
  }
}
