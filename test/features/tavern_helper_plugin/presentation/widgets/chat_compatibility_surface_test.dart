// 验证进入卡片前的会话授权，以及不可显示文档的楼层内错误。
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';
import 'package:nyx/features/model_settings/domain/models/model_connection.dart';
import 'package:nyx/features/stories/data/services/card_view_authorization_store.dart';
import 'package:nyx/features/stories/presentation/view_models/chat_view_model.dart';
import 'package:nyx/features/stories/presentation/services/chat_card_session_adapter.dart';
import 'package:nyx/features/stories/presentation/view_models/chat_display_text.dart';
import 'package:nyx/features/tavern_helper_plugin/presentation/widgets/tavern_helper_card_surface.dart';
import 'package:nyx/features/stories/presentation/widgets/chat_markdown_body.dart';

import '../../../../support/compatibility_web_host_bridge.dart';
import '../../../../support/memory_chat_generation_repository.dart';
import '../../../../support/memory_chat_session_repository.dart';
import '../../../../support/memory_model_connection_repository.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late MemoryChatGenerationRepository generation;
  late ChatViewModel chat;
  late ChatCardSessionAdapter cardSession;

  setUp(() async {
    CardViewAuthorizationStore.resetForTest();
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
        runtimeProtocol: CharacterCardRuntimeProtocol.tavernCompatibility,
      ),
    );
    await chat.ready;
    cardSession = ChatCardSessionAdapter(chat);
    await chat.flush();
  });

  tearDown(() async {
    chat.dispose();
    await chat.flush();
    await generation.dispose();
  });

  Widget transcript(ChatViewModel model) => SingleChildScrollView(
    child: Column(
      children: [
        const Text('相邻楼层的正文'),
        ChatMarkdownBody(
          model.opening,
          collapseHtmlCard: true,
          compatibilityMessageKey: ChatDisplayText.openingKey(model.sessionId!),
        ),
      ],
    ),
  );

  testWidgets('拒绝授权后仍可阅读聊天，不创建卡片视图', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TavernHelperSurfaceView(chat: cardSession, fallback: transcript(chat)),
        ),
      ),
    );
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

  testWidgets('显式酒馆协议经授权后才注入兼容脚本', (tester) async {
    final bridge = CompatibilityWebHostBridge()
      ..autoReadyOnStart = true
      ..installPlatformViews();
    addTearDown(bridge.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TavernHelperSurfaceView(chat: cardSession, fallback: transcript(chat)),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('启用卡片内置视图？'), findsOneWidget);
    await tester.tap(find.text('允许并进入'));
    await tester.pumpAndSettle();
    await tester.pump();
    final start = bridge.starts.single;
    expect(start['bridgeScript'], isA<String>());
    expect(start['externalResourcesEnabled'], isTrue);
    expect(find.byType(AlertDialog), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('当前排版未挂载卡片时仍显示失败和重试入口，不自动重试', (tester) async {
    final bridge = CompatibilityWebHostBridge()
      ..autoReadyOnStart = true
      ..installPlatformViews();
    addTearDown(bridge.dispose);
    await CardViewAuthorizationStore.grant(
      sessionId: chat.sessionId!,
      characterId: chat.currentSession!.character.id,
    );
    var headerTaps = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TavernHelperSurfacePool(
            chat: cardSession,
            inlineMessageFilter: (_) => false,
            builder: (_, _) => Column(
              children: [
                SizedBox(
                  height: kToolbarHeight,
                  child: IconButton(
                    tooltip: '会话导航',
                    onPressed: () => headerTaps++,
                    icon: const Icon(Icons.menu),
                  ),
                ),
                const Expanded(child: Text('当前舞台正文')),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(bridge.starts, hasLength(1));
    await bridge.signal(bridge.starts.single, 'failed');
    await tester.pumpAndSettle();
    expect(find.text('当前舞台正文'), findsOneWidget);
    expect(find.text('卡片未能加载。'), findsOneWidget);
    expect(find.text('重试加载'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('卡片未能加载。')).dy,
      greaterThanOrEqualTo(tester.getBottomLeft(find.byTooltip('会话导航')).dy),
    );
    await tester.tap(find.byTooltip('会话导航'));
    expect(headerTaps, 1);
    expect(bridge.starts, hasLength(1));
    await tester.tap(find.text('重试加载'));
    await tester.pumpAndSettle();
    expect(bridge.starts, hasLength(2));
    expect(find.text('卡片未能加载。'), findsNothing);
    expect(find.text('重试加载'), findsNothing);
    expect(find.text('当前舞台正文'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('原生 HTML 以静态文档显示，不注入脚本或申请酒馆权限', (tester) async {
    final bridge = CompatibilityWebHostBridge()..installPlatformViews();
    addTearDown(bridge.dispose);
    final native = ChatViewModel(
      connections: MemoryModelConnectionRepository(),
      generation: generation,
      sessions: MemoryChatSessionRepository(),
      initialCharacter: const CharacterCard(
        id: 'native-html-card',
        name: '原生 HTML 卡',
        description: '',
        tags: [],
        hasEmbeddedScripts: true,
        openingMessage: '<!doctype html><html><body>原生卡片内容<script>window.authorScriptRan = true;</script></body></html>',
        runtimeProtocol: CharacterCardRuntimeProtocol.nyxNative,
      ),
    );
    await native.ready;
    await native.flush();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TavernHelperSurfaceView(
            chat: ChatCardSessionAdapter(native),
            fallback: transcript(native),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.byType(PlatformViewLink), findsOneWidget);
    final start = bridge.starts.single;
    expect(start['bridgeScript'], isNull);
    expect(start['externalResourcesEnabled'], isFalse);
    expect(start['backgroundScripts'], isEmpty);
    expect(find.text('相邻楼层的正文'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    native.dispose();
    await native.flush();
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('已授权纯文本会话保留后台宿主，不插入空卡片', (tester) async {
    final bridge = CompatibilityWebHostBridge()
      ..autoReadyOnStart = true
      ..installPlatformViews();
    addTearDown(bridge.dispose);
    final plain = ChatViewModel(
      connections: MemoryModelConnectionRepository(),
      generation: generation,
      sessions: MemoryChatSessionRepository(),
      initialCharacter: const CharacterCard(
        id: 'plain-background-card',
        name: '纯文本后台卡',
        description: '',
        tags: [],
        openingMessage: '纯文本正文',
        hasEmbeddedScripts: true,
        runtimeProtocol: CharacterCardRuntimeProtocol.tavernCompatibility,
      ),
    );
    await plain.ready;
    await plain.flush();
    await CardViewAuthorizationStore.grant(
      sessionId: plain.sessionId!,
      characterId: 'plain-background-card',
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TavernHelperSurfaceView(
            chat: ChatCardSessionAdapter(plain),
            fallback: transcript(plain),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('纯文本正文'), findsOneWidget);
    expect(find.byType(PlatformViewLink), findsNothing);
    expect(find.byType(PlatformViewLink, skipOffstage: false), findsOneWidget);
    final start = bridge.starts.single;
    expect(start['frames'], isEmpty);
    expect(start['bridgeScript'], isA<String>());
    expect(start['externalResourcesEnabled'], isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
    plain.dispose();
    await plain.flush();
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('未授权纯文本会话不创建后台宿主或额外弹窗', (tester) async {
    final bridge = CompatibilityWebHostBridge()..installPlatformViews();
    addTearDown(bridge.dispose);
    final plain = ChatViewModel(
      connections: MemoryModelConnectionRepository(),
      generation: generation,
      sessions: MemoryChatSessionRepository(),
      initialCharacter: const CharacterCard(
        id: 'unauthorized-background-card',
        name: '未授权后台卡',
        description: '',
        tags: [],
        openingMessage: '未授权纯文本',
        hasEmbeddedScripts: true,
        runtimeProtocol: CharacterCardRuntimeProtocol.tavernCompatibility,
      ),
    );
    await plain.ready;
    await plain.flush();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TavernHelperSurfaceView(
            chat: ChatCardSessionAdapter(plain),
            fallback: transcript(plain),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('未授权纯文本'), findsOneWidget);
    expect(find.byType(PlatformViewLink, skipOffstage: false), findsNothing);
    expect(bridge.starts, isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
    plain.dispose();
    await plain.flush();
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('超大卡片保留正文并说明上限，不提供无效重试', (tester) async {
    final oversized = ChatViewModel(
      connections: MemoryModelConnectionRepository(),
      generation: generation,
      sessions: MemoryChatSessionRepository(),
      initialCharacter: CharacterCard(
        id: 'oversized-card',
        name: '大卡',
        description: '',
        tags: const [],
        openingMessage:
            '<html><head></head><body>${'x' * (1024 * 1024)}</body></html>',
        runtimeProtocol: CharacterCardRuntimeProtocol.tavernCompatibility,
      ),
    );
    await oversized.ready;
    await oversized.flush();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TavernHelperSurfaceView(
            chat: ChatCardSessionAdapter(oversized),
            fallback: transcript(oversized),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('卡片内容过长，无法显示。'), findsOneWidget);
    expect(find.text('重试加载'), findsNothing);
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('相邻楼层的正文'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    oversized.dispose();
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('已持有会话授权的旧快照降级后仍恢复兼容脚本执行', (tester) async {
    final bridge = CompatibilityWebHostBridge()
      ..autoReadyOnStart = true
      ..installPlatformViews();
    addTearDown(bridge.dispose);
    final legacy = ChatViewModel(
      connections: MemoryModelConnectionRepository(),
      generation: generation,
      sessions: MemoryChatSessionRepository(),
      initialCharacter: const CharacterCard(
        id: 'legacy-compat-card',
        name: '旧版兼容卡',
        description: '',
        tags: [],
        hasEmbeddedScripts: true,
        openingMessage: '<!doctype html><html><body><div>内容</div><script>window.ok = true;</script></body></html>',
        runtimeProtocol: CharacterCardRuntimeProtocol.nyxNative,
      ),
    );
    await legacy.ready;
    await legacy.flush();
    await CardViewAuthorizationStore.grant(
      sessionId: legacy.sessionId!,
      characterId: 'legacy-compat-card',
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TavernHelperSurfaceView(
            chat: ChatCardSessionAdapter(legacy),
            fallback: transcript(legacy),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(find.byType(AlertDialog), findsNothing);
    final start = bridge.starts.single;
    expect(start['bridgeScript'], isA<String>());
    expect(start['externalResourcesEnabled'], isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
    legacy.dispose();
    await legacy.flush();
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));
}
