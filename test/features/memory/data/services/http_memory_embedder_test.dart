// 用 fake HTTP client 验证 OpenAI 与 Gemini embedding 请求、返回解析及异常响应保护。
import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nyx/features/memory/data/services/http_memory_embedder.dart';
import 'package:nyx/features/memory/domain/repositories/memory_embedder.dart';
import 'package:nyx/features/model_settings/domain/models/model_connection.dart';
import 'package:nyx/features/model_settings/domain/models/model_protocol.dart';

HttpMemoryEmbedder embedder(
  Future<http.Response> Function(http.Request) handler, {
  ModelProtocol protocol = ModelProtocol.openAiChat,
  String baseUrl = 'https://example.invalid/v1',
  Duration? timeout,
}) => HttpMemoryEmbedder(
  model: 'synthetic/embedding-model',
  connection: ModelConnection(
    baseUrl: baseUrl,
    apiKey: 'fake-api-key',
    modelId: 'embedding-model',
    protocol: protocol,
  ),
  clientFactory: () => MockClient(handler),
  timeout: timeout,
);

http.Response jsonResponse(Object value) =>
    http.Response(jsonEncode(value), 200);

void main() {
  test('OpenAI 发送 embeddings 请求并按 index 还原乱序返回', () async {
    final encoder = embedder((request) async {
      expect(request.url.toString(), 'https://example.invalid/v1/embeddings');
      expect(request.headers['Authorization'], 'Bearer fake-api-key');
      expect(jsonDecode(request.body), {
        'model': 'embedding-model',
        'input': ['一', '二'],
      });
      expect(request.followRedirects, isFalse);
      return jsonResponse({
        'data': [
          {
            'index': 1,
            'embedding': [0, 1],
          },
          {
            'index': 0,
            'embedding': [1, 0],
          },
        ],
      });
    });
    expect(await encoder.embed(['一', '二']), [
      [1.0, 0.0],
      [0.0, 1.0],
    ]);
  });

  test('OpenAI 无 index 时保留响应顺序', () async {
    final encoder = embedder(
      (_) async => jsonResponse({
        'data': [
          {
            'embedding': [1, 2],
          },
        ],
      }),
    );
    expect(await encoder.embed(['正文']), [
      [1.0, 2.0],
    ]);
  });

  test('Gemini 单文本解析 embedding.values 并使用 embedContent', () async {
    final encoder = embedder(
      (request) async {
        expect(request.url.path, '/v1beta/models/embedding-model:embedContent');
        expect(request.headers['x-goog-api-key'], 'fake-api-key');
        final body = jsonDecode(request.body) as Map;
        expect(body['content'], {
          'parts': [
            {'text': '正文'},
          ],
        });
        return jsonResponse({
          'embedding': {
            'values': [.5, -.25],
          },
        });
      },
      protocol: ModelProtocol.geminiGenerateContent,
      baseUrl: 'https://example.invalid',
    );
    expect(await encoder.embed(['正文']), [
      [.5, -.25],
    ]);
  });

  test('Gemini 批量使用 batchEmbedContents 并解析 embeddings', () async {
    final encoder = embedder(
      (request) async {
        expect(
          request.url.path,
          '/v1beta/models/embedding-model:batchEmbedContents',
        );
        expect((jsonDecode(request.body) as Map)['requests'], hasLength(2));
        return jsonResponse({
          'embeddings': [
            {
              'values': [1, 0],
            },
            {
              'values': [0, 1],
            },
          ],
        });
      },
      protocol: ModelProtocol.geminiGenerateContent,
      baseUrl: 'https://example.invalid/v1beta',
    );
    expect(await encoder.embed(['一', '二']), [
      [1.0, 0.0],
      [0.0, 1.0],
    ]);
  });

  test('超过批量上限拆分请求且保持输入输出数量', () async {
    final batchSizes = <int>[];
    final encoder = embedder((request) async {
      final input = (jsonDecode(request.body) as Map)['input'] as List;
      batchSizes.add(input.length);
      return jsonResponse({
        'data': [
          for (var i = 0; i < input.length; i++)
            {
              'index': i,
              'embedding': [1, 0],
            },
        ],
      });
    });
    expect(await encoder.embed(List.filled(33, '合成文本')), hasLength(33));
    expect(batchSizes, [32, 1]);
  });

  test('空输入不创建网络请求', () async {
    final encoder = embedder((_) async => throw StateError('不应调用'));
    expect(await encoder.embed([]), isEmpty);
  });

  test('拒绝响应数量不匹配、重复 index 和越界 index', () async {
    for (final data in [
      [],
      [
        {
          'index': 0,
          'embedding': [1],
        },
        {
          'index': 0,
          'embedding': [2],
        },
      ],
      [
        {
          'index': -1,
          'embedding': [1],
        },
        {
          'index': 1,
          'embedding': [2],
        },
      ],
    ]) {
      final encoder = embedder((_) async => jsonResponse({'data': data}));
      await expectLater(
        encoder.embed(['一', '二']),
        throwsA(isA<MemoryEmbeddingException>()),
      );
    }
  });

  test('拒绝无正文向量、非数字向量和批内维度不一致', () async {
    for (final data in [
      [
        {'embedding': []},
      ],
      [
        {
          'embedding': ['not-number'],
        },
      ],
      [
        {
          'embedding': [1],
        },
        {
          'embedding': [1, 2],
        },
      ],
    ]) {
      final encoder = embedder((_) async => jsonResponse({'data': data}));
      await expectLater(
        encoder.embed(List.filled(data.length, '正文')),
        throwsA(isA<MemoryEmbeddingException>()),
      );
    }
  });

  test('非 200 与错误 JSON 转为 embedding 异常', () async {
    for (final response in [
      http.Response('denied', 401),
      http.Response('{', 200),
    ]) {
      final encoder = embedder((_) async => response);
      await expectLater(
        encoder.embed(['正文']),
        throwsA(isA<MemoryEmbeddingException>()),
      );
    }
  });

  test('超时转为 embedding 异常，不等待迟到响应', () async {
    final pending = Completer<http.Response>();
    final encoder = embedder(
      (_) => pending.future,
      timeout: const Duration(milliseconds: 5),
    );
    await expectLater(
      encoder.embed(['正文']),
      throwsA(isA<MemoryEmbeddingException>()),
    );
    pending.complete(
      jsonResponse({
        'data': [
          {
            'embedding': [1, 0],
          },
        ],
      }),
    );
  });

  test('不支持 Anthropic 协议时不发请求', () {
    expect(
      () => embedder(
        (_) async => throw StateError('不应调用'),
        protocol: ModelProtocol.anthropicMessages,
      ),
      throwsA(isA<MemoryEmbeddingException>()),
    );
  });
}
