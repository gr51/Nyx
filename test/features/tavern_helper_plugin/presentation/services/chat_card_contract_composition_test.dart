// 组合验证真实卡片平台通道租约、会话宿主、资源快照和受信任生成入口。
import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/core/platform/compatibility/compatibility_assets.dart';
import 'package:nyx/core/platform/compatibility/compatibility_projection.dart';
import 'package:nyx/core/platform/compatibility/compatibility_surface.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/domain/models/worldbook_compatibility.dart';
import 'package:nyx/features/chat_resources/domain/models/worldbook_entry.dart';
import 'package:nyx/features/model_settings/domain/models/model_connection.dart';
import 'package:nyx/features/stories/data/services/chat_session_mapper.dart';
import 'package:nyx/features/stories/domain/models/chat_failure.dart';
import 'package:nyx/features/stories/domain/models/chat_message.dart';
import 'package:nyx/features/stories/domain/models/chat_resource_selection.dart';
import 'package:nyx/features/stories/domain/models/chat_session_snapshot.dart';
import 'package:nyx/features/stories/domain/repositories/chat_session_repository.dart';
import 'package:nyx/features/tavern_helper_plugin/presentation/services/chat_card_script_host.dart';
import 'package:nyx/features/stories/presentation/view_models/chat_view_model.dart';
import 'package:nyx/features/stories/presentation/services/chat_card_session_adapter.dart';
import 'package:nyx/features/tavern_helper_plugin/data/services/jsr_compat_bridge_script.dart';

import '../../../../support/chat_session_storage_fixture.dart';
import '../../../../support/compatibility_web_host_bridge.dart';
import '../../../../support/memory_chat_generation_repository.dart';
import '../../../../support/memory_chat_session_repository.dart';
import '../../../../support/memory_model_connection_repository.dart';
import '../../../../support/memory_resource_catalog_repository.dart';

