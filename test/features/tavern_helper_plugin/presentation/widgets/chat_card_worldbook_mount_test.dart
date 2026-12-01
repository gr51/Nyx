// 仅模拟平台视图通道；验证真实卡片组件先准备世界书，再挂载获准脚本并撤销迟到读取。
import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/platform/compatibility/compatibility_surface.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/domain/models/worldbook_entry.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';
import 'package:nyx/features/library/domain/repositories/character_repository.dart';
import 'package:nyx/features/stories/data/services/card_view_authorization_store.dart';
import 'package:nyx/features/stories/domain/models/chat_resource_selection.dart';
import 'package:nyx/features/stories/domain/models/chat_message.dart';
import 'package:nyx/features/stories/domain/models/chat_message_record.dart';
import 'package:nyx/features/stories/domain/models/chat_message_stream.dart';
import 'package:nyx/features/stories/domain/models/chat_turn.dart';
import 'package:nyx/features/stories/domain/models/chat_session.dart';
import 'package:nyx/features/stories/domain/models/chat_session_snapshot.dart';
import 'package:nyx/features/stories/domain/repositories/chat_session_repository.dart';
import 'package:nyx/features/stories/presentation/services/chat_message_presenter.dart';
import 'package:nyx/features/stories/presentation/view_models/chat_view_model.dart';
import 'package:nyx/features/tavern_helper_plugin/presentation/widgets/tavern_helper_card_surface.dart';

import '../../../../support/memory_chat_generation_repository.dart';
import '../../../../support/memory_chat_session_repository.dart';
import '../../../../support/memory_model_connection_repository.dart';
import '../../../../support/memory_resource_catalog_repository.dart';

