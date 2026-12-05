// 验证 Nyx JSR 原生端口经真实聊天宿主读写会话并进入生成管线。
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/features/plugins/domain/models/plugin_abi_v2.dart';
import 'package:nyx/features/plugins/domain/models/plugin_session_policy.dart';
import 'package:nyx/features/plugins/domain/repositories/plugin_session_state_repository.dart';
import 'package:nyx/features/plugins/domain/services/nyx_plugin_sdk.dart';
import 'package:nyx/features/stories/presentation/services/chat_native_plugin_host.dart';
import 'package:nyx/features/stories/presentation/view_models/chat_view_model.dart';
import 'package:nyx/features/model_settings/domain/models/model_connection.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/domain/models/worldbook_entry.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';
import 'package:nyx/features/library/domain/repositories/character_repository.dart';
import 'package:nyx/features/library/domain/repositories/character_variable_repository.dart';
import 'package:nyx/features/stories/domain/models/chat_failure.dart';
import 'package:nyx/features/stories/domain/models/chat_message.dart';
import 'package:nyx/features/stories/domain/repositories/global_variable_repository.dart';
import 'package:nyx/features/stories/domain/models/variable_address.dart';
import 'package:nyx/features/stories/domain/services/variable_document_owner.dart';
import 'package:nyx/features/stories/domain/models/variable_snapshot.dart';
import 'package:nyx/features/stories/domain/services/variable_write_port.dart';

import '../../../../support/chat_session_storage_fixture.dart';
import '../../../../support/memory_chat_generation_repository.dart';
import '../../../../support/memory_chat_session_repository.dart';
import '../../../../support/memory_model_connection_repository.dart';
import '../../../../support/memory_resource_catalog_repository.dart';