const _session = 'session-card-contract';
const _book = 'Rain Atlas';
const _document = '<!doctype html><html><body>Fixture</body></html>';
const _viewId = 529;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('start hands the prepared owner snapshot to the first author script', () async {
    final f = await _Composition.create();
    final catalog = Completer<ResourceCatalogSnapshot>();
    f.resources.loadBarrier = catalog.future;
    final launched = f.launch();
    await Future<void>.delayed(Duration.zero);
    expect(f.commands, isEmpty);
    catalog.complete(f.resources.catalog);
    await launched;

    final start = f.commands.single;
    expect(start.method, 'start');
    final arguments = start.arguments as Map;
    expect(arguments['bridgeScript'], isNotNull);
    final frames = arguments['frames'] as List;
    expect(frames.map((dynamic frame) => frame['messageIndex']), [0, 2]);
    final config = _bridgeConfiguration(arguments['bridgeScript'] as String);
    final state = config['state'] as Map;
    final context = state['context'] as Map;
    expect(context['worldbooks'], {
      'status': 'ready',
      'names': [_book],
      'character': {'primary': _book, 'additional': <String>[]},
      'chat': {'status': 'ready', 'name': null},
    });
    expect(context, isNot(contains('message_id')));
    final capabilities = config['hostCapabilities'] as Map;
    expect(capabilities['worldbook.get'], 'partial');
    for (final key in [
      'generate.start',
      'generate.raw',
      'generate.cancel',
      'events.emit',
    ]) {
      expect(capabilities[key], isFalse, reason: key);
    }

    // Author scripts precede DOM ready; lease routing already knows the frame.
    final result = await f.call(2, 'worldbook.get', {'name': _book});
    expect(result, [
      allOf(
        containsPair('uid', 17),
        containsPair('content', 'When it rains, the door opens.'),
      ),
    ]);
    await expectLater(
      f.call(0, 'worldbook.get', {'name': 'Not selected'}),
      _platformError('unavailable'),
    );
    expect(f.resources.loads, 1);
    expect(f.resources.saves, 0);
  });

  test('vars.set acknowledgement and state.flush match the actual persisted revision across two frames', () async {
    final f = await _Composition.create();
    await f.launch();
    await f.ready();
    final revision = f.revision;
    final before = f.sessions.memory.records[_session]!.messageStream;
    final other = f.sessions.memory.records['card-other']!;

    // 可信消息变量 owner 按当前会话的稳定消息/候选写入，来源帧不限制目标楼层。
    expect(
      await f.call(
        2,
        'vars.set',
        _vars(
          revision,
          target: {'type': 'message', 'message_id': 0, 'swipe_id': 0},
        ),
      ),
      {'revision': revision + 1},
    );
    final messageWrite = f.sessions.memory.records[_session]!;
    expect(messageWrite.revision, revision + 1);
    expect(messageWrite.messageStream.opening!.selectedVariables, {'count': 4});
    expect(
      messageWrite.messageStream.messages.map((record) => record.swipes),
      before.messages.map((record) => record.swipes),
    );
    expect(
      messageWrite.messageStream.messages
          .skip(1)
          .map((record) => record.variables),
      before.messages.skip(1).map((record) => record.variables),
    );
    expect(messageWrite.messageStream.chatVariables, isEmpty);
    expect(f.sessions.guardedWrites, 1);
    expect(await f.call(2, 'vars.set', _vars(revision + 1)), {
      'revision': revision + 2,
    });
    expect(await f.call(2, 'state.flush', {'revision': revision + 2}), {
      'revision': revision + 2,
    });
    expect(await f.call(0, 'state.flush', {'revision': revision + 2}), {
      'revision': revision + 2,
    });
    expect(f.sessions.guardedWrites, 2);
    expect(f.sessions.memory.records[_session]!.messageStream.chatVariables, {
      'count': 4,
    });
    expect(f.sessions.memory.records['card-other'], same(other));
    expect(other.messageStream.chatVariables, isEmpty);
    expect(other.messageStream.opening!.selectedVariables, isEmpty);
    expect(await f.surface.syncScriptState(), isTrue);
    final push = f.commands.lastWhere(
      (call) => call.method == 'syncScriptState',
    );
    final pushed = (push.arguments as Map)['state'] as Map;
    expect(pushed['revision'], revision + 2);
    expect((pushed['variables'] as Map)['chat'], {'count': 4});
    expect(((pushed['messages'] as List).first as Map)['swipes_data'], [
      {'count': 4},
    ]);
    expect(
      f.commands.where((call) => call.method == 'replaceProjection'),
      isEmpty,
    );
    expect(f.generation.calls, isEmpty);
  });

  for (final reason in ['cancelled', 'timeout', 'stale']) {
    test(
      '$reason at the channel boundary revokes a pending guarded save',
      () async {
        final f = await _Composition.create();
        await f.launch();
        await f.ready();
        final revision = f.revision;
        final barrier = Completer<void>();
        f.sessions.barrier = barrier.future;
        addTearDown(() {
          if (!barrier.isCompleted) barrier.complete();
        });
        final request = f.request(2, 'vars.set', _vars(revision));
        final rejected = expectLater(
          f.native('scriptRequest', request),
          _platformError(reason),
        );
        await f.sessions.entered.future.timeout(const Duration(seconds: 1));
        final lease = f.leases.single;
        expect(lease.isCurrent(), isTrue);
        if (reason == 'stale') {
          expect(await f.surface.destroyFrame('reply'), isTrue);
        } else {
          await f.native('scriptRequestRevoked', {
            ...request,
            'reason': reason,
          });
        }
        await rejected;
        expect(lease.isCurrent(), isFalse);
        expect((await lease.ended)?.name, reason);
        barrier.complete();
        await f.sessions.settled.future;
        expect(f.sessions.memory.records[_session]!.revision, revision);
        expect(f.revision, revision);
        expect(
          f.sessions.memory.records[_session]!.messageStream.chatVariables,
          isEmpty,
        );
        expect(await f.call(0, 'state.flush', {'revision': revision}), {
          'revision': revision,
        });
      },
    );
  }

  test('catalog invalidation retires the script surface without a session revision change', () async {
    final f = await _Composition.create();
    await f.launch();
    await f.ready();
    final revision = f.revision;
    final read = expectLater(
      f.call(0, 'worldbook.get', {'name': _book}),
      _platformError('closed'),
    );
    f.resources.notifyChanged();
    await read;
    expect(f.resourceChanges, 1);
    expect(f.commands.where((call) => call.method == 'stop'), hasLength(1));
    expect(f.revision, revision);
    expect(f.resources.saves, 0);
    final context = f.host.snapshot()['context'] as Map;
    expect(context['worldbooks'], containsPair('status', 'unavailable'));
  });

  test('author requests do not reach events or generation; only the trusted owner can start and stop', () async {
    final f = await _Composition.create();
    await f.launch();
    await f.ready();
    final revision = f.revision;
    for (final method in [
      'generate.start',
      'generate.raw',
      'generate.cancel',
      'events.emit',
    ]) {
      await expectLater(
        f.call(2, method, const {'event': 'js_generation_started'}),
        _platformError('unavailable'),
      );
    }
    expect(
      f.leases,
      isEmpty,
      reason: 'card methods were rejected before business dispatch',
    );
    expect(f.generation.calls, isEmpty);

    final revoked = Completer<void>();
    addTearDown(() => revoked.complete());
    const prompt = ChatMessage(
      role: ChatMessageRole.user,
      content: 'Fixture prompt',
    );
    final authorization = f.model.authorizeCardGeneration(
      token: f.model.captureSettings()!,
      expectedRevision: revision,
      deadline: DateTime.now().add(const Duration(seconds: 5)),
      isSourceCurrent: () => !revoked.isCompleted,
      sourceRevoked: revoked.future,
      rawMessages: const [prompt],
    );
    expect(authorization, isNotNull);
    final operation = f.model.startCardGeneration(authorization!)!;
    final interrupted = expectLater(
      operation.result,
      throwsA(
        isA<ChatFailure>().having(
          (error) => error.kind,
          'kind',
          ChatFailureKind.interrupted,
        ),
      ),
    );
    final until = DateTime.now().add(const Duration(seconds: 1));
    while (f.generation.calls.isEmpty && DateTime.now().isBefore(until)) {
      await Future<void>.delayed(Duration.zero);
    }
    final generated = f.generation.calls.single;
    expect(
      generated.messages.map((message) => (message.role, message.content)),
      [(prompt.role, prompt.content)],
    );
    await expectLater(
      f.call(2, 'generate.cancel', {}),
      _platformError('unavailable'),
    );
    expect(generated.cancellations, 0);
    f.model.stop();
    await interrupted;
    expect(generated.cancellations, 1);
    expect(f.model.busy, isFalse);
    expect(f.revision, revision);
    expect(f.model.draft, '未发送草稿');
  });
}

