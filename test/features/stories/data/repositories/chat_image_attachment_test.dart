// 验证私有图片压缩、请求预算、协议转换和发送链路。
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:nyx/domain/models/sampling_parameters.dart';
import 'package:nyx/features/model_settings/domain/models/model_connection.dart';
import 'package:nyx/features/model_settings/domain/models/model_protocol.dart';
import 'package:nyx/features/stories/data/repositories/local_chat_image_repository.dart';
import 'package:nyx/features/stories/data/services/chat_session_mapper.dart';
import 'package:nyx/features/stories/data/services/native_chat_protocol_codec.dart';
import 'package:nyx/features/stories/domain/models/chat_failure.dart';
import 'package:nyx/features/stories/domain/models/chat_image_attachment.dart';
import 'package:nyx/features/stories/domain/models/chat_message.dart';
import 'package:nyx/features/stories/domain/services/chat_image_token_estimator.dart';
import 'package:nyx/features/stories/domain/services/chat_request_byte_estimator.dart';

const _connection = ModelConnection(baseUrl: 'https://example.invalid/v1',
  apiKey: 'synthetic', modelId: 'gpt-4o');
ChatImageAttachment _image({int width = 1024, int height = 1024}) =>
    ChatImageAttachment(url: 'chat-media/${'a' * 64}.jpg', width: width,
      height: height, byteLength: 3, base64: 'AQID');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;
  late LocalChatImageRepository images;
  setUp(() async {
    directory = await Directory.systemTemp.createTemp('nyx-image-test-');
    images = LocalChatImageRepository(documentsDirectory: () async => directory);
  });
  tearDown(() async => directory.delete(recursive: true));

  test('JPEG preparation bounds the long edge and preserves aspect ratio', () async {
    final source = img.Image(width: 2048, height: 1024, numChannels: 4);
    final image = await images.prepare(img.encodePng(source));
    expect((image.width, image.height), (1568, 784));
    expect(image.base64, isNull);
    final stored = await images.read(image);
    expect(stored.take(2), [255, 216]);
    expect(img.decodeJpg(stored)!.width, 1568);
    expect(image.metadata.keys, containsAll(['url', 'width', 'height', 'bytes']));
    expect(jsonEncode(image.metadata), isNot(contains('base64')));
    expect(image.toString(), isNot(contains(image.url)));
  });

  test('invalid bytes and path traversal references are rejected', () async {
    await expectLater(images.prepare(Uint8List.fromList([1, 2, 3])),
      throwsA(isA<ChatFailure>()));
    expect(ChatImageAttachment.fromExtra({'media': [
      {..._image().metadata, 'url': '../secrets.jpg'},
    ]}), isEmpty);
    await expectLater(images.read(const ChatImageAttachment(url: '../secrets.jpg',
      width: 1, height: 1, byteLength: 1)), throwsA(isA<ChatFailure>()));
  });

  test('multi-image payload is recompressed below the whole-body budget', () async {
    final source = img.Image(width: 1100, height: 900);
    final random = Random(7);
    for (final pixel in source) {
      pixel.setRgb(random.nextInt(256), random.nextInt(256), random.nextInt(256));
    }
    final image = await images.prepare(img.encodeJpg(source, quality: 95));
    final messages = [ChatMessage(role: ChatMessageRole.user,
      content: 'compare', images: [image, image])];
    final ceiling = (image.base64Length * 1.2).round();
    final fitted = await images.fitRequest(messages,
      fits: (candidate) => estimateChatRequestBytes(candidate) < ceiling);
    expect(fitted.single.images, hasLength(2));
    expect(fitted.single.images.first.byteLength, lessThan(image.byteLength));
    expect(estimateChatRequestBytes(fitted), lessThan(ceiling));
    final body = NativeChatProtocolCodec.encode(connection: _connection,
      messages: fitted, sampling: const SamplingParameters(), maxTokens: 1024);
    expect(body.length, lessThan(ceiling));
    expect((await images.read(image)).length, image.byteLength);
    await expectLater(images.fitRequest(messages, fits: (_) => false),
      throwsA(isA<ChatFailure>().having((e) => e.kind, 'kind', ChatFailureKind.imageTooLarge)));
  });

  test('native providers map text and JPEG to their own content blocks', () {
    final message = ChatMessage(role: ChatMessageRole.user,
      content: 'look', images: [_image()]);
    Map body(ModelProtocol protocol) => jsonDecode(utf8.decode(
      NativeChatProtocolCodec.encode(connection: ModelConnection(
        baseUrl: 'https://example.invalid', apiKey: 'synthetic', modelId: 'test',
        protocol: protocol), messages: [message],
        sampling: const SamplingParameters(), maxTokens: 1024))) as Map;
    final openAi = body(ModelProtocol.openAiChat);
    expect(openAi['messages'][0]['content'][1], {
      'type': 'image_url', 'image_url': {'url': 'data:image/jpeg;base64,AQID', 'detail': 'high'},
    });
    final anthropic = body(ModelProtocol.anthropicMessages);
    expect(anthropic['messages'][0]['content'][1]['source'], {
      'type': 'base64', 'media_type': 'image/jpeg', 'data': 'AQID',
    });
    final gemini = body(ModelProtocol.geminiGenerateContent);
    expect(gemini['contents'][0]['parts'][1], {
      'inline_data': {'mime_type': 'image/jpeg', 'data': 'AQID'},
    });
  });

  test('OpenAI high-detail estimate follows tile rules without upscaling', () {
    expect(estimateOpenAiImageTokens(512, 512, modelId: 'gpt-4o'), 255);
    expect(estimateOpenAiImageTokens(1024, 1024, modelId: 'gpt-4o'), 765);
    expect(estimateOpenAiImageTokens(1024, 1024, modelId: 'gpt-4o-mini'), 25501);
  });
}