void main() {
  testWidgets('多作用域变量及稳定消息 ID 操作持久化到当前会话', (tester) async {
    final fixture = await _mount(tester);
    await fixture.host.start();
    final plugin = fixture.plugin();

    await plugin.variables.patchScope(NyxVariableScope.chat, {
      'kept': 'yes',
      'removed': 'before',
    });
    await plugin.variables.patchScope(NyxVariableScope.chat, {
      'removed': null,
      'added': 7,
    });
    expect(await plugin.variables.readScope(NyxVariableScope.chat), {
      'kept': 'yes',
      'added': 7,
    });

    final inserted = await plugin.chat.insertMessage(
      const NyxPluginMessage(
        id: 'draft-id',
        role: 'assistant',
        text: '候选 A',
        swipes: ['候选 A', '候选 B'],
      ),
    );
    expect(inserted.id, startsWith('msg-'));
    await plugin.chat.selectSwipe(inserted.id, 1);
    expect(
      (await plugin.chat.readMessages())
          .singleWhere((m) => m.id == inserted.id)
          .text,
      '候选 B',
    );
    await plugin.chat.setMessageHidden(inserted.id, true);
    expect(
      (await plugin.chat.readMessages())
          .singleWhere((m) => m.id == inserted.id)
          .hidden,
      isTrue,
    );
    final saved = fixture.sessions.records['session-jsr']!;
    expect(saved.messageStream.chatVariables, {'kept': 'yes', 'added': 7});
    expect(
      saved.messageStream.messages.any((message) => message.id == inserted.id),
      isTrue,
    );
    final linked = (await plugin.chat.readMessages()).firstWhere(
      (message) =>
          message.role == 'assistant' &&
          message.id != inserted.id &&
          message.id != 'msg-opening',
    );
    await plugin.chat.updateMessage(
      linked.id,
      NyxPluginMessage(id: linked.id, role: linked.role, text: '按 ID 更新'),
    );
    await plugin.chat.setMessageHidden(linked.id, true);
    await plugin.chat.setMessageHidden(linked.id, false);
    await plugin.chat.addSwipe(linked.id, '新增候选');
    expect(
      (await plugin.chat.readMessages())
          .singleWhere((m) => m.id == linked.id)
          .text,
      '新增候选',
    );
    await plugin.chat.selectSwipe(linked.id, 0);
    expect(
      (await plugin.chat.readMessages())
          .singleWhere((m) => m.id == linked.id)
          .text,
      '按 ID 更新',
    );
    await plugin.chat.deleteMessage(inserted.id);
    expect(
      (await plugin.chat.readMessages()).map((m) => m.id),
      isNot(contains(inserted.id)),
    );
    await plugin.chat.deleteMessage(linked.id);
    expect(
      (await plugin.chat.readMessages()).map((m) => m.id),
      isNot(contains(linked.id)),
    );
  });

  testWidgets('异步变量事务可重入读取，回调拿到可变副本并原子提交', (tester) async {
    final fixture = await _mount(tester);
    await fixture.host.start();
    final plugin = fixture.plugin();
    await plugin.variables.replaceScope(NyxVariableScope.chat, {
      'nested': {'count': 1},
    });
    await plugin.variables.updateVariablesAsync(NyxVariableScope.chat, (
      current,
    ) async {
      (current['nested'] as Map<String, Object?>)['count'] = 2;
      expect(await plugin.variables.readScope(NyxVariableScope.chat), {
        'nested': {'count': 1},
      });
      return current;
    });
    expect(await plugin.variables.readScope(NyxVariableScope.chat), {
      'nested': {'count': 2},
    });
    expect(
      fixture.sessions.records['session-jsr']!.messageStream.chatVariables,
      {
        'nested': {'count': 2},
      },
    );
  });

  for (final scope in NyxVariableScope.values.where(
    (scope) => scope != NyxVariableScope.chat,
  )) {
    testWidgets('异步 ${scope.name} 变量事务成功提交后不误报租约失效', (tester) async {
      final fixture = await _mount(tester, global: _GlobalVariables());
      await fixture.host.start();
      final plugin = fixture.plugin();
      await plugin.variables.replaceScope(scope, {
        'nested': {'count': 1},
      });
      await plugin.variables.updateVariablesAsync(scope, (current) async {
        (current['nested'] as Map<String, Object?>)['count'] = 2;
        expect(await plugin.variables.readScope(scope), {
          'nested': {'count': 1},
        });
        return current;
      });
      expect(await plugin.variables.readScope(scope), {
        'nested': {'count': 2},
      });
      expect(fixture.host.isCurrent, isTrue);
      expect(plugin.isCurrent, isTrue);
    });
  }

  testWidgets('异步变量事务不覆盖回调等待期间的新版本', (tester) async {
    final fixture = await _mount(tester);
    await fixture.host.start();
    final plugin = fixture.plugin();
    await plugin.variables.replaceScope(NyxVariableScope.chat, {'count': 1});
    final entered = Completer<void>();
    final gate = Completer<void>();
    final pending = plugin.variables.updateVariablesAsync(
      NyxVariableScope.chat,
      (current) async {
        entered.complete();
        await gate.future;
        return {'count': 99};
      },
    );
    final assertion = expectLater(pending, throwsStateError);
    await entered.future;
    await plugin.variables.patchScope(NyxVariableScope.chat, {'count': 2});
    gate.complete();
    await assertion;
    expect(await plugin.variables.readScope(NyxVariableScope.chat), {
      'count': 2,
    });
    expect(
      fixture.sessions.records['session-jsr']!.messageStream.chatVariables,
      {'count': 2},
    );
  });

  testWidgets('异步变量事务在取消或插件暂停后不再写入', (tester) async {
    final fixture = await _mount(tester);
    await fixture.host.start();
    final plugin = fixture.plugin();
    await plugin.variables.replaceScope(NyxVariableScope.chat, {'count': 1});
    for (final pause in [false, true]) {
      final entered = Completer<void>();
      final gate = Completer<void>();
      var current = true;
      final pending = plugin.variables.updateVariablesAsync(
        NyxVariableScope.chat,
        (values) async {
          entered.complete();
          await gate.future;
          return {'count': 99};
        },
        checkCurrent: () {
          if (!current) throw StateError('task cancelled');
        },
      );
      final assertion = expectLater(
        pending,
        pause
            ? throwsA(
                isA<PluginStateException>().having(
                  (error) => error.issue,
                  'issue',
                  PluginStateIssue.stale,
                ),
              )
            : throwsStateError,
      );
      await entered.future;
      if (pause) {
        await fixture.host.registry.pause('jsr-host-test');
      } else {
        current = false;
      }
      gate.complete();
      await assertion;
      expect(
        fixture.sessions.records['session-jsr']!.messageStream.chatVariables,
        {'count': 1},
      );
    }
  });

  testWidgets('异步变量事务固定 swipe owner，不把旧快照写到新候选', (tester) async {
    final fixture = await _mount(tester);
    await fixture.host.start();
    final plugin = fixture.plugin();
    final message = await plugin.chat.insertMessage(
      const NyxPluginMessage(
        id: 'draft',
        role: 'assistant',
        text: '候选 A',
        swipes: ['候选 A', '候选 B'],
      ),
    );
    await plugin.variables.replaceScope(NyxVariableScope.swipe, {'owner': 'A'});
    final entered = Completer<void>();
    final gate = Completer<void>();
    final pending = plugin.variables.updateVariablesAsync(
      NyxVariableScope.swipe,
      (current) async {
        entered.complete();
        await gate.future;
        return {'owner': 'stale'};
      },
    );
    final assertion = expectLater(pending, throwsStateError);
    await entered.future;
    await plugin.chat.selectSwipe(message.id, 1);
    gate.complete();
    await assertion;
    expect(await plugin.variables.readScope(NyxVariableScope.swipe), isEmpty);
    await plugin.chat.selectSwipe(message.id, 0);
    expect(await plugin.variables.readScope(NyxVariableScope.swipe), {
      'owner': 'A',
    });
  });

  testWidgets('结构化提示预览不消费，一次成功发送后消费 ephemeral', (tester) async {
    final fixture = await _mount(tester);
    await fixture.host.start();
    final plugin = fixture.plugin();
    final injection = NyxPromptInjection(
      key: 'battle.state',
      content: '先检查当前战斗状态',
      position: NyxPromptPosition.inChat,
      depth: 2,
      order: -3,
    );
    await plugin.prompt.inject(injection);
    await plugin.prompt.inject(
      NyxPromptInjection(
        key: 'before',
        content: '首部注入',
        position: NyxPromptPosition.beforePrompt,
        role: 'user',
        ephemeral: false,
      ),
    );
    await plugin.prompt.inject(
      NyxPromptInjection(
        key: 'after',
        content: '尾部注入',
        position: NyxPromptPosition.afterPrompt,
        role: 'assistant',
        ephemeral: false,
      ),
    );
    await plugin.prompt.inject(
      NyxPromptInjection(
        key: 'earlier',
        content: '同深度较早',
        position: NyxPromptPosition.inChat,
        depth: 2,
        order: -4,
      ),
    );
    final extra = await plugin.chat.insertMessage(
      const NyxPluginMessage(
        id: 'extra',
        role: 'assistant',
        text: '额外楼层进入真实历史',
      ),
    );
    final beforeTurns = fixture.model.currentSession!.turns.length;
    final previewRequest = fixture.model.capturePromptPreview()!;
    final preview = await fixture.model.previewCurrentRequest(previewRequest);
    expect(preview!.requestText, contains('先检查当前战斗状态'));
    // 账本每次注册都会重建实例，按字段核对而非对象身份。
    final listed = (await plugin.prompt.listInjections()).singleWhere(
      (item) => item.key == injection.key,
    );
    expect(listed.content, injection.content);
    expect(listed.role, injection.role);
    expect(listed.position, injection.position);
    expect(listed.depth, injection.depth);
    expect(listed.order, injection.order);
    expect(listed.ephemeral, injection.ephemeral);
    expect(fixture.host.activePromptInjections(), hasLength(4));

    expect(fixture.model.send('现在怎么办？'), isTrue);
    await tester.pump();
    final generation = fixture.generation.calls.single;
    expect(
      generation.messages.map((message) => message.content).join('\n'),
      contains('先检查当前战斗状态'),
    );
    final contents = generation.messages.map((m) => m.content).toList();
    expect(contents.first, '首部注入');
    expect(generation.messages.first.role, ChatMessageRole.user);
    expect(contents.last, '尾部注入');
    expect(generation.messages.last.role, ChatMessageRole.assistant);
    final early = contents.indexWhere((text) => text.contains('同深度较早'));
    expect(contents[early], '同深度较早\n先检查当前战斗状态');
    expect(contents[early + 1], '额外楼层进入真实历史');
    expect(contents[early + 2], '现在怎么办？');
    expect(
      preview.messages.map((m) => (m.role, m.content)),
      generation.messages.map((m) => (m.role, m.content)),
    );
    generation.text('先观察敌人动作。');
    generation.finish();
    await tester.pumpAndSettle();
    expect(fixture.host.activePromptInjections().map((item) => item.key), [
      'before',
      'after',
    ]);
    expect(
      fixture.sessions.records['session-jsr']!.turns,
      hasLength(beforeTurns + 1),
    );
    await plugin.chat.deleteMessage(extra.id);
  });

  testWidgets('全局和角色作用域写穿权威仓库，缺少存储时明确拒绝', (tester) async {
    final global = _GlobalVariables();
    final characters = _Characters();
    final fixture = await _mount(
      tester,
      global: global,
      characters: characters,
    );
    await fixture.host.start();
    final plugin = fixture.plugin();
    await plugin.variables.replaceScope(NyxVariableScope.global, {
      'old': 1,
      'kept': 2,
    });
    await plugin.variables.patchScope(NyxVariableScope.global, {
      'old': null,
      'new': 3,
    });
    expect(await plugin.variables.readScope(NyxVariableScope.global), {
      'kept': 2,
      'new': 3,
    });
    expect(global.state.revision, 2);
    await plugin.variables.replaceScope(NyxVariableScope.character, {
      'mood': 'calm',
    });
    await plugin.variables.patchScope(NyxVariableScope.character, {
      'mood': 'ready',
      'count': 1,
    });
    expect(await plugin.variables.readScope(NyxVariableScope.character), {
      'mood': 'ready',
      'count': 1,
    });
    expect(characters.owner.state.revision, 2);
    expect(fixture.model.currentSession!.messageStream.chatVariables, isEmpty);
    expect(global.state.values.keys, [VariableAddress.global()]);
  });

  testWidgets('无共享仓库返回错误，脱离库的角色变量保存到当前会话', (tester) async {
    final fixture = await _mount(tester);
    await fixture.host.start();
    final plugin = fixture.plugin();
    await expectLater(
      plugin.variables.readScope(NyxVariableScope.global),
      throwsStateError,
    );
    await expectLater(
      plugin.variables.replaceScope(NyxVariableScope.global, {'x': 1}),
      throwsStateError,
    );
    await plugin.variables.replaceScope(NyxVariableScope.character, {
      'detached': true,
    });
    expect(await plugin.variables.readScope(NyxVariableScope.character), {
      'detached': true,
    });
    expect(
      fixture.sessions.records['session-jsr']!.messageStream.characterVariables,
      {'detached': true},
    );
  });

  testWidgets('失败或取消保留一次性提示，撤销租约清理提示并阻止迟到写入', (tester) async {
    final global = _GlobalVariables();
    final fixture = await _mount(tester, global: global);
    await fixture.host.start();
    final plugin = fixture.plugin();
    await plugin.prompt.inject(
      NyxPromptInjection(key: 'once', content: '保留到成功'),
    );
    expect(fixture.model.send('失败'), isTrue);
    await tester.pump();
    fixture.generation.calls.last.fail(
      const ChatFailure(ChatFailureKind.authentication),
    );
    await tester.pumpAndSettle();
    expect(fixture.host.activePromptInjections(), hasLength(1));
    expect(fixture.model.send('取消'), isTrue);
    await tester.pump();
    fixture.model.stop();
    await tester.pumpAndSettle();
    expect(fixture.host.activePromptInjections(), hasLength(1));
    final barrier = Completer<void>();
    global.gate = barrier.future;
    final write = plugin.variables.replaceScope(NyxVariableScope.global, {
      'late': true,
    });
    final rejected = expectLater(write, throwsA(anything));
    await tester.pump();
    fixture.host.dispose();
    await tester.pump();
    barrier.complete();
    await rejected;
    expect(global.state.revision, 0);
    expect(fixture.host.activePromptInjections(), isEmpty);
    await expectLater(
      plugin.chat.deleteMessage('msg-opening'),
      throwsA(anything),
    );
  });

  testWidgets('message 与 swipe 变量均绑定当前候选并隔离', (tester) async {
    final fixture = await _mount(tester);
    await fixture.host.start();
    final plugin = fixture.plugin();
    final message = await plugin.chat.insertMessage(
      const NyxPluginMessage(
        id: 'bound',
        role: 'assistant',
        text: '候选 A',
        swipes: ['候选 A', '候选 B'],
      ),
    );
    await plugin.variables.replaceScope(NyxVariableScope.swipe, {
      'onlyA': true,
    });
    expect(await plugin.variables.readScope(NyxVariableScope.swipe), {
      'onlyA': true,
    });
    await plugin.chat.selectSwipe(message.id, 1);
    expect(await plugin.variables.readScope(NyxVariableScope.swipe), isEmpty);
    await plugin.variables.patchScope(NyxVariableScope.swipe, {'onlyB': true});
    expect(await plugin.variables.readScope(NyxVariableScope.swipe), {
      'onlyB': true,
    });
    await plugin.variables.replaceScope(NyxVariableScope.message, {
      'shared': 'B',
    });
    await plugin.chat.selectSwipe(message.id, 0);
    expect(await plugin.variables.readScope(NyxVariableScope.message), {
      'onlyA': true,
    });
    await plugin.chat.selectSwipe(message.id, 1);
    expect(await plugin.variables.readScope(NyxVariableScope.message), {
      'shared': 'B',
    });
    final saved = fixture
        .sessions
        .records['session-jsr']!
        .messageStream
        .messages
        .singleWhere((m) => m.id == message.id);
    expect(saved.variables, [
      {'onlyA': true},
      {'shared': 'B'},
    ]);
  });

  testWidgets('安装即授予清单声明的全部权限，各可选端口均可使用', (tester) async {
    // 权限不再逐项校验：仅声明 chat.read 时其余端口仍按安装授权正常执行。
    final fixture = await _mount(
      tester,
      permissions: const {'chat.read'},
      resources: MemoryResourceCatalogRepository(),
    );
    await fixture.host.start();
    final plugin = fixture.plugin();
    await plugin.variables.patchScope(NyxVariableScope.chat, {'granted': true});
    expect(await plugin.variables.readScope(NyxVariableScope.chat), {
      'granted': true,
    });
    await plugin.chat.setMessageHidden('msg-opening', true);
    expect(
      (await plugin.chat.readMessages())
          .singleWhere((message) => message.id == 'msg-opening')
          .hidden,
      isTrue,
    );
    await plugin.prompt.inject(
      NyxPromptInjection(key: 'granted', content: '安装即授予'),
    );
    expect(
      fixture.host.activePromptInjections().map((item) => item.key),
      contains('granted'),
    );
    expect((await plugin.resources.read()).worldbookEntries, isEmpty);
    await tester.runAsync(() async {
      final pending = plugin.generation.requestRaw(
        NyxRawGenerationRequest(
          messages: const [
            NyxPluginMessage(id: 'granted', role: 'user', text: '权限'),
          ],
        ),
      );
      await Future<void>.delayed(Duration.zero);
      fixture.generation.calls.single
        ..text('已授予')
        ..finish();
      expect(await pending.timeout(const Duration(seconds: 3)), '已授予');
    });
  });

  testWidgets('接受回合持久化期间撤销提示租约，不携带旧注入发出付费请求', (tester) async {
    final fixture = await _mount(tester);
    await fixture.host.start();
    await fixture.plugin().prompt.inject(
      NyxPromptInjection(key: 'lease', content: '已撤销内容'),
    );
    final barrier = Completer<void>();
    fixture.sessions.saveBarrier = barrier.future;
    expect(fixture.model.send('等待持久化'), isTrue);
    await tester.pump();
    fixture.host.dispose();
    barrier.complete();
    await tester.pumpAndSettle();
    expect(fixture.generation.calls, isEmpty);
    expect(fixture.host.activePromptInjections(), isEmpty);
  });

  testWidgets('切换会话撤销 raw 请求，重新打开同一会话不会复活旧租约', (tester) async {
    final fixture = await _mount(tester);
    await fixture.host.start();
    final plugin = fixture.plugin();
    await plugin.prompt.inject(
      NyxPromptInjection(key: 'session', content: '会话注入'),
    );
    await tester.runAsync(() async {
      final pending = plugin.generation.requestRaw(
        NyxRawGenerationRequest(
          messages: const [
            NyxPluginMessage(id: 'switch', role: 'user', text: '切换'),
          ],
        ),
      );
      final rejected = expectLater(pending, throwsA(anything));
      await Future<void>.delayed(Duration.zero);
      fixture.model.openSession('session-other');
      await rejected.timeout(const Duration(seconds: 3));
      await Future<void>.delayed(Duration.zero);
      expect(fixture.generation.calls.last.cancellations, greaterThan(0));
    });
    fixture.model.openSession('session-jsr');
    expect(fixture.host.activePromptInjections(), isEmpty);
    await expectLater(
      plugin.variables.patchScope(NyxVariableScope.chat, {'late': true}),
      throwsA(anything),
    );
    expect(
      fixture.sessions.records['session-other']!.messageStream.chatVariables,
      isEmpty,
    );
  });

  testWidgets('raw 生成支持普通请求、流式结果和取消', (tester) async {
    final fixture = await _mount(tester);
    await fixture.host.start();
    final plugin = fixture.plugin();
    await tester.runAsync(() async {
      final request = plugin.generation.requestRaw(
        NyxRawGenerationRequest(
          systemPrompt: '测试系统指令',
          messages: const [
            NyxPluginMessage(id: 'u1', role: 'user', text: '你好'),
          ],
          maxTokens: 32,
        ),
      );
      await Future<void>.delayed(Duration.zero);
      fixture.generation.calls.single.text('请求');
      fixture.generation.calls.single.finish();
      expect(await request.timeout(const Duration(seconds: 3)), '请求');

      final stream = plugin.generation.streamRaw(
        NyxRawGenerationRequest(
          messages: const [
            NyxPluginMessage(id: 'u2', role: 'user', text: '继续'),
          ],
          stream: true,
        ),
      );
      final streamed = <String>[];
      final done = stream.listen(streamed.add).asFuture<void>();
      await Future<void>.delayed(Duration.zero);
      fixture.generation.calls.last.text('流');
      fixture.generation.calls.last.text('式');
      fixture.generation.calls.last.finish();
      await done.timeout(const Duration(seconds: 3));
      expect(streamed, ['流', '式']);

      final cancellation = NyxPluginCancellationToken();
      final cancelled = plugin.generation.requestRaw(
        NyxRawGenerationRequest(
          messages: const [
            NyxPluginMessage(id: 'u3', role: 'user', text: '取消'),
          ],
          cancellationToken: cancellation,
        ),
      );
      final cancelledResult = expectLater(cancelled, throwsStateError);
      await Future<void>.delayed(Duration.zero);
      cancellation.cancel();
      await cancelledResult.timeout(const Duration(seconds: 3));
      await Future<void>.delayed(Duration.zero);
      expect(fixture.generation.calls.last.cancellations, greaterThan(0));

      final streamCancellation = NyxPluginCancellationToken();
      final cancelledStream = plugin.generation
          .streamRaw(
            NyxRawGenerationRequest(
              messages: const [
                NyxPluginMessage(id: 'u4', role: 'user', text: '流取消'),
              ],
              stream: true,
              cancellationToken: streamCancellation,
            ),
          )
          .toList();
      final cancelledStreamResult = expectLater(
        cancelledStream,
        throwsStateError,
      );
      await Future<void>.delayed(Duration.zero);
      streamCancellation.cancel();
      await cancelledStreamResult.timeout(const Duration(seconds: 3));
      await Future<void>.delayed(Duration.zero);
      expect(fixture.generation.calls.last.cancellations, greaterThan(0));

      final failed = plugin.generation.requestRaw(
        NyxRawGenerationRequest(
          messages: const [
            NyxPluginMessage(id: 'failure', role: 'user', text: '失败分类'),
          ],
        ),
      );
      final failureResult = expectLater(
        failed,
        throwsA(
          isA<ChatFailure>().having(
            (error) => error.toString(),
            '公开错误',
            isNot(contains('synthetic-test-key')),
          ),
        ),
      );
      await Future<void>.delayed(Duration.zero);
      fixture.generation.calls.last.fail(StateError('synthetic-test-key'));
      await failureResult.timeout(const Duration(seconds: 3));

      final revoked = plugin.generation.requestRaw(
        NyxRawGenerationRequest(
          messages: const [
            NyxPluginMessage(id: 'u5', role: 'user', text: '租约撤销'),
          ],
        ),
      );
      final revokedResult = expectLater(revoked, throwsA(anything));
      await Future<void>.delayed(Duration.zero);
      fixture.host.dispose();
      await revokedResult.timeout(const Duration(seconds: 3));
      await Future<void>.delayed(Duration.zero);
      expect(fixture.generation.calls.last.cancellations, greaterThan(0));
    });
  });

  testWidgets('资源覆盖只修改当前会话并从绑定资源目录读取', (tester) async {
    final resources = MemoryResourceCatalogRepository(
      ResourceCatalogSnapshot(
        worldbooks: [
          Worldbook(
            id: 'shared-book',
            name: '共享书',
            entries: [
              WorldbookEntry(id: 'entry-1', name: '条目', content: '会话可读'),
            ],
          ),
        ],
        regexRules: [
          RegexRule(
            id: 'shared-regex',
            name: '共享正则',
            pattern: '原文',
            replacement: '替换',
            enabled: false,
          ),
        ],
      ),
    );
    final original = resources.catalog;
    final fixture = await _mount(tester, resources: resources);
    await fixture.host.start();
    final plugin = fixture.plugin();
    expect((await plugin.resources.read()).worldbookEntries, isEmpty);
    await plugin.resources.requestOverrides({
      'worldbookIds': ['shared-book'],
      'regexRuleIds': ['shared-regex'],
    });
    final read = await plugin.resources.read();
    expect(read.worldbookEntries.single['content'], '会话可读');
    expect(
      (read.regexState['rules'] as List).single,
      containsPair('enabled', false),
    );
    expect(fixture.model.currentSession!.resources.worldbookIds, [
      'shared-book',
    ]);
    expect(resources.catalog, same(original));
    expect(
      fixture.sessions.records['session-other']!.resources.worldbookIds,
      isEmpty,
    );
    expect(fixture.sessions.records['session-jsr']!.resources.regexRuleIds, [
      'shared-regex',
    ]);
    await expectLater(
      plugin.resources.requestOverrides({
        'worldbookIds': ['missing'],
      }),
      throwsStateError,
    );
    expect(fixture.model.currentSession!.resources.worldbookIds, [
      'shared-book',
    ]);
    await plugin.resources.requestOverrides({
      'worldbookIds': <String>[],
      'regexRuleIds': <String>[],
    });
    expect((await plugin.resources.read()).worldbookEntries, isEmpty);
    expect(resources.catalog, same(original));
  });
}