const _card = CharacterCard(
  id: 'worldbook-mount',
  name: 'Mount fixture',
  description: '',
  tags: [],
  hasEmbeddedScripts: true,
  runtimeProtocol: CharacterCardRuntimeProtocol.tavernCompatibility,
  openingMessage: '<!DOCTYPE html><html><head></head><body>Card body<script>void 0;</script></body></html>',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _PlatformBridge platform;
  late MemoryResourceCatalogRepository resources;
  late MemoryChatGenerationRepository generation;
  late MemoryChatSessionRepository sessions;
  late ChatViewModel chat;

  setUp(() async {
    CardViewAuthorizationStore.resetForTest();
    platform = _PlatformBridge()..install();
    resources = MemoryResourceCatalogRepository(
      ResourceCatalogSnapshot(
        worldbooks: [
          Worldbook(
            id: 'selected',
            name: 'Selected',
            entries: [
              WorldbookEntry(
                id: 'selected-entry',
                name: 'Entry',
                content: 'Real selected content',
              ),
            ],
          ),
          Worldbook(id: 'hidden', name: 'Unselected', entries: []),
        ],
      ),
    );
    generation = MemoryChatGenerationRepository();
    sessions = MemoryChatSessionRepository();
    for (final id in ['mount-session', 'other-session']) {
      sessions.records[id] = ChatSession(
        _card,
        id: id,
        now: DateTime.utc(2026),
      ).snapshot();
    }
    final now = DateTime.utc(2026);
    ChatMessageRecord record(
      String id,
      ChatMessageRole role,
      String text, {
      bool swipes = false,
    }) => ChatMessageRecord(
      id: id,
      role: role,
      name: 'Fixture',
      hidden: false,
      mes: text,
      createdAt: now,
      swipes: swipes ? [text, text] : null,
      swipeId: swipes ? 1 : 0,
      variables: swipes
          ? [
              {'candidate': 0},
              {'candidate': 1},
            ]
          : const [],
    );
    sessions.records['swipes-session'] =
        ChatSession(_card, id: 'swipes-session', now: now).snapshot().copyWith(
          messageStream: ChatMessageStream(
            openingMessageId: 'msg-opening',
            messages: [
              record(
                'msg-unlinked',
                ChatMessageRole.system,
                'Unlinked system floor',
              ),
              record(
                'msg-opening',
                ChatMessageRole.assistant,
                _card.openingMessage,
                swipes: true,
              ),
              record(
                'msg-user',
                ChatMessageRole.user,
                _card.openingMessage,
                swipes: true,
              ),
              record(
                'msg-assistant',
                ChatMessageRole.assistant,
                'Ordinary reply',
              ),
            ],
            turnLinks: [
              ChatTurnLink(
                state: const ChatTurn(
                  id: 'turn',
                  userText: '',
                  assistantText: 'Ordinary reply',
                  status: ChatTurnStatus.complete,
                ),
                userMessageId: 'msg-user',
                assistantMessageId: 'msg-assistant',
              ),
            ],
          ),
        );
    chat = ChatViewModel(
      connections: MemoryModelConnectionRepository(),
      generation: generation,
      sessions: _GuardedSessions(sessions),
      resources: resources,
      initialCharacter: _card,
    );
    await chat.ready;
    chat.openSession('mount-session');
    chat.currentSession!.resources = ChatResourceSelection(
      characterWorldbookId: 'selected',
      worldbookIds: ['selected'],
    );
    await chat.flush();
  });
  tearDown(() async {
    chat.dispose();
    await chat.flush();
    await generation.dispose();
    platform.dispose();
  });

  Future<void> mount(
    WidgetTester tester, {
    CharacterRepository? characters,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ListenableBuilder(
            listenable: chat,
            builder: (context, _) => TavernHelperSurfaceView(
              chat: chat,
              characters: characters,
              fallback: ListView(children: [
                const Text('Native body'),
                ...presentChatMessages(
                  character: chat.currentSession?.character,
                  opening: chat.opening,
                  turns: chat.turns,
                  sessionId: chat.sessionId,
                ),
              ]),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(chat.captureSettings(), isNotNull);
    expect(defaultTargetPlatform, TargetPlatform.android);
    expect(find.byType(PlatformViewLink), findsNothing);
    expect(platform.scriptStarts, isEmpty);
  }

  Future<void> authorize(WidgetTester tester) async {
    await tester.tap(find.text('允许并进入'));
    await tester.pumpAndSettle();
  }

  Future<void> unmount(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    expect(generation.calls, isEmpty);
  }

  testWidgets(
    'scripted start waits for ready unique selected worldbook cache',
    (tester) async {
      await mount(tester);
      final gate = Completer<ResourceCatalogSnapshot>();
      resources.loadBarrier = gate.future;
      final reads = resources.loads;
      await authorize(tester);
      expect(resources.loads, greaterThan(reads));
      expect(
        platform.scriptStarts,
        isEmpty,
        reason: 'pending metadata cannot mount script',
      );
      gate.complete(resources.catalog);
      await tester.pumpAndSettle();
      final books = _worldbooks(platform.scriptStarts.single);
      expect(books['status'], 'ready');
      expect(books['names'], ['Selected']);
      expect((books['names'] as List).toSet(), hasLength(1));
      expect(books['character'], {'primary': 'Selected', 'additional': []});
      expect(find.text('查看卡片源码'), findsNothing);
      await unmount(tester);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets(
    '切换会话撤销仍在准备的卡片',
    (tester) async {
      await mount(tester);
      final gate = Completer<ResourceCatalogSnapshot>();
      resources.loadBarrier = gate.future;
      await authorize(tester);
      expect(platform.scriptStarts, isEmpty);
      chat.openSession('other-session');
      await tester.pumpAndSettle();
      gate.complete(resources.catalog);
      await tester.pumpAndSettle();
      expect(platform.starts, isEmpty);
      expect(find.text('Native body'), findsOneWidget);
      await unmount(tester);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets(
    'resource change stops current scripts and requires explicit authorization again',
    (tester) async {
      await mount(tester);
      await authorize(tester);
      expect(platform.scriptStarts, hasLength(1));
      final stops = platform.stops;
      resources.notifyChanged();
      await tester.pumpAndSettle();
      expect(platform.stops, greaterThan(stops));
      expect(find.text('允许并进入'), findsOneWidget);
      expect(platform.scriptStarts, hasLength(1));
      await authorize(tester);
      expect(platform.scriptStarts, hasLength(2));
      expect(_worldbooks(platform.scriptStarts.last)['status'], 'ready');
      await unmount(tester);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets(
    'native leased requests reach selected worldbooks and durable variables',
    (tester) async {
      await mount(tester);
      await authorize(tester);
      final start = platform.scriptStarts.single;
      expect(
        start['sessionId'],
        chat.sessionId,
        reason: 'native lease must use the real session identity',
      );
      final entries = await tester.runAsync(
        () => platform.request(start, 'worldbook.get', {'name': 'Selected'}),
      ) as List;
      expect(entries, hasLength(1));
      expect(entries.single, containsPair('content', 'Real selected content'));
      final revision = chat.currentSession!.revision;
      final ack = await tester.runAsync(
        () => platform.request(start, 'vars.set', {
          'opId': 'native-write-1',
          'expectedRevision': revision,
          'target': {'type': 'chat'},
          'variables': {'mounted': true},
        }),
      ) as Map;
      expect(ack['revision'], greaterThan(revision));
      expect(chat.currentSession!.messageStream.chatVariables, {
        'mounted': true,
      });
      expect(sessions.records[chat.sessionId]!.messageStream.chatVariables, {
        'mounted': true,
      });
      expect(resources.saves, 0);
      await unmount(tester);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets(
    '同一楼层切换到相同 HTML 的开场白时保留单个 WebView',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 1000));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      chat.openSession('swipes-session');
      await mount(tester);
      await authorize(tester);
      expect(find.byType(PlatformViewLink), findsOneWidget);
      final original = (platform.starts.single['frames'] as List).cast<Map>();
      expect(original.map((f) => f['messageIndex']), [1]);
      expect(original.map((f) => f['selection']), [1]);
      await chat.selectNativeSwipe(chat.sessionId!, 'msg-opening', 0);
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pumpAndSettle();
      final openingChanged = (platform.projections.last['frames'] as List)
          .cast<Map>();
      expect(openingChanged.map((f) => f['selection']), [0]);
      expect(openingChanged.map((f) => f['id']), original.map((f) => f['id']));
      expect(
        openingChanged.map((f) => f['document']),
        original.map((f) => f['document']),
      );
      expect(platform.starts, hasLength(1));
      expect(platform.channels, hasLength(1));
      expect(find.text('Ordinary reply', findRichText: true), findsOneWidget);
      await unmount(tester);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets(
    'failed metadata remains diagnostic and does not hide native body',
    (tester) async {
      await mount(tester, characters: _UnreadableMetadata());
      expect(find.text('查看缺失依赖'), findsNothing);
      resources.failLoad = true;
      await authorize(tester);
      expect(
        _worldbooks(platform.scriptStarts.single)['status'],
        'unavailable',
      );
      expect(find.text('Native body'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await unmount(tester);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets('卡片启动失败在原楼层显示，输入草稿不会抹掉重试入口', (tester) async {
    await mount(tester);
    await authorize(tester);
    await platform.signal(platform.starts.single, 'failed');
    await tester.pumpAndSettle();
    expect(find.text('卡片未能加载。'), findsOneWidget);
    expect(find.text('查看卡片源码'), findsNothing);
    chat.setDraft('继续输入');
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('重试加载'), findsOneWidget);
    expect(platform.starts, hasLength(1));
    await tester.tap(find.text('重试加载'));
    await tester.pumpAndSettle();
    expect(find.text('卡片未能加载。'), findsNothing);
    expect(find.byType(PlatformViewLink), findsOneWidget);
    expect(find.text('Native body'), findsOneWidget);
    await unmount(tester);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));
}

Map _worldbooks(Map<String, Object?> start) {
  final script = start['bridgeScript']! as String;
  final config = jsonDecode(
    script.substring(script.lastIndexOf('})(') + 3, script.length - 2),
  ) as Map;
  return ((config['state'] as Map)['context'] as Map)['worldbooks'] as Map;
}

final class _UnreadableMetadata extends Fake
    implements CharacterRepository, CharacterPublicDataRepository {
  @override
  Future<Map<String, Object?>?> loadPublicData(String characterId) async =>
      throw StateError('metadata unreadable');
}

final class _GuardedSessions
    implements ChatSessionRepository, ChatSessionGuardedWrite {
  _GuardedSessions(this.memory);
  final MemoryChatSessionRepository memory;
  @override
  Future<ChatSessionsLoadResult> loadAll() => memory.loadAll();
  @override
  Future<void> save(ChatSessionSnapshot snapshot) => memory.save(snapshot);
  @override
  Future<bool> saveGuarded(
    ChatSessionSnapshot snapshot, {
    required int expectedRevision,
    required bool Function() isCurrent,
  }) async {
    if (!isCurrent() ||
        memory.records[snapshot.id]?.revision != expectedRevision) {
      return false;
    }
    memory.records[snapshot.id] = snapshot;
    return true;
  }
}

final class _PlatformBridge {
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final channels = <MethodChannel>[];
  final starts = <Map<String, Object?>>[];
  final projections = <Map<String, Object?>>[];
  final owners = <Map<String, Object?>, MethodChannel>{};
  int sequence = 0;
  int stops = 0;
  List<Map<String, Object?>> get scriptStarts =>
      starts.where((s) => s['scriptsEnabled'] == true).toList();

  void install() {
    messenger.setMockMethodCallHandler(SystemChannels.platform_views, (
      call,
    ) async {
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
          final start = Map<String, Object?>.from(call.arguments as Map);
          starts.add(start);
          owners[start] = channel;
          scheduleMicrotask(() => unawaited(signal(start, 'ready')));
        } else if (call.method == 'syncProjection') {
          projections.add(Map<String, Object?>.from(call.arguments as Map));
        } else if (call.method == 'stop') {
          stops++;
        }
        return true;
      });
      return id + 1000;
    });
  }

  Future<void> signal(Map<String, Object?> start, String state) async {
    final channel = owners[start]!;
    await messenger.handlePlatformMessage(
      channel.name,
      channel.codec.encodeMethodCall(MethodCall('state', {
        for (final key in ['sessionId', 'epoch', 'generation']) key: start[key],
        'state': state,
      })),
      (_) {},
    );
  }

  Future<Object?> request(
    Map<String, Object?> start,
    String method,
    Map<String, Object?> params,
  ) async {
    final channel = owners[start]!;
    final frame = (start['frames'] as List).single as Map;
    final id = ++sequence;
    final response = Completer<ByteData?>();
    await messenger.handlePlatformMessage(
      channel.name,
      channel.codec.encodeMethodCall(
        MethodCall('scriptRequest', {
          for (final key in ['sessionId', 'epoch', 'generation'])
            key: start[key],
          'id': frame['id'],
          'messageIndex': frame['messageIndex'],
          'selection': frame['selection'],
          'documentUrl': 'https://fixture.invalid/frame/${frame['id']}/1',
          'revision': 1,
          'requestId': id,
          'requestLeaseId': id.toRadixString(16).padLeft(48, '0'),
          'documentLeaseId': 'a' * 48,
          'remainingTimeoutMs': 30000,
          'method': method,
          'params': params,
        }),
      ),
      response.complete,
    );
    return channel.codec.decodeEnvelope((await response.future)!);
  }

  void dispose() {
    for (final channel in channels) {
      messenger.setMockMethodCallHandler(channel, null);
    }
    messenger.setMockMethodCallHandler(SystemChannels.platform_views, null);
  }
}
