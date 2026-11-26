// 异步回调只录制事实，经真实插件运行时验证成功回复订阅、候选恢复及切会话去重。
import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/platform/local_plugin_runtime.dart';
import 'package:nyx/features/model_settings/domain/models/model_connection.dart';
import 'package:nyx/features/plugins/domain/models/plugin_capability.dart';
import 'package:nyx/features/plugins/domain/models/plugin_manifest.dart';
import 'package:nyx/features/plugins/domain/models/plugin_package.dart';
import 'package:nyx/features/plugins/domain/repositories/plugin_package_repository.dart';
import 'package:nyx/features/plugins/domain/repositories/plugin_session_state_repository.dart';
import 'package:nyx/features/plugins/presentation/widgets/plugin_runtime_panel.dart';
import 'package:nyx/features/stories/domain/models/chat_failure.dart';
import 'package:nyx/features/stories/domain/models/chat_plugin_grant.dart';
import 'package:nyx/features/stories/domain/models/chat_sampling_overrides.dart';
import 'package:nyx/features/stories/domain/models/chat_session.dart';
import 'package:nyx/features/stories/domain/models/chat_turn.dart';
import 'package:nyx/features/stories/presentation/view_models/chat_view_model.dart';
import 'package:nyx/features/stories/presentation/widgets/chat_plugin_panels.dart';

import '../../../../support/chat_session_storage_fixture.dart';
import '../../../../support/memory_chat_generation_repository.dart';
import '../../../../support/memory_chat_session_repository.dart';
import '../../../../support/memory_model_connection_repository.dart';

const _firstSession = 'session-plugin-first';
const _otherSession = 'session-plugin-other';
final _grant = ChatPluginGrant(
  id: 'reply_observer',
  digest: 'a' * 64,
  capabilities: ['ui.render', 'chat.read'],
);

// 只模拟 Android 视图与原生协议，不替换 LocalPluginRuntime.publish。
final class _RecordingPluginBridge {
  _RecordingPluginBridge(this.messenger);

  final TestDefaultBinaryMessenger messenger;
  final Map<int, MethodChannel> channels = {};
  final List<Map<String, Object?>> viewCreations = [];
  final List<int> startOrder = [];
  final Map<int, Map<String, Object?>> starts = {};
  final List<Map<String, dynamic>> events = [];

  List<Map<String, dynamic>> named(String name) => [
    for (final event in events)
      if (event['name'] == name) event,
  ];

  void install() {
    messenger.setMockMethodCallHandler(SystemChannels.platform_views, (call) async {
      if (call.method == 'create') {
        final arguments = call.arguments as Map;
        viewCreations.add(Map<String, Object?>.from(arguments));
        final id = arguments['id'] as int;
        final channel = MethodChannel('$localPluginViewType/$id');
        channels[id] = channel;
        messenger.setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'start') {
            startOrder.add(id);
            starts[id] = Map<String, Object?>.from(call.arguments as Map);
          } else if (call.method == 'event') {
            events.add(jsonDecode(call.arguments as String) as Map<String, dynamic>);
          }
          return null;
        });
        return id + 1000;
      }
      if (call.method == 'resize') {
        final arguments = call.arguments as Map;
        return {'width': arguments['width'], 'height': arguments['height']};
      }
      return null;
    });
  }

  Future<void> readyLatest() async {
    final latest = starts.entries.last;
    final channel = channels[latest.key]!;
    final response = Completer<ByteData?>();
    await messenger.handlePlatformMessage(
      channel.name,
      channel.codec.encodeMethodCall(
        MethodCall('state', jsonEncode({
          for (final key in ['sessionId', 'instanceId', 'sessionEpoch', 'run'])
            key: latest.value[key],
          'capability': 'ui.render',
          'state': 'ready',
        })),
      ),
      response.complete,
    );
    channel.codec.decodeEnvelope((await response.future)!);
  }

  void dispose() {
    for (final channel in channels.values) {
      messenger.setMockMethodCallHandler(channel, null);
    }
    messenger.setMockMethodCallHandler(SystemChannels.platform_views, null);
  }
}

