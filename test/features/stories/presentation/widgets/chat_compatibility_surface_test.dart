// 验证 Native 卡片提示与卡片/正文切换入口。
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';
import 'package:nyx/features/model_settings/domain/models/model_connection.dart';
import 'package:nyx/features/stories/presentation/view_models/chat_view_model.dart';
import 'package:nyx/features/stories/presentation/widgets/chat_compatibility_surface.dart';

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

  Future<void> pumpSurface(WidgetTester tester) => tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: ChatCompatibilitySurface(chat: chat, fallback: const Text('正文')),
      ),
    ),
  );

  testWidgets('shows a clear HTML card banner by default', (tester) async {
    await pumpSurface(tester);
    expect(find.text('卡片'), findsOneWidget);
    expect(find.text('发现 HTML 卡片'), findsOneWidget);
    // 存在 HTML 时仍保留完整聊天列表，不能用卡片摘要替换全部正文。
    expect(find.text('正文'), findsOneWidget);
    expect(find.text('展开卡片视图'), findsOneWidget);
    expect(find.textContaining('离线卡片预览'), findsOneWidget);
    expect(find.textContaining('酒馆兼容模式'), findsNothing);
  });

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
      chat: oversized, fallback: const Text('原始聊天仍可访问'),
    ))));
    await tester.tap(find.text('展开卡片视图'));
    await tester.pumpAndSettle();
    expect(find.textContaining('256 KiB'), findsOneWidget);
    expect(find.textContaining('酒馆兼容模式'), findsNothing);
    expect(find.text('重试'), findsNothing);
    expect(find.text('原始聊天仍可访问'), findsOneWidget);
    await tester.tap(find.text('返回正文'));
    await tester.pumpAndSettle();
    expect(find.text('原始聊天仍可访问'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    oversized.dispose();
  });

  testWidgets(
    'the primary action opens the card view and keeps the return label',
    (tester) async {
      await pumpSurface(tester);
      await tester.tap(find.text('展开卡片视图'));
      await tester.pumpAndSettle();
      expect(find.text('返回正文'), findsOneWidget);

      await tester.tap(find.text('返回正文'));
      await tester.pumpAndSettle();
      expect(find.text('卡片'), findsOneWidget);
      expect(find.text('展开卡片视图'), findsOneWidget);
    },
  );
}