Future<
  ({
    ChatNativePluginHost host,
    ChatViewModel model,
    MemoryChatSessionRepository sessions,
    MemoryChatGenerationRepository generation,
    MemoryResourceCatalogRepository? resources,
    NyxPluginHostContext Function() plugin,
  })
>
_mount(
  WidgetTester tester, {
  MemoryResourceCatalogRepository? resources,
  _GlobalVariables? global,
  _Characters? characters,
  Set<String> permissions = const {
    'chat.read',
    'chat.write',
    'chat.generate',
    'variables.read',
    'variables.write',
    'prompt.read',
    'prompt.write',
    'resources.read',
    'resources.write',
  },
}) async {
  final sessions = MemoryChatSessionRepository();
  // 会话策略默认逐次确认；raw 生成用例直接验证可信档位下的链路与回收。
  sessions.records['session-jsr'] = storageSnapshot(
    id: 'session-jsr',
    draft: '现在怎么办？',
    character: characters == null
        ? null
        : storageCharacter().withSource(TestCharacterSource.imported),
  ).copyWith(pluginGenerationMode: PluginGenerationMode.trusted);
  sessions.records['session-other'] = storageSnapshot(id: 'session-other');
  final generation = MemoryChatGenerationRepository();
  final connections = MemoryModelConnectionRepository()
    ..connection = const ModelConnection(
      baseUrl: 'https://example.invalid/v1',
      apiKey: 'synthetic-test-key',
      modelId: 'jsr-test-model',
    );
  late final ChatNativePluginHost host;
  late NyxPluginHostContext plugin;
  var mounted = false;
  final model = ChatViewModel(
    connections: connections,
    generation: generation,
    sessions: sessions,
    resources: resources,
    globalVariables: global,
    characters: characters,
    nativePluginPrompts: () => host.activePromptContributions(),
    nativePluginInjections: () => host.activePromptInjections(),
    consumeNativePluginEphemeral: (used) => host.consumeEphemeralPrompts(used),
    nativePluginVariables: () => host.activeVariables(),
  );
  await model.ready;
  model.openSession('session-jsr');
  late BuildContext context;
  host = ChatNativePluginHost(
    model: model,
    sessionId: 'session-jsr',
    states: _States(),
    tables: () => throw UnsupportedError('tables unavailable'),
    context: () => context,
    isCurrent: () => mounted,
    includeTableTracker: false,
    plugins: [
      ChatNativePluginRegistration(
        release: NyxPluginRelease(
          manifest: PluginManifestV2(
            id: 'jsr-host-test',
            name: 'JSR host test',
            version: '1.0.0',
            minAppVersion: '1.0.0',
            contributions: PluginContributionManifest(permissions: permissions),
          ),
          digest: 'b' * 64,
          grantedPermissions: permissions,
        ),
        start: (_, value) => plugin = value,
      ),
    ],
  );
  addTearDown(() {
    host.dispose();
    model.dispose();
    unawaited(generation.dispose());
  });
  await tester.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (value) {
          context = value;
          mounted = true;
          return const Scaffold(body: SizedBox.expand());
        },
      ),
    ),
  );
  return (
    host: host,
    model: model,
    sessions: sessions,
    generation: generation,
    resources: resources,
    plugin: () => plugin,
  );
}