final class _PanelPackages implements PluginPackageRepository {
  _PanelPackages(this.model);

  final ChatViewModel model;
  final List<Map<String, Object?>> reads = [];

  Map<String, Object?> _scope(String operation) => {
    'operation': operation,
    'sessionId': model.sessionId,
    'epoch': model.captureSettings()?.epoch,
  };

  @override
  Future<List<PluginInstallation>> listInstalled() async {
    reads.add(_scope('listInstalled'));
    return [PluginInstallation(
      manifest: PluginManifest(
        schemaVersion: 1,
        abiVersion: 1,
        id: _grant.id,
        name: '合成回复观察器',
        version: '1.0.0',
        entry: 'main.js',
        capabilities: {PluginCapability.uiRender, PluginCapability.chatRead},
      ),
      digest: _grant.digest,
      installedAt: DateTime.utc(2026),
      grantedCapabilities: {PluginCapability.uiRender, PluginCapability.chatRead},
    )];
  }

  @override
  Future<Map<String, List<int>>> readRuntimeFiles(String id, String digest) async {
    final read = {..._scope('readRuntimeFiles'), 'id': id, 'digest': digest};
    reads.add(read);
    read['returnedFiles'] = ['main.js'];
    return {'main.js': const <int>[]};
  }

  @override
  Future<PluginInstallPreview> preview(List<int> archiveBytes) async =>
      throw StateError('Unexpected package preview');

  @override
  Future<PluginInstallation> confirm(
    PluginInstallPreview preview, {
    required Set<PluginCapability> grants,
    String? expectedDigest,
  }) async => throw StateError('Unexpected package confirmation');

  @override
  Future<List<int>> readFile(String id, String digest, String relativePath) async =>
      throw StateError('Unexpected file read');

  @override
  Future<void> remove(String id, {required String expectedDigest}) async =>
      throw StateError('Unexpected package removal');
}

final class _UnusedPluginStates implements PluginSessionStateRepository {
  @override
  Future<Map<String, String>> read(PluginStateScope scope) async =>
      throw StateError('Storage capability was not granted');

  @override
  Future<String?> get(PluginStateScope scope, String key) async =>
      throw StateError('Storage capability was not granted');

  @override
  Future<void> set(
    PluginStateScope scope,
    String key,
    String value, {
    required bool Function() isCurrent,
  }) async => throw StateError('Storage capability was not granted');
}

final class _Fixture {
  _Fixture(this.model, this.transport, this.bridge, this.draft,
      this.packages, this.notifications);

  final ChatViewModel model;
  final MemoryChatGenerationRepository transport;
  final _RecordingPluginBridge bridge;
  final TextEditingController draft;
  final _PanelPackages packages;
  final List<Map<String, Object?>> notifications;

