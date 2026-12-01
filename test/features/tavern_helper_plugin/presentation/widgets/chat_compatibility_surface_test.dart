// 验证进入卡片前的会话授权，以及不可显示文档的楼层内错误。
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/core/platform/compatibility/compatibility_surface.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';
import 'package:nyx/features/model_settings/domain/models/model_connection.dart';
import 'package:nyx/features/stories/data/services/card_view_authorization_store.dart';
import 'package:nyx/features/stories/presentation/view_models/chat_view_model.dart';
import 'package:nyx/features/stories/presentation/view_models/chat_display_text.dart';
import 'package:nyx/features/tavern_helper_plugin/presentation/widgets/tavern_helper_card_surface.dart';
import 'package:nyx/features/stories/presentation/widgets/chat_markdown_body.dart';

import '../../../../support/memory_chat_generation_repository.dart';
import '../../../../support/memory_chat_session_repository.dart';
import '../../../../support/memory_model_connection_repository.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late MemoryChatGenerationRepository generation;
  late ChatViewModel chat;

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
    await tester.pumpWidget(MaterialApp(home: Scaffold(
      body: TavernHelperSurfaceView(chat: chat, fallback: transcript(chat)),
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

  testWidgets('显式酒馆协议经授权后才注入兼容脚本', (tester) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    final channels = <MethodChannel>[];
    Map<Object?, Object?>? startArguments;
    messenger.setMockMethodCallHandler(SystemChannels.platform_views, (call) async {
      final args = call.arguments as Map;
      if (call.method == 'resize') {
        return {'width': args['width'], 'height': args['height']};
      }
      if (call.method != 'create') return null;
      final id = args['id'] as int;
      final channel = MethodChannel('$compatibilitySurfaceViewType/$id');
      channels.add(channel);
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'start') {
          startArguments = Map<Object?, Object?>.from(call.arguments as Map);
        }
        return true;
      });
      return id + 1000;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(SystemChannels.platform_views, null);
      for (final channel in channels) {
        messenger.setMockMethodCallHandler(channel, null);
      }
    });
    await tester.pumpWidget(MaterialApp(home: Scaffold(
      body: TavernHelperSurfaceView(chat: chat, fallback: transcript(chat)),
    )));
    await tester.pumpAndSettle();
    expect(find.text('启用卡片内置视图？'), findsOneWidget);
    await tester.tap(find.text('允许并进入'));
    await tester.pumpAndSettle();
    await tester.pump();
    expect(startArguments, isNotNull);
    expect(startArguments!['scriptsEnabled'], isTrue);
    expect(startArguments!['bridgeScript'], isA<String>());
    expect(find.byType(AlertDialog), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('原生 HTML 以静态文档显示，不注入脚本或申请酒馆权限', (tester) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    final channels = <MethodChannel>[];
    Map<Object?, Object?>? startArguments;
    messenger.setMockMethodCallHandler(SystemChannels.platform_views, (call) async {
      final args = call.arguments as Map;
      if (call.method == 'resize') {
        return {'width': args['width'], 'height': args['height']};
      }
      if (call.method != 'create') return null;
      final id = args['id'] as int;
      final channel = MethodChannel('$compatibilitySurfaceViewType/$id');
      channels.add(channel);
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'start') {
          startArguments = Map<Object?, Object?>.from(call.arguments as Map);
        }
        return true;
      });
      return id + 1000;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(SystemChannels.platform_views, null);
      for (final channel in channels) {
        messenger.setMockMethodCallHandler(channel, null);
      }
    });
    final native = ChatViewModel(
      connections: MemoryModelConnectionRepository(),
      generation: generation,
      sessions: MemoryChatSessionRepository(),
      initialCharacter: const CharacterCard(
        id: 'native-html-card', name: '原生 HTML 卡', description: '',
        tags: [], hasEmbeddedScripts: true,
        openingMessage: '<!doctype html><html><body>原生卡片内容<script>window.authorScriptRan = true;</script></body></html>',
        runtimeProtocol: CharacterCardRuntimeProtocol.nyxNative,
      ),
    );
    await native.ready;
    await native.flush();
    await tester.pumpWidget(MaterialApp(home: Scaffold(
      body: TavernHelperSurfaceView(chat: native, fallback: transcript(native)),
    )));
    await tester.pump();
    await tester.pump();
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.byType(PlatformViewLink), findsOneWidget);
    expect(startArguments, isNotNull);
    expect(startArguments!.containsKey('scriptsEnabled'), isFalse);
    expect(startArguments!.containsKey('externalResourcesEnabled'), isFalse);
    expect(startArguments!.containsKey('bridgeScript'), isFalse);
    expect(startArguments!.containsKey('backgroundScripts'), isFalse);
    expect(find.text('相邻楼层的正文'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    native.dispose();
    await native.flush();
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('超大卡片保留正文并说明上限，不提供无效重试', (tester) async {
    final oversized = ChatViewModel(
      connections: MemoryModelConnectionRepository(),
      generation: generation,
      sessions: MemoryChatSessionRepository(),
      initialCharacter: CharacterCard(
        id: 'oversized-card', name: '大卡', description: '', tags: const [],
        openingMessage: '<html><head></head><body>${'x' * (256 * 1024)}</body></html>',
        runtimeProtocol: CharacterCardRuntimeProtocol.tavernCompatibility,
      ),
    );
    await oversized.ready;
    await oversized.flush();
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: TavernHelperSurfaceView(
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

  testWidgets('已持有会话授权的旧快照降级后仍恢复兼容脚本执行', (tester) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    final channels = <MethodChannel>[];
    Map<Object?, Object?>? startArguments;
    messenger.setMockMethodCallHandler(SystemChannels.platform_views, (call) async {
      final args = call.arguments as Map;
      if (call.method == 'resize') {
        return {'width': args['width'], 'height': args['height']};
      }
      if (call.method != 'create') return null;
      final id = args['id'] as int;
      final channel = MethodChannel('$compatibilitySurfaceViewType/$id');
      channels.add(channel);
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'start') {
          startArguments = Map<Object?, Object?>.from(call.arguments as Map);
        }
        return true;
      });
      return id + 1000;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(SystemChannels.platform_views, null);
      for (final channel in channels) {
        messenger.setMockMethodCallHandler(channel, null);
      }
    });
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
    await tester.pumpWidget(MaterialApp(home: Scaffold(
      body: TavernHelperSurfaceView(chat: legacy, fallback: transcript(legacy)),
    )));
    await tester.pump();
    await tester.pump();
    expect(find.byType(AlertDialog), findsNothing);
    expect(startArguments, isNotNull);
    expect(startArguments!['scriptsEnabled'], isTrue);
    expect(startArguments!['externalResourcesEnabled'], isTrue);
    expect(startArguments!['bridgeScript'], isA<String>());
    await tester.pumpWidget(const SizedBox.shrink());
    legacy.dispose();
    await legacy.flush();
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));
}