final class _States extends Fake implements PluginSessionStateRepository {
  @override
  Future<Map<String, String>> read(PluginStateScope scope) async => const {};
}

final class _GlobalVariables extends Fake implements GlobalVariableRepository {
  var state = VariableSnapshot(revision: 0, values: const {});
  Future<void>? gate;

  @override
  Future<VariableSnapshot> load() async => state;

  @override
  Future<int?> writeLeased({
    required int expectedRevision,
    required VariableWriteOperation operation,
    required VariableWriteLease lease,
  }) async {
    await gate;
    if (!lease.isActive || expectedRevision != state.revision) return null;
    state = VariableSnapshot.fromValues(
      revision: state.revision + 1,
      values: {...state.values, operation.address: operation.values},
    );
    return state.revision;
  }
}

final class _CharacterOwner implements VariableDocumentOwner {
  var state = VariableSnapshot(revision: 0, values: const {});
  @override
  Future<VariableSnapshot> load() async => state;
  @override
  Future<int?> write({
    required int expectedRevision,
    required VariableWriteOperation operation,
    required String digest,
    required VariableWriteLease lease,
  }) async {
    if (!lease.isActive || expectedRevision != state.revision) return null;
    state = VariableSnapshot.fromValues(
      revision: state.revision + 1,
      values: {...state.values, operation.address: operation.values},
    );
    return state.revision;
  }
}

final class _Characters extends Fake
    implements CharacterRepository, CharacterVariableRepository {
  final owner = _CharacterOwner();
  @override
  Future<VariableDocumentOwner> openVariableOwner(String characterId) async =>
      owner;
}
