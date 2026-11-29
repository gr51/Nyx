// 验证进入卡片前的会话授权，以及不可显示文档的楼层内错误。
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';
import 'package:nyx/features/model_settings/domain/models/model_connection.dart';
import 'package:nyx/features/stories/presentation/view_models/chat_view_model.dart';
import 'package:nyx/features/stories/presentation/view_models/chat_display_text.dart';
import 'package:nyx/features/stories/presentation/widgets/chat_compatibility_surface.dart';
import 'package:nyx/features/stories/presentation/widgets/chat_markdown_body.dart';

import '../../../../support/memory_chat_generation_repository.dart';
import '../../../../support/memory_chat_session_repository.dart';
import '../../../../support/memory_model_connection_repository.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late MemoryChatGenerationRepository generation;
  late ChatViewModel chat;

  setUp(() async {
    generation = MemoryChatGenerationRepository();
    chat = ChatViewModel(
      connections: MemoryModelConnectionRepository()
        ..connection = const ModelConnection(
          baseUrl: 'https://example.invalid/v1',
          apiKey: 'synthetic-test-key',
          modelId: 'test-model',
        ),
      generation: generation,
      sessions: MemoryChatSessionRepository(),
      initialCharacter: const CharacterCard(
        id: 'native-html-card',
        name: 'HTML Card',
        description: '',
        tags: [],
        openingMessage: '<!DOCTYPE html><html lang="zh-CN"><head></head><body>卡片正文</body></html>',
      ),
    );
    await chat.ready;
    await chat.flush();
  });

  tearDown(() async {
    chat.dispose();
    await chat.flush();
    await generation.dispose();
  });

  Widget transcript(ChatViewModel model) => Column(
    children: [
      const Text('相邻楼层的正文'),
      ChatMarkdownBody(
        model.opening,
        collapseHtmlCard: true,
        compatibilityMessageKey: ChatDisplayText.openingKey(model.sessionId!),
      ),
    ],
  );

  testWidgets('拒绝授权后仍可阅读聊天，不创建卡片视图', (tester) async {
    await tester.pumpWidget(MaterialApp(home: Scaffold(
      body: ChatCompatibilitySurface(chat: chat, fallback: transcript(chat)),
    )));
    await tester.pumpAndSettle();
    expect(find.text('启用卡片内置视图？'), findsOneWidget);
    await tester.tap(find.text('保持原生'));
    await tester.pumpAndSettle();
    chat.setDraft('普通输入');
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.byType(PlatformViewLink), findsNothing);
    expect(find.text('相邻楼层的正文'), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('超大卡片保留正文并说明上限，不提供无效重试', (tester) async {
    final oversized = ChatViewModel(
      connections: MemoryModelConnectionRepository(),
      generation: generation,
      sessions: MemoryChatSessionRepository(),
      initialCharacter: CharacterCard(
        id: 'oversized-card', name: '大卡', description: '', tags: const [],
        openingMessage: '<html><head></head><body>${'x' * (256 * 1024)}</body></html>',
      ),
    );
    await oversized.ready;
    await oversized.flush();
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: ChatCompatibilitySurface(
      chat: oversized, fallback: transcript(oversized),
    ))));
    await tester.pumpAndSettle();
    expect(find.text('卡片内容过长，无法显示。'), findsOneWidget);
    expect(find.text('重试加载'), findsNothing);
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('相邻楼层的正文'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    oversized.dispose();
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));
}