  String _diagnostics(WidgetTester tester) {
    final token = model.captureSettings();
    final texts = tester.widgetList<Text>(find.byType(Text))
        .map((text) => text.data).whereType<String>().take(6).toList();
    return 'session=${model.sessionId}, epoch=${token?.epoch}, '
        'lifecycle=${tester.binding.lifecycleState}, '
        'dirty=${model.currentSession?.dirty}, '
        'saving=${model.currentSession?.saving}, '
        'grants=${model.currentSession?.pluginGrants}, '
        'active=${token != null && model.isPluginGrantActive(token, _grant)}, '
        'recentReads=${packages.reads.reversed.take(4).toList()}, '
        'notifications=$notifications, '
        'recentStarts=${bridge.starts.values.toList().reversed.take(2).map((start) => {
          'sessionId': start['sessionId'],
          'sessionEpoch': start['sessionEpoch'],
          'instanceId': start['instanceId'],
        }).toList()}, texts=$texts';
  }

  Future<void> mount(WidgetTester tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: ChatPluginPanels(
          model: model,
          packages: packages,
          states: _UnusedPluginStates(),
          draft: draft,
          onOpenSettings: () {},
        ),
      ),
    ));
    await ready(tester, sessionId: _firstSession);
  }

  Future<void> ready(WidgetTester tester, {required String sessionId}) async {
    await tester.pumpAndSettle();
    final reason = _diagnostics(tester);
    expect(tester.takeException(), isNull, reason: reason);
    expect(model.sessionId, sessionId, reason: reason);
    expect(model.currentSession!.pluginGrants, [_grant], reason: reason);
    final token = model.captureSettings();
    expect(token, isNotNull, reason: reason);
    expect(model.isPluginGrantActive(token!, _grant), isTrue, reason: reason);
    final epoch = token.epoch;
    // Production awaits these fakes outside the guarded pump zone. Assert the
    // complete recording here so guard failures cannot become fallback UI.
    expect(packages.reads.where((read) =>
        read['sessionId'] == sessionId && read['epoch'] == epoch).toList(), [
      {'operation': 'listInstalled', 'sessionId': sessionId, 'epoch': epoch},
      {
        'operation': 'readRuntimeFiles',
        'sessionId': sessionId,
        'epoch': epoch,
        'id': _grant.id,
        'digest': _grant.digest,
        'returnedFiles': ['main.js'],
      },
    ], reason: reason);
    expect(packages.reads.where((read) =>
        read['operation'] == 'readRuntimeFiles').map((read) => {
          'id': read['id'],
          'digest': read['digest'],
          'returnedFiles': read['returnedFiles'],
        }), everyElement(equals({
          'id': _grant.id,
          'digest': _grant.digest,
          'returnedFiles': ['main.js'],
        })), reason: reason);
    expect(find.text('合成回复观察器未能载入，检查授权'), findsNothing, reason: reason);
    expect(find.text('插件未能运行，重试'), findsNothing, reason: reason);
    expect(find.byType(PluginRuntimePanel), findsOneWidget, reason: reason);
    final loaded = tester.widget<PluginRuntimePanel>(find.byType(PluginRuntimePanel));
    expect(loaded.runtime.configuration.sessionId, sessionId, reason: reason);
    expect(loaded.runtime.configuration.epoch, epoch, reason: reason);
    expect(bridge.starts, isNotEmpty, reason: reason);
    expect(bridge.viewCreations, hasLength(bridge.starts.length), reason: reason);
    expect(bridge.viewCreations.map((view) => view['viewType']),
        everyElement(localPluginViewType), reason: reason);
    final viewIds = bridge.viewCreations.map((view) => view['id']).toList();
    expect(viewIds, bridge.startOrder, reason: reason);
    expect(viewIds, bridge.starts.keys.toList(), reason: reason);
    final latestStart = bridge.starts.values.last;
    expect(latestStart['sessionId'], sessionId, reason: reason);
    expect(latestStart['sessionEpoch'], epoch, reason: reason);
    expect(latestStart['instanceId'], loaded.runtime.configuration.instanceId,
        reason: reason);
    await bridge.readyLatest();
    await tester.pumpAndSettle();
    final panel = tester.widget<PluginRuntimePanel>(find.byType(PluginRuntimePanel));
    expect(panel.runtime.state.value, PluginRuntimeState.ready);
    expect(bridge.named('draft.changed').last['sessionId'], model.sessionId);
  }

  Future<void> regenerate(WidgetTester tester, String reply) async {
    final previousCalls = transport.calls.length;
    expect(model.regenerateLast(), isTrue);
    await tester.pumpAndSettle();
    expect(transport.calls, hasLength(previousCalls + 1));
    transport.calls.last
      ..text(reply)
      ..finish();
    await tester.pumpAndSettle();
    expect(model.busy, isFalse);
    expect(model.turns.last.assistantText, reply);
    expect(model.turns.last.status, ChatTurnStatus.complete);
  }
}

