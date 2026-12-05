// 验证卡片通过原生文档租约回填真实草稿，拒绝陈旧修订与跨会话写入且不发送。
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/core/platform/compatibility/compatibility_script_lease.dart';
import 'package:nyx/features/stories/presentation/view_models/chat_view_model.dart';
import 'package:nyx/features/stories/presentation/services/chat_card_session_adapter.dart';
import 'package:nyx/features/tavern_helper_plugin/presentation/services/chat_card_script_host.dart';

import '../../../../support/chat_session_storage_fixture.dart';
import '../../../../support/memory_chat_generation_repository.dart';
import '../../../../support/memory_chat_session_repository.dart';
import '../../../../support/memory_model_connection_repository.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('native draft fill updates actual composer without creating messages or generation', () async {
    final f = await _Fixture.create();
    final revision = f.model.currentSession!.revision;
    final count = f.model.currentSession!.messageStream.messages.length;
    final before = await f.call('chat.draft.get', const {}) as Map;
    expect(before, {'text': '', 'draftRevision': 0});
    final result = await f.call('chat.draft.set', {
      'text': '选择一条不自动发送的路线',
      'expectedDraftRevision': before['draftRevision'],
    }) as Map;
    expect(result['text'], '选择一条不自动发送的路线');
    expect(result['draftRevision'], 1);
    expect(f.model.draft, '选择一条不自动发送的路线');
    expect(f.model.currentSession!.revision, revision + 1);
    expect(f.model.currentSession!.messageStream.messages.length, count);
    expect(f.generation.calls, isEmpty);
  });

  test('stale draft cannot overwrite a newer user edit', () async {
    final f = await _Fixture.create();
    f.model.setDraft('user typed this');
    await expectLater(
      f.call('chat.draft.set', {
        'text': 'old choice',
        'expectedDraftRevision': 0,
      }),
      throwsA(
        isA<CompatibilityScriptLeaseRejection>().having(
          (e) => e.code,
          'code',
          'stale',
        ),
      ),
    );
    expect(f.model.draft, 'user typed this');
    expect(f.generation.calls, isEmpty);
  });

  test(
    'closed activation, invalid values and unleased calls do not change draft',
    () async {
      final f = await _Fixture.create();
      for (final params in [
        {'text': 'a', 'expectedDraftRevision': -1},
        {'text': 42, 'expectedDraftRevision': 0},
        {'text': 'a', 'expectedDraftRevision': 0, 'send': true},
        {'text': 'a' * 65537, 'expectedDraftRevision': 0},
      ]) {
        await expectLater(
          f.call('chat.draft.set', params),
          throwsA(isA<CompatibilityScriptLeaseRejection>()),
        );
      }
      await expectLater(
        f.host.dispatchNativeTrusted(
          'chat.draft.set',
          {'text': 'no lease', 'expectedDraftRevision': 0},
          request: ChatCardScriptRequestContext(
            messageIndex: 0,
            documentId: 'unleased',
            isCurrent: () => true,
            deadline: DateTime.now().add(const Duration(seconds: 1)),
            revoked: Completer<void>().future,
          ),
        ),
        throwsA(isA<StateError>()),
      );
      f.active = false;
      await expectLater(
        f.call('chat.draft.set', {
          'text': 'closed',
          'expectedDraftRevision': 0,
        }),
        throwsA(isA<CompatibilityScriptLeaseRejection>()),
      );
      expect(f.model.draft, isEmpty);
      expect(f.generation.calls, isEmpty);
    },
  );

  test('switching session rejects the old card host', () async {
    final f = await _Fixture.create();
    f.model.openSession('other');
    await expectLater(
      f.call('chat.draft.set', {
        'text': 'wrong session',
        'expectedDraftRevision': 0,
      }),
      throwsA(isA<CompatibilityScriptLeaseRejection>()),
    );
    expect(f.model.draft, isEmpty);
    expect(f.generation.calls, isEmpty);
  });
}

final class _Fixture {
  _Fixture(this.model, this.generation) {
    leases.beginGeneration(1);
    host = ChatCardScriptHost(
      chat: ChatCardSessionAdapter(model),
      isCurrent: () => active,
      isAuthorized: () => true,
    );
  }
  final ChatViewModel model;
  final MemoryChatGenerationRepository generation;
  late final ChatCardScriptHost host;
  final leases = CompatibilityScriptLeaseRegistry();
  var active = true;
  var sequence = 0;

  static Future<_Fixture> create() async {
    final sessions = MemoryChatSessionRepository();
    sessions.records['card'] = storageSnapshot(id: 'card', draft: '');
    sessions.records['other'] = storageSnapshot(id: 'other', draft: '');
    final generation = MemoryChatGenerationRepository();
    final model = ChatViewModel(
      connections: MemoryModelConnectionRepository(),
      generation: generation,
      sessions: sessions,
    );
    await model.ready;
    model.openSession('card');
    final f = _Fixture(model, generation);
    addTearDown(() async {
      f.host.dispose();
      f.leases.revokeAll(CompatibilityScriptRevocation.closed);
      model.dispose();
      await generation.dispose();
    });
    return f;
  }

  Future<Object?> call(String method, Map<String, Object?> params) {
    final id = ++sequence;
    return leases.run(
      (
        sessionId: 'card',
        epoch: 1,
        generation: 1,
        frameId: 'opening',
        documentUrl: 'https://offline.invalid/frame/opening/1',
        revision: 1,
        requestId: id,
        requestLeaseId: id.toRadixString(16).padLeft(48, '0'),
        documentLeaseId: 'a' * 48,
      ),
      isCurrent: () => active,
      dispatch: (lease) => host.dispatchNativeTrusted(
        method,
        params,
        request: ChatCardScriptRequestContext.fromLease(
          messageIndex: 0,
          lease: lease,
        ),
      ),
    );
  }
}
