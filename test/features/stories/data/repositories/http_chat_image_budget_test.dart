// 验证图片在发送前按整包字节上限降质，无法容下时以“图片过大”拒绝且不发请求。
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:image/image.dart' as img;
import 'package:nyx/features/model_settings/domain/models/model_connection.dart';
import 'package:nyx/features/model_settings/domain/models/model_protocol.dart';
import 'package:nyx/features/stories/data/repositories/http_chat_generation_repository.dart';
import 'package:nyx/features/stories/data/repositories/local_chat_image_repository.dart';
import 'package:nyx/features/stories/domain/models/chat_failure.dart';
import 'package:nyx/features/stories/domain/models/chat_generation_event.dart';
import 'package:nyx/features/stories/domain/models/chat_image_attachment.dart';
import 'package:nyx/features/stories/domain/models/chat_message.dart';

const _connection = ModelConnection(
  baseUrl: 'https://example.invalid/v1',
  apiKey: 'synthetic',
  modelId: 'gpt-4o',
);

void main() {
  late Directory directory;
  late LocalChatImageRepository images;
  setUp(() async {
    directory = await Directory.systemTemp.createTemp('nyx-http-image-');
    images = LocalChatImageRepository(documentsDirectory: () async => directory);
  });
  tearDown(() async => directory.delete(recursive: true));

  Future<ChatImageAttachment> noisyImage() async {
    final source = img.Image(width: 1100, height: 900);
    for (var y = 0; y < source.height; y++) {
      for (var x = 0; x < source.width; x++) {
        source.setPixelRgb(x, y, (x * 7) % 256, (y * 5) % 256, (x + y) % 256);
      }
    }
    return images.prepare(img.encodeJpg(source, quality: 95));
  }

  Future<({List<int>? body, List<Object> errors})> send(
    ChatImageAttachment image, {
    required int maxRequestBytes,
  }) async {
    List<int>? body;
    final client = _Client((request) async {
      body = (request as http.Request).bodyBytes;
      return http.StreamedResponse(
        Stream.value(utf8.encode(
          'data: {"choices":[{"delta":{"content":"ok"},"finish_reason":"stop"}]}\n\n',
        )),
        200,
        headers: {'content-type': 'text/event-stream'},
      );
    });
    final generation = HttpChatGenerationRepository(
      clientFactory: () => client,
      images: images,
      maxRequestBytes: maxRequestBytes,
      maxResponseBytes: 64 * 1024,
    ).generate(
      connection: _connection,
      messages: [
        ChatMessage(role: ChatMessageRole.user, content: 'look', images: [image]),
      ],
    );
    final errors = <Object>[];
    final done = Completer<void>();
    generation.events.listen((_) {}, onError: (Object error) => errors.add(error),
      onDone: () {
        if (!done.isCompleted) done.complete();
      });
    await done.future.timeout(const Duration(seconds: 10));
    return (body: body, errors: errors);
  }

  test('encoded body with one image stays inside the configured ceiling', () async {
    final image = await noisyImage();
    final result = await send(image, maxRequestBytes: 300 * 1024);
    expect(result.errors, isEmpty);
    final body = result.body!;
    expect(body.length, lessThanOrEqualTo(300 * 1024));
    final decoded = jsonDecode(utf8.decode(body)) as Map;
    final content = (decoded['messages'] as List).single['content'] as List;
    final url = (content.last['image_url'] as Map)['url'] as String;
    final payload = base64Decode(url.split(',').last);
    expect(payload.length, lessThan(image.byteLength));
    expect(img.decodeJpg(payload), isNotNull);
  });

  test('a ceiling that cannot hold the image refuses without sending', () async {
    final image = await noisyImage();
    final result = await send(image, maxRequestBytes: 8 * 1024);
    expect(result.body, isNull);
    expect(
      result.errors.single,
      isA<ChatFailure>().having((e) => e.kind, 'kind', ChatFailureKind.imageTooLarge),
    );
  });
}

final class _Client extends http.BaseClient {
  _Client(this.respond);
  final Future<http.StreamedResponse> Function(http.BaseRequest) respond;
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) => respond(request);
  @override
  void close() {}
}