Future<_Fixture> _createFixture(WidgetTester tester) async {
  final bridge = _RecordingPluginBridge(tester.binding.defaultBinaryMessenger)
    ..install();
  final transport = MemoryChatGenerationRepository();
  final storage = MemoryChatSessionRepository();
  for (final id in [_firstSession, _otherSession]) {
    final session = ChatSession.fromSnapshot(storageSnapshot(
      id: id,
      turns: [ChatTurn(
        id: 'turn-$id',
        userText: '合成历史问题',
        assistantText: '合成历史回复 $id',
        status: ChatTurnStatus.complete,
      )],
    ))..pluginGrants = [_grant];
    storage.records[id] = session.snapshot();
  }
  final model = ChatViewModel(
    connections: MemoryModelConnectionRepository()
      ..connection = const ModelConnection(
        baseUrl: 'https://example.invalid/v1',
        apiKey: '',
        modelId: 'synthetic-model',
      ),
    generation: transport,
    sessions: storage,
  );
  final draft = TextEditingController(text: '合成草稿');
  final packages = _PanelPackages(model);
  final notifications = <Map<String, Object?>>[];
  model.addListener(() {
    final token = model.captureSettings();
    notifications.add({
      'sessionId': model.sessionId,
      'epoch': token?.epoch,
    });
    if (notifications.length > 4) {
      notifications.removeAt(0);
    }
  });
  // addTearDown 在 fake-async 微任务停止刷新后运行，普通 await 会永久挂起；
  // dispose 已发起尽力持久化，清理保持同步。
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    model.dispose();
    unawaited(transport.dispose());
    draft.dispose();
    bridge.dispose();
  });
  await model.ready;
  model.openSession(_firstSession);
  expect(model.sessionId, _firstSession);
  await model.flush();
  return _Fixture(model, transport, bridge, draft, packages, notifications);
}

