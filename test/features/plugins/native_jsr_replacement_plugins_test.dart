// 验证动态剧情事件插件的真实注册表生命周期、候选隔离、推演取消与槽位回收。
import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/features/plugins/domain/models/plugin_abi_v2.dart';
import 'package:nyx/features/plugins/domain/repositories/plugin_session_state_repository.dart';
import 'package:nyx/features/plugins/domain/services/dynamic_story_events_native_plugin.dart';
import 'package:nyx/features/plugins/domain/services/nyx_event_bus.dart';
import 'package:nyx/features/plugins/domain/services/nyx_plugin_sdk.dart';
import 'package:nyx/features/plugins/presentation/widgets/plugin_slot_host.dart';

const _story = DynamicStoryEventsNativePlugin.id;
const _storyKey = DynamicStoryEventsNativePlugin.variableKey;

void main() {
  test('清单可往返，启动只读注册；声明式设置和命令完整可用', () async {
    final fixture = _Fixture();
    addTearDown(fixture.dispose);
    for (final manifest in fixture.manifests) {
      manifest.validate();
      final restored = PluginManifestV2.parseJson(
        jsonEncode(manifest.toJson()),
      );
      expect(restored.toJson(), manifest.toJson());
      expect(
        restored.contributions.slots,
        contains(PluginSlotId.pluginSettings),
      );
    }
    await fixture.start();
    expect(fixture.runtime.activePluginIds, {_story});
    expect(fixture.ports.mutations, 0);
    expect(fixture.ports.requests, isEmpty);
    expect(
      fixture.runtime.promptInjections.values.expand((items) => items),
      isEmpty,
    );
    expect(
      fixture.runtime.commands[_story]!.keys,
      containsAll(['story_event', 'cancel_story_event']),
    );
    for (final item in fixture.runtime.contributionsFor(
      PluginSlotId.pluginSettings,
    )) {
      expect(fixture.runtime.settingsFor(item)!.fields, isNotEmpty);
    }
  });

  test('关闭自动推演仍记录回合，同一消息重生成和重复完成不重复计数', () async {
    final fixture = _Fixture();
    addTearDown(fixture.dispose);
    await fixture.start();
    await fixture.hosts[_story]!.settings.set('enabled', false);
    await _flush();
    fixture.complete('m1', 0, '沿着河岸前行。');
    await _until(() => fixture.storyRecord['turn'] == 1);
    fixture.bus.publish('chat.reply.completed', fixture.sessionId);
    await _flush();
    expect(fixture.storyRecord['turn'], 1);
    fixture.complete('m1', 1, '转向林间小路。');
    await _flush();
    expect(fixture.storyRecord['turn'], 1);
    fixture.ports.select('m1', 0);
    fixture.bus.publish('chat.swipe.changed', fixture.sessionId);
    fixture.bus.publish('chat.reply.completed', fixture.sessionId);
    await _flush();
    expect(fixture.storyRecord['turn'], 1);
    fixture.complete('m2', 0, '抵达下一个路口。');
    await _until(() => fixture.storyRecord['turn'] == 2);
    expect(fixture.ports.requests, isEmpty);
    expect(fixture.runtime.promptInjections[_story], isEmpty);
  });

  test('间隔触发独立 requestRaw，保存冷却历史并单轮注入，手动命令与槽位可复用', () async {
    final fixture = _Fixture();
    addTearDown(fixture.dispose);
    await fixture.start();
    final settings = fixture.hosts[_story]!.settings;
    await settings.set('interval', 2);
    await settings.set('style', '悬疑伏笔');
    await settings.set('intensity', 4);
    await settings.set('promptDepth', 2);
    await _flush();
    fixture.complete('m1', 0, '河边发现残缺的玉佩。');
    await _until(() => fixture.storyRecord['turn'] == 1);
    expect(fixture.ports.requests, isEmpty);
    fixture.complete('m2', 0, '同行者辨认出玉佩的纹样。');
    await _until(() => (fixture.storyRecord['history'] as List?)?.length == 1);
    expect(fixture.storyRecord['lastEventTurn'], 2);
    expect(fixture.ports.requests, hasLength(1));
    final raw = fixture.ports.requests.single;
    expect(raw.stream, isFalse);
    expect(raw.maxTokens, 768);
    expect(raw.systemPrompt, contains('悬疑伏笔'));
    expect(raw.systemPrompt, contains('4/5'));
    expect(raw.messages.map((m) => m.text), contains('同行者辨认出玉佩的纹样。'));
    expect(fixture.ports.legacyGenerations, 0);
    expect(fixture.ports.draft, '未发送草稿');
    final prompt = fixture.injection(_story);
    expect(prompt.ephemeral, isTrue);
    expect(prompt.position, NyxPromptPosition.inChat);
    expect(prompt.depth, 2);
    fixture.bus.publish('chat.reply.completed', fixture.sessionId);
    await _flush();
    expect(fixture.ports.requests, hasLength(1));
    fixture.bus.publish('chat.message.accepted', fixture.sessionId);
    await _until(() => fixture.runtime.promptInjections[_story]!.isEmpty);
    fixture.complete('m3', 0, '众人继续前行。');
    await _until(() => fixture.storyRecord['turn'] == 3);
    expect(fixture.ports.requests, hasLength(1));
    await fixture.command(_story, 'story_event');
    expect(fixture.ports.requests, hasLength(2));
    await fixture.runtime.runAction(
      fixture.slot(_story, PluginSlotId.composerSuggestions, 'suggest-event'),
      {},
    );
    expect(fixture.ports.requests, hasLength(3));
    expect(fixture.storyRecord['history'], hasLength(3));
    expect(fixture.ports.draft, '未发送草稿');
  });

  test('多个入口防重入，取消和设置变更使迟到结果失效，失败可重试', () async {
    final fixture = _Fixture();
    addTearDown(fixture.dispose);
    await fixture.start();
    fixture.ports.rawGate = Completer<String?>();
    final first = fixture.runtime.runAction(
      fixture.slot(_story, PluginSlotId.composerSuggestions, 'suggest-event'),
      {},
    );
    await _until(() => fixture.ports.requests.length == 1);
    await fixture.command(_story, 'story_event');
    expect(fixture.ports.requests, hasLength(1));
    final token = fixture.ports.requests.single.cancellationToken!;
    await fixture.runtime.runAction(
      fixture.slot(_story, PluginSlotId.chatAppBarActions, 'quick-event'),
      {},
    );
    await first;
    expect(token.isCancelled, isTrue);
    fixture.ports.rawGate!.complete(_MemoryPorts.validEvent);
    await _flush();
    expect(fixture.runtime.promptInjections[_story], isEmpty);
    expect(fixture.storyRecord['history'], isNull);

    fixture.ports.rawGate = Completer<String?>();
    final second = fixture.command(_story, 'story_event');
    await _until(() => fixture.ports.requests.length == 2);
    await fixture.hosts[_story]!.settings.set('style', '奇遇冒险');
    await second;
    fixture.ports.rawGate!.complete(_MemoryPorts.validEvent);
    await _flush();
    expect(fixture.storyRecord['history'], isNull);

    fixture.ports.rawGate = null;
    fixture.ports.rawOutput = '{"title":"缺少事件"}';
    await expectLater(
      fixture.command(_story, 'story_event'),
      throwsFormatException,
    );
    expect(fixture.runtime.promptInjections[_story], isEmpty);
    fixture.ports.rawOutput = _MemoryPorts.validEvent;
    await fixture.command(_story, 'story_event');
    expect(fixture.storyRecord['history'], hasLength(1));
  });

  test('推演中的重复完成事件不取消请求或重复计数，失败请求不推进冷却', () async {
    final fixture = _Fixture();
    addTearDown(fixture.dispose);
    await fixture.start();
    await fixture.hosts[_story]!.settings.set('interval', 1);
    await _flush();
    fixture.ports.rawGate = Completer<String?>();
    fixture.complete('m1', 0, '收到一封旧信。');
    await _until(() => fixture.ports.requests.length == 1);
    fixture.bus.publish('chat.reply.completed', fixture.sessionId, {
      'serial': 1,
    });
    await _flush();
    expect(
      fixture.ports.requests.single.cancellationToken!.isCancelled,
      isFalse,
    );
    fixture.ports.rawGate!.complete(_MemoryPorts.validEvent);
    await _until(() => (fixture.storyRecord['history'] as List?)?.length == 1);
    await _flush();
    expect(fixture.ports.requests, hasLength(1));
    expect(fixture.storyRecord['turn'], 1);
    fixture.ports.rawGate = null;
    fixture.ports.rawOutput = 'invalid';
    fixture.complete('m2', 0, '信中出现新的线索。');
    await _until(() => fixture.ports.requests.length == 2);
    await _flush();
    expect(fixture.storyRecord['lastEventTurn'], 1);
    expect(fixture.storyRecord['history'], hasLength(1));
    fixture.ports.rawOutput = _MemoryPorts.validEvent;
    fixture.complete('m3', 0, '继续追查。');
    await _until(() => (fixture.storyRecord['history'] as List?)?.length == 2);
    expect(fixture.storyRecord['lastEventTurn'], 3);
  });

  test('会话隔离、撤销后 Slot/Command/Prompt 全部清除，旧动作和在途生成失效', () async {
    final fixture = _Fixture();
    addTearDown(fixture.dispose);
    await fixture.start();
    fixture.bus.publish('chat.reply.completed', 'session-other');
    await _flush();
    expect(fixture.storyRecord, isEmpty);
    await fixture.command(_story, 'story_event');
    expect(fixture.ports.prompts, hasLength(1));
    final oldCommand = fixture.runtime.commands[_story]!['cancel_story_event']!;
    final oldSlot = fixture.slot(
      _story,
      PluginSlotId.composerSuggestions,
      'suggest-event',
    );
    fixture.ports.rawGate = Completer<String?>();
    final pending = fixture.command(_story, 'story_event');
    final assertion = expectLater(
      pending,
      throwsA(isA<PluginStateException>()),
    );
    await _until(() => fixture.ports.requests.length == 2);
    final token = fixture.ports.requests.last.cancellationToken!;
    await fixture.runtime.reconcile([]);
    await assertion;
    await _flush();
    expect(token.isCancelled, isTrue);
    expect(fixture.runtime.commands, isEmpty);
    expect(fixture.runtime.promptInjections, isEmpty);
    expect(fixture.ports.prompts, isEmpty);
    expect(fixture.runtime.overlay, isNull);
    for (final slot in PluginSlotId.values) {
      expect(fixture.runtime.contributionsFor(slot), isEmpty);
    }
    await expectLater(
      oldCommand.action({}),
      throwsA(isA<PluginStateException>()),
    );
    final mutations = fixture.ports.mutations;
    await fixture.runtime.runAction(oldSlot, {});
    fixture.ports.rawGate!.complete(_MemoryPorts.validEvent);
    fixture.bus.publish('chat.reply.completed', fixture.sessionId);
    await _flush();
    expect(fixture.ports.mutations, mutations);
    expect(fixture.ports.prompts, isEmpty);
    await fixture.start();
    expect(fixture.runtime.commands[_story], hasLength(2));
  });

  test('候选在推演期间切换且未发事件时仍拒绝迟到结果，历史保留有界', () async {
    final fixture = _Fixture();
    addTearDown(fixture.dispose);
    fixture.ports.setMessage('m1', 0, '原始剧情');
    await fixture.start();
    fixture.ports.rawGate = Completer<String?>();
    final pending = fixture.command(_story, 'story_event');
    await _until(() => fixture.ports.requests.isNotEmpty);
    fixture.ports.setMessage('m1', 1, '另一条剧情');
    fixture.ports.rawGate!.complete(_MemoryPorts.validEvent);
    await pending;
    expect(fixture.runtime.promptInjections[_story], isEmpty);
    fixture.ports.rawGate = null;
    for (var i = 0; i < 18; i++) {
      fixture.ports.rawOutput = jsonEncode({
        'title': '事件$i',
        'event': '独立线索$i',
      });
      await fixture.command(_story, 'story_event');
    }
    final history = fixture.storyRecord['history'] as List;
    expect(history, hasLength(DynamicStoryEventsNativePlugin.historyLimit));
    expect((history.first as Map)['title'], '事件2');
    expect((history.last as Map)['title'], '事件17');
  });

  testWidgets('声明式贡献由真实 Flutter Slot 渲染，点击快捷入口并在撤销后消失', (tester) async {
    final fixture = _Fixture();
    addTearDown(fixture.dispose);
    fixture.ports.setMessage('m1', 0, '山间相遇');
    await fixture.start();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PluginSlotScope(
            registry: fixture.runtime,
            child: const Column(
              children: [
                PluginSlotHost(
                  slot: PluginSlotId.messageAfterContent,
                  contextData: {
                    'sourceMessageId': 'm1',
                    'sourceSwipeIndex': 0,
                    'role': 'assistant',
                  },
                ),
                PluginSlotHost(slot: PluginSlotId.composerToolbar),
                PluginSlotHost(slot: PluginSlotId.composerSuggestions),
                PluginSlotHost(slot: PluginSlotId.chatAppBarActions),
                PluginSlotHost(slot: PluginSlotId.chatOverlay),
              ],
            ),
          ),
        ),
      ),
    );
    expect(find.text('推演下一轮事件'), findsOneWidget);
    await tester.tap(find.text('推演下一轮事件'));
    await tester.pumpAndSettle();
    expect(fixture.ports.requests, hasLength(1));
    expect(fixture.injection(_story).ephemeral, isTrue);
    await fixture.runtime.reconcile([]);
    await tester.pumpAndSettle();
    expect(find.text('推演下一轮事件'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}

Map<String, Object?> _copy(Map<String, Object?> value) =>
    (jsonDecode(jsonEncode(value)) as Map).cast<String, Object?>();

Future<void> _flush() async {
  for (var i = 0; i < 12; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

Future<void> _until(bool Function() predicate) async {
  for (var i = 0; i < 200; i++) {
    if (predicate()) return;
    await Future<void>.delayed(const Duration(milliseconds: 1));
  }
  fail('插件异步工作未在限定时间内完成');
}

final class _Fixture {
  _Fixture() {
    runtime = NyxPluginRuntimeRegistry(
      sessionId: sessionId,
      eventBus: bus,
      stateRepository: states,
      ports: ports,
      startPlugin: (release, nyx) async {
        hosts[release.manifest.id] = nyx;
        await DynamicStoryEventsNativePlugin.start(release, nyx);
      },
    );
  }
  final sessionId = 'session-native-replacements';
  final bus = NyxEventBus();
  final states = _MemoryStates();
  final ports = _MemoryPorts();
  final hosts = <String, NyxPluginHostContext>{};
  final manifests = [DynamicStoryEventsNativePlugin.manifest()];
  late final NyxPluginRuntimeRegistry runtime;

  Future<void> start() async {
    await runtime.reconcile([
      for (final manifest in manifests)
        NyxPluginRelease(
          manifest: manifest,
          digest: 'a' * 64,
          grantedPermissions: manifest.contributions.permissions,
        ),
    ]);
    await Future<void>.value();
  }

  Future<void> command(String plugin, String name) async =>
      runtime.commands[plugin]![name]!.action({});
  void complete(String id, int swipe, String text) {
    ports.setMessage(id, swipe, text);
    bus.publish('chat.reply.completed', sessionId, {
      'serial': bus.latestCursor + 1,
    });
  }

  Map<String, Object?> get storyRecord {
    final record = ports.scope(NyxVariableScope.chat)[_storyKey];
    return record is Map ? record.cast<String, Object?>() : {};
  }

  NyxPromptInjection injection(String plugin) =>
      runtime.promptInjections[plugin]!.single;
  PluginSlotContribution slot(String plugin, PluginSlotId slot, String id) =>
      runtime
          .contributionsFor(slot)
          .singleWhere(
            (item) => item.pluginId == plugin && item.contributionId == id,
          );
  void dispose() {
    runtime.dispose();
    bus.dispose();
  }
}

/// 所有基础端口均显式实现；作用域以消息与候选绑定，撤销清理允许使用旧租约。
final class _MemoryPorts
    implements
        NyxPluginHostPorts,
        NyxPluginScopedVariablePorts,
        NyxPluginPromptPorts,
        NyxPluginRawGenerationPorts {
  static const validEvent = '{"title":"月下赠灯","event":"同行者递来一盏灯，留下可回应的关心。"}';
  final _scopes = <String, Map<String, Object?>>{};
  final _legacyVariables = <String, Object?>{};
  final _legacyPrompts = <String, String>{};
  final _messages = <String, Map<int, String>>{};
  final _selected = <String, int>{};
  String? _boundMessage;
  int _boundSwipe = 0;
  final prompts = <String, NyxPromptInjection>{};
  final requests = <NyxRawGenerationRequest>[];
  Completer<String?>? rawGate;
  String? rawOutput = validEvent;
  String draft = '未发送草稿';
  int mutations = 0, legacyGenerations = 0;
  void _check(NyxPluginAccess access) {
    if (!access.isCurrent) {
      throw const PluginStateException(PluginStateIssue.stale);
    }
    if (access.sessionId != 'session-native-replacements') {
      throw StateError('会话错误');
    }
  }

  String _namespace(NyxPluginAccess access, String key) =>
      '${access.sessionId}/${access.pluginId}/${access.digest}/$key';
  String _scopeKey(NyxVariableScope scope, String? message, int swipe) =>
      switch (scope) {
        NyxVariableScope.global => 'global',
        NyxVariableScope.character => 'character:hero',
        NyxVariableScope.chat => 'chat:session-native-replacements',
        NyxVariableScope.message =>
          'message:${message ?? (throw StateError('缺少楼层'))}',
        NyxVariableScope.swipe =>
          'swipe:${message ?? (throw StateError('缺少楼层'))}:$swipe',
      };
  Map<String, Object?> scope(NyxVariableScope scope) =>
      scopeAt(scope, _boundMessage, _boundSwipe);
  Map<String, Object?> scopeAt(
    NyxVariableScope scope,
    String? message,
    int swipe,
  ) => _copy(_scopes[_scopeKey(scope, message, swipe)] ?? {});
  void seed(NyxVariableScope scope, Map<String, Object?> values) =>
      _scopes[_scopeKey(scope, _boundMessage, _boundSwipe)] = _copy(values);
  void setMessage(String id, int swipe, String text) {
    (_messages[id] ??= {})[swipe] = text;
    select(id, swipe);
  }

  void select(String id, int swipe) {
    _boundMessage = id;
    _boundSwipe = swipe;
    _selected[id] = swipe;
  }

  @override
  Future<Map<String, Object?>> readScope(
    NyxPluginAccess access,
    NyxVariableScope scope,
  ) async {
    _check(access);
    return this.scope(scope);
  }

  @override
  Future<void> replaceScope(
    NyxPluginAccess access,
    NyxVariableScope scope,
    Map<String, Object?> values,
  ) async {
    _check(access);
    mutations++;
    seed(scope, values);
  }

  @override
  Future<Object?> readVariable(NyxPluginAccess access, String key) async {
    _check(access);
    return _legacyVariables[_namespace(access, key)];
  }

  @override
  Future<void> writeVariable(
    NyxPluginAccess access,
    String key,
    Object? value,
  ) async {
    _check(access);
    mutations++;
    _legacyVariables[_namespace(access, key)] = value;
  }

  @override
  Future<List<NyxPluginMessage>> readMessages(
    NyxPluginAccess access, {
    required int limit,
  }) async {
    _check(access);
    final messages = [
      for (final entry in _messages.entries)
        NyxPluginMessage(
          id: entry.key,
          role: 'assistant',
          text: entry.value[_selected[entry.key]]!,
          swipeIndex: _selected[entry.key]!,
        ),
    ];
    return messages
        .skip((messages.length - limit).clamp(0, messages.length))
        .toList();
  }

  @override
  Future<void> setDraft(NyxPluginAccess access, String text) async {
    _check(access);
    mutations++;
    draft = text;
  }

  @override
  Future<String?> readPrompt(NyxPluginAccess access, String key) async {
    _check(access);
    return _legacyPrompts[_namespace(access, key)];
  }

  @override
  Future<void> setPrompt(
    NyxPluginAccess access,
    String key,
    String? text,
  ) async {
    _check(access);
    mutations++;
    if (text == null) {
      _legacyPrompts.remove(_namespace(access, key));
    } else {
      _legacyPrompts[_namespace(access, key)] = text;
    }
  }

  @override
  Future<void> injectPrompt(
    NyxPluginAccess access,
    NyxPromptInjection injection,
  ) async {
    _check(access);
    mutations++;
    prompts[_namespace(access, injection.key)] = injection;
  }

  @override
  Future<void> uninjectPrompt(NyxPluginAccess access, String key) async {
    prompts.remove(_namespace(access, key));
  }

  @override
  Future<String?> requestRaw(
    NyxPluginAccess access,
    NyxRawGenerationRequest request,
  ) async {
    _check(access);
    requests.add(request);
    return rawGate == null ? rawOutput : rawGate!.future;
  }

  @override
  Stream<String> streamRaw(
    NyxPluginAccess access,
    NyxRawGenerationRequest request,
  ) async* {
    final result = await requestRaw(access, request);
    if (result != null &&
        access.isCurrent &&
        request.cancellationToken?.isCancelled != true) {
      yield result;
    }
  }

  @override
  Future<String?> generate(NyxPluginAccess access, String prompt) async {
    _check(access);
    legacyGenerations++;
    return rawOutput;
  }

  @override
  Future<List<Map<String, Object?>>> readTable(
    NyxPluginAccess access,
    String table,
  ) async {
    _check(access);
    throw StateError('动态剧情事件不应读取表格');
  }

  @override
  Future<void> replaceTable(
    NyxPluginAccess access,
    String table,
    List<Map<String, Object?>> rows,
  ) async {
    _check(access);
    throw StateError('动态剧情事件不应写入表格');
  }

  @override
  Future<List<int>> readAsset(
    NyxPluginAccess access,
    String relativePath,
  ) async {
    _check(access);
    return utf8.encode('memory asset');
  }

  @override
  Future<NyxPluginNetworkResponse> sendNetwork(
    NyxPluginAccess access,
    NyxPluginNetworkRequest request,
  ) async {
    _check(access);
    return NyxPluginNetworkResponse(statusCode: 200, body: '');
  }
}

final class _MemoryStates implements PluginSessionStateRepository {
  final values = <String, Map<String, String>>{};
  String _key(PluginStateScope scope) =>
      '${scope.sessionId}/${scope.pluginId}/${scope.digest}';
  @override
  Future<Map<String, String>> read(PluginStateScope scope) async =>
      Map.of(values[_key(scope)] ?? {});
  @override
  Future<String?> get(PluginStateScope scope, String key) async =>
      values[_key(scope)]?[key];
  @override
  Future<void> set(
    PluginStateScope scope,
    String key,
    String value, {
    required bool Function() isCurrent,
  }) async {
    if (!isCurrent()) throw const PluginStateException(PluginStateIssue.stale);
    (values[_key(scope)] ??= {})[key] = value;
  }
}