Map _bridgeConfiguration(String source) {
  const wrapper = '\n})(';
  expect(source, endsWith(');'));
  final configStart = source.lastIndexOf(wrapper);
  expect(configStart, greaterThan(0));
  return jsonDecode(
    source.substring(configStart + wrapper.length, source.length - 2),
  ) as Map;
}

Map<String, Object?> _vars(
  int revision, {
  Map<String, Object?> target = const {'type': 'chat'},
}) => {
  'opId': '1',
  'expectedRevision': revision,
  'target': target,
  'variables': {'count': 4},
};

Matcher _platformError(String code) => throwsA(
  isA<PlatformException>().having((exception) => exception.code, 'code', code),
);

final class _Composition {
  _Composition(this.model, this.sessions, this.resources, this.generation) {
    host = ChatCardScriptHost(
      chat: ChatCardSessionAdapter(model),
      isCurrent: () => true,
      isAuthorized: () => true,
      onResourcesChanged: () {
        resourceChanges++;
        // The surface owns lease revocation, including async reads already in flight.
        surface.dispose();
      },
    );
    surface = CompatibilitySurface(
      sessionId: _session,
      epoch: 1,
      assets: CompatibilityAssets(),
      projection: CompatibilityProjection(
        messages: [
          CompatibilityMessage(id: 'opening', text: _document, messageIndex: 0),
          CompatibilityMessage(id: 'reply', text: _document, messageIndex: 2),
        ],
      ),
      isCurrent: () => true,
      readScriptState: host.snapshot,
      buildBridgeScript: () => const JsrCompatBridgeScript().generate(
        initialState: host.snapshot(),
        hostCapabilities: JsrCompatBridgeScript.cardHostCapabilities,
      ),
      onLeasedScriptRequest: (frame, documentId, method, params, lease) {
        leases.add(lease);
        return host.dispatchTrusted(
          method,
          params,
          request: ChatCardScriptRequestContext.fromLease(
            messageIndex: frame.messageIndex!,
            lease: lease,
          ),
        );
      },
    );
  }

