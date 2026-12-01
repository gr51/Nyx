// 验证图片附件随共享发送路径写入用户消息，支持无文字发送并按会话隔离草稿。
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';
import 'package:nyx/features/model_settings/domain/models/model_connection.dart';
import 'package:nyx/features/stories/domain/models/chat_image_attachment.dart';
import 'package:nyx/features/stories/presentation/view_models/chat_view_model.dart';

import '../../../../support/memory_chat_generation_repository.dart';
import '../../../../support/memory_chat_session_repository.dart';
import '../../../../support/memory_model_connection_repository.dart';

const _card = CharacterCard(
  id: 'a',
  name: 'A',
  description: 'A description',
  tags: [],
  openingMessage: 'Hello',
);
const _connection = ModelConnection(
  baseUrl: 'https://example.invalid/v1',
  apiKey: 'synthetic',
  modelId: 'gpt-4o',
);
ChatImageAttachment _image(String seed) => ChatImageAttachment(
  url: 'chat-media/${seed * 64}.jpg',
  width: 800,
  height: 600,
  byteLength: 1024,
);
Future<void> _tick() => Future<void>.delayed(Duration.zero);

void main() {
  late ChatViewModel model;
  late MemoryChatGenerationRepository transport;
  setUp(() async {
    transport = MemoryChatGenerationRepository();
    model = ChatViewModel(
      connections: MemoryModelConnectionRepository()..connection = _connection,
      generation: transport,
      sessions: MemoryChatSessionRepository(),
    );
    await model.ready;
    await model.selectCharacter(_card);
  });
  tearDown(() async {
    model.dispose();
    await transport.dispose();
  });

  test('image-only send persists media on the user record', () async {
    expect(model.addDraftImage(_image('a'), expectedSessionId: model.sessionId!),
      isTrue);
    expect(model.draftImages, hasLength(1));
    expect(model.send(''), isTrue);
    // 草稿在持久化接受后才清空；此时用户消息记录须已带附件。
    for (var i = 0; i < 20 && model.draftImages.isNotEmpty; i++) {
      await _tick();
    }
    expect(model.draftImages, isEmpty);
    final stream = model.currentSession!.messageStream;
    final user = stream.messages.firstWhere((row) => row.role.value == 'user');
    expect(user.mes, isEmpty);
    expect(ChatImageAttachment.fromExtra(user.extra).single.url, _image('a').url);
    final sent = transport.calls.single.messages;
    expect(sent.last.content, isEmpty);
    expect(sent.last.images.single.url, _image('a').url);
  });

  test('draft images are scoped and removal keeps text send unchanged', () {
    expect(model.addDraftImage(_image('b'), expectedSessionId: 'other'), isFalse);
    expect(model.addDraftImage(_image('b'), expectedSessionId: model.sessionId!),
      isTrue);
    model.removeDraftImage(0);
    expect(model.draftImages, isEmpty);
    expect(model.send(''), isFalse);
    model.setDraft('hello');
    expect(model.send('hello'), isTrue);
  });
}