void main() {
  testWidgets('同一 turn 连续成功重生成各发布一次当前完成正文', (tester) async {
    final fixture = await _createFixture(tester);
    await fixture.mount(tester);
    final turnId = fixture.model.turns.single.id;
    expect(fixture.bridge.named('reply.completed'), isEmpty);

    for (var serial = 1; serial <= 2; serial++) {
      expect(fixture.model.regenerateLast(), isTrue);
      await tester.pumpAndSettle();
      final generation = fixture.transport.calls.last;
      generation.text('当前完成内容 $serial');
      await tester.pumpAndSettle();
      expect(fixture.bridge.named('reply.completed'), hasLength(serial - 1));
      generation.finish();
      await tester.pumpAndSettle();

      final events = fixture.bridge.named('reply.completed');
      expect(events, hasLength(serial));
      expect(events.last['sessionId'], _firstSession);
      expect(events.last['capability'], 'chat.read');
      expect(events.last['payload'], {
        'turnId': turnId,
        'text': '当前完成内容 $serial',
      });

      generation
        ..text('迟到内容')
        ..finish();
      await tester.pumpAndSettle();
      await fixture.model.flush();
      await tester.pumpAndSettle();
      expect(fixture.bridge.named('reply.completed'), hasLength(serial));
      expect(fixture.model.turns.single.assistantText, '当前完成内容 $serial');
    }
    expect(fixture.bridge.named('turn.saved'), isEmpty);
  });

  for (final cancel in [false, true]) {
    testWidgets('空重生成${cancel ? '取消' : '失败'}恢复旧 complete 不发布回复事件', (tester) async {
      final fixture = await _createFixture(tester);
      await fixture.mount(tester);
      await fixture.regenerate(tester, '上次成功正文');
      final before = fixture.model.turns.single;
      final events = List.of(fixture.bridge.named('reply.completed'));
      expect(events, hasLength(1));

      expect(fixture.model.regenerateLast(), isTrue);
      await tester.pumpAndSettle();
      final generation = fixture.transport.calls.last;
      if (cancel) {
        fixture.model.stop();
      } else {
        generation.fail(const ChatFailure(ChatFailureKind.timeout));
      }
      await tester.pumpAndSettle();
      expect(fixture.model.turns.single, same(before));
      expect(fixture.model.turns.single.status, ChatTurnStatus.complete);
      expect(fixture.bridge.named('reply.completed'), events);

      generation
        ..text('取消或失败后的迟到正文')
        ..finish();
      await tester.pumpAndSettle();
      expect(fixture.bridge.named('reply.completed'), events);
    });
  }

  testWidgets('选择备选与保存会话设置不会重复发布成功回复', (tester) async {
    final fixture = await _createFixture(tester);
    await fixture.mount(tester);
    await fixture.regenerate(tester, '本次成功正文');
    final events = List.of(fixture.bridge.named('reply.completed'));
    expect(events, hasLength(1));

    final turnId = fixture.model.turns.single.id;
    expect(fixture.model.selectReply(turnId, 0), isTrue);
    await tester.pumpAndSettle();
    expect(fixture.model.selectReply(turnId, 1), isTrue);
    await tester.pumpAndSettle();
    expect(fixture.bridge.named('reply.completed'), events);

    expect(await fixture.model.setSamplingOverrides(
      fixture.model.captureSettings()!,
      ChatSamplingOverrides({ChatSamplingField.maxTokens: 128}),
      expected: fixture.model.currentSession!.samplingOverrides,
    ), isTrue);
    await tester.pumpAndSettle();
    expect(fixture.bridge.named('reply.completed'), events);
    fixture.draft.text = '设置后插件仍在线';
    await tester.pumpAndSettle();
    expect(fixture.bridge.named('draft.changed').last['payload'], {
      'text': '设置后插件仍在线',
    });
  });

  testWidgets('挂载及切入已有完成历史的会话后同步基线，切回也不重放', (tester) async {
    final fixture = await _createFixture(tester);
    // 在挂载订阅前制造两个不同的 serial，并让另一会话也有 accepted 事件。
    await fixture.regenerate(tester, '首会话挂载前已完成');
    fixture.model.openSession(_otherSession);
    expect(fixture.model.sessionId, _otherSession);
    for (var i = 0; i < 2; i++) {
      expect(fixture.model.send('另一会话历史问题 $i'), isTrue);
      await tester.pumpAndSettle();
      fixture.transport.calls.last
        ..text('另一会话历史完成内容 $i')
        ..finish();
      await tester.pumpAndSettle();
    }
    expect(fixture.model.acceptedTurnSerial, 2);
    expect(fixture.model.completedReplySerial, 2);
    fixture.model.openSession(_firstSession);
    expect(fixture.model.sessionId, _firstSession);
    expect(fixture.model.completedReplySerial, 1);
    await fixture.mount(tester);
    expect(fixture.bridge.named('reply.completed'), isEmpty);
    expect(fixture.bridge.named('turn.saved'), isEmpty);

    for (final id in [_otherSession, _firstSession, _otherSession, _firstSession]) {
      final previousId = fixture.model.sessionId;
      fixture.notifications.clear();
      expect(id, isNot(previousId));
      fixture.model.openSession(id);
      expect(fixture.model.sessionId, id);
      expect(fixture.model.sessionId, isNot(previousId));
      expect(fixture.notifications.where(
        (notification) => notification['sessionId'] == id,
      ), isNotEmpty);
      await fixture.ready(tester, sessionId: id);
      fixture.model.setDraft('切换后通知 ${fixture.bridge.starts.length}');
      await tester.pumpAndSettle();
      expect(fixture.bridge.named('reply.completed'), isEmpty);
      expect(fixture.bridge.named('turn.saved'), isEmpty);
    }

    await fixture.regenerate(tester, '切回后新完成内容');
    final event = fixture.bridge.named('reply.completed').single;
    expect(event['sessionId'], _firstSession);
    expect(event['payload'], {
      'turnId': fixture.model.turns.single.id,
      'text': '切回后新完成内容',
    });
  });
}