  final ChatViewModel model;
  final _GuardedStore sessions;
  final MemoryResourceCatalogRepository resources;
  final MemoryChatGenerationRepository generation;
  final bridge = CompatibilityWebHostBridge()..installView(_viewId);
  List<MethodCall> get commands => bridge.commands;
  final leases = <CompatibilityScriptLease>[];
  late final ChatCardScriptHost host;
  late final CompatibilitySurface surface;
  var resourceChanges = 0;
  var _requestId = 0;
  int get revision => model.currentSession!.revision;

  static Future<_Composition> create() async {
    final sessions = _GuardedStore();
    sessions.memory.records[_session] = storageSnapshot(id: _session);
    sessions.memory.records['card-other'] = storageSnapshot(id: 'card-other');
    final resources = MemoryResourceCatalogRepository(
      ResourceCatalogSnapshot(
        worldbooks: [
          Worldbook(
            id: 'rain',
            name: _book,
            entries: [
              WorldbookEntry(
                id: 'gate',
                name: 'Rain gate',
                content: 'When it rains, the door opens.',
                compatibility: WorldbookEntryCompatibility(sourceKey: '17'),
              ),
            ],
          ),
          Worldbook(id: 'unselected', name: 'Not selected', entries: []),
        ],
      ),
    );
    final generation = MemoryChatGenerationRepository();
    final model = ChatViewModel(
      connections: MemoryModelConnectionRepository()
        ..connection = const ModelConnection(
          baseUrl: 'https://offline.invalid/v1',
          apiKey: 'fixture',
          modelId: 'fixture',
        ),
      generation: generation,
      sessions: sessions,
      resources: resources,
    );
    await model.ready;
    model.openSession(_session);
    model.currentSession!.resources = ChatResourceSelection(
      characterWorldbookId: 'rain',
    );
    final f = _Composition(model, sessions, resources, generation);
    addTearDown(() async {
      f.surface.dispose();
      f.host.dispose();
      await model.flush();
      model.dispose();
      await generation.dispose();
      f.bridge.dispose();
    });
    return f;
  }

  Future<void> launch() async {
    await host.prepareWorldbooks();
    expect(await surface.attach(_viewId), isTrue);
  }

  Future<void> ready() async {
    await native('state', {'state': 'ready'});
    expect(await surface.syncScriptState(), isTrue);
  }

  Map<String, Object?> request(
    int index,
    String method,
    Map<String, Object?> params,
  ) {
    final id = index == 0 ? 'opening' : 'reply';
    final requestId = ++_requestId;
    return {
      'id': id,
      'messageIndex': index,
      'selection': 0,
      'documentUrl':
          'https://aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa.invalid/frame/$id/1',
      'documentLeaseId': (index + 1).toRadixString(16).padLeft(48, 'a'),
      'revision': 1,
      'requestId': requestId,
      'requestLeaseId': requestId.toRadixString(16).padLeft(48, '0'),
      'method': method,
      'params': params,
    };
  }

  Future<Object?> call(int index, String method, Map<String, Object?> params) =>
      native('scriptRequest', request(index, method, params));

  Future<Object?> native(String method, Map<String, Object?> payload) async {
    final message = {
      'sessionId': _session,
      'epoch': 1,
      'generation': 1,
      ...payload,
    };
    switch (method) {
      case 'state':
        await bridge.signal(bridge.starts.single, payload['state']! as String);
        return null;
      case 'scriptRequest':
        return bridge.scriptRequest(message);
      case 'scriptRequestRevoked':
        await bridge.revoke(message, payload['reason']! as String);
        return null;
      default:
        throw ArgumentError.value(method);
    }
  }
}

final class _GuardedStore
    implements ChatSessionRepository, ChatSessionGuardedWrite {
  final memory = MemoryChatSessionRepository();
  final entered = Completer<void>();
  final settled = Completer<void>();
  Future<void>? barrier;
  var guardedWrites = 0;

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
    guardedWrites++;
    if (!entered.isCompleted) entered.complete();
    try {
      await barrier;
      if (!isCurrent() ||
          memory.records[snapshot.id]?.revision != expectedRevision) {
        return false;
      }
      memory.records[snapshot.id] = ChatSessionMapper.decode(
        ChatSessionMapper.encodeBytes(snapshot),
        fileId: snapshot.id,
        recoverInterrupted: false,
      );
      return true;
    } finally {
      if (!settled.isCompleted) settled.complete();
    }
  }
}
