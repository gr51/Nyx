// 验证 Nyx 原生 SDK 的作用域变量、消息扩展、提示词、生成和租约边界。
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/features/plugins/domain/models/plugin_abi_v2.dart';
import 'package:nyx/features/plugins/domain/repositories/plugin_session_state_repository.dart';
import 'package:nyx/features/plugins/domain/services/nyx_event_bus.dart';
import 'package:nyx/features/plugins/domain/services/nyx_plugin_sdk.dart';
import 'package:nyx/features/plugins/presentation/widgets/plugin_slot_host.dart';

void main() {
  test('多作用域变量 patch 串行合并、复制输入且声明后即可访问', () async {
    final fixture = _Fixture({'variables.read', 'variables.write'});
    addTearDown(fixture.dispose);
    await fixture.start();
    final host = fixture.host;
    final nested = <String, Object?>{'name': 'before'};
    await Future.wait([
      host.variables.patchScope(NyxVariableScope.chat, {'first': nested}),
      host.variables.patchScope(NyxVariableScope.chat, {'second': 2}),
    ]);
    nested['name'] = 'mutated';
    expect(await host.variables.readScope(NyxVariableScope.chat), {
      'first': {'name': 'before'},
      'second': 2,
    });
    await host.variables.replaceScope(NyxVariableScope.chat, {'only': true});
    expect(await host.variables.readScope(NyxVariableScope.chat), {
      'only': true,
    });

    // 安装即授予全部声明权限，运行时不再按调用点逐项拒绝。
    final declared = _Fixture({'chat.read'});
    addTearDown(declared.dispose);
    await declared.start();
    expect(declared.release.grantedPermissions, {'chat.read'});
    expect(
      await declared.host.variables.readScope(NyxVariableScope.global),
      isEmpty,
    );
    expect(declared.ports.calls, ['readScope']);
  });

  test('消息变更与 swipe 使用稳定 ID，并校验内容后转发扩展端口', () async {
    final fixture = _Fixture({'chat.write'});
    addTearDown(fixture.dispose);
    await fixture.start();
    final chat = fixture.host.chat;
    const message = NyxPluginMessage(
      id: 'message-1',
      role: 'assistant',
      text: 'hello',
    );
    await chat.insertMessage(message, beforeIndex: 0);
    await chat.updateMessage('message-1', message);
    await chat.setMessageHidden('message-1', true);
    await chat.addSwipe('message-1', 'alternative');
    await chat.selectSwipe('message-1', 1);
    await chat.deleteMessage('message-1');
    expect(fixture.ports.chatCalls, [
      'insert:message-1',
      'update:message-1',
      'hidden:message-1:true',
      'addSwipe:message-1',
      'selectSwipe:message-1:1',
      'delete:message-1',
    ]);
    await expectLater(chat.deleteMessage('../other'), throwsArgumentError);
  });

  test('提示词注入可幂等撤销，raw 请求与流在租约撤销后停止', () async {
    var invoked = 0;
    final fixture = _Fixture(
      {'prompt.read', 'prompt.write', 'chat.generate', 'commands.register'},
      onStart: (context) {
        context.commands.register(
          NyxPluginCommand(
            name: 'sample.run',
            description: 'Run sample',
            parameters: const {'value': 'text'},
            action: (arguments) {
              invoked++;
            },
          ),
        );
      },
    );
    addTearDown(fixture.dispose);
    await fixture.start();
    final host = fixture.host;
    final injection = NyxPromptInjection(
      key: 'context',
      content: 'short context',
      position: NyxPromptPosition.inChat,
    );
    await host.prompt.inject(injection);
    await host.prompt.inject(injection);
    expect((await host.prompt.listInjections()).map((e) => e.key), ['context']);
    expect(await host.prompt.uninject('context'), isTrue);
    expect(await host.prompt.uninject('context'), isFalse);

    expect(
      await host.generation.requestRaw(
        NyxRawGenerationRequest(
          systemPrompt: 'system',
          messages: const [NyxPluginMessage(id: 'm', role: 'user', text: 'hi')],
        ),
      ),
      'raw result',
    );
    expect(
      await host.generation.streamRaw(NyxRawGenerationRequest()).toList(),
      ['one', 'two'],
    );
    final cancelled = NyxPluginCancellationToken()..cancel();
    await expectLater(
      host.generation.requestRaw(
        NyxRawGenerationRequest(cancellationToken: cancelled),
      ),
      throwsStateError,
    );

    await host.commands.run('sample.run', {'value': 'ok'});
    expect(invoked, 1);
    expect(host.commands.unregister('sample.run'), isTrue);
    expect(host.commands.unregister('sample.run'), isFalse);

    await fixture.runtime.pause('parity_plugin');
    await expectLater(
      host.prompt.listInjections(),
      throwsA(isA<PluginStateException>()),
    );
    await expectLater(
      host.generation.requestRaw(NyxRawGenerationRequest()),
      throwsA(isA<PluginStateException>()),
    );
    await expectLater(
      host.generation.streamRaw(NyxRawGenerationRequest()).toList(),
      throwsA(isA<PluginStateException>()),
    );
    expect(
      () => host.commands.register(
        NyxPluginCommand(
          name: 'stale.run',
          description: 'Stale command',
          action: (_) {},
        ),
      ),
      throwsA(isA<PluginStateException>()),
    );
  });

  test('资源读取与覆盖只经过可选会话端口，声明后即可调用并由租约保护', () async {
    final fixture = _Fixture({'resources.read', 'resources.write'});
    addTearDown(fixture.dispose);
    await fixture.start();

    final snapshot = await fixture.host.resources.read();
    expect(snapshot.worldbookEntries, [
      {'id': 'entry-1', 'content': 'session lore'},
    ]);
    expect(snapshot.regexState, {'enabled': true});
    final overrides = <String, Object?>{
      'worldbook': <Object?>[
        <String, Object?>{'enabled': false},
      ],
    };
    await fixture.host.resources.requestOverrides(overrides);
    (overrides['worldbook'] as List).clear();
    expect(fixture.ports.resourceOverrides, {
      'worldbook': [
        {'enabled': false},
      ],
    });

    final readOnly = _Fixture({'resources.read'});
    addTearDown(readOnly.dispose);
    await readOnly.start();
    await readOnly.host.resources.requestOverrides({'regex': {}});
    expect(readOnly.ports.resourceOverrides, {'regex': {}});
    expect(readOnly.ports.calls, contains('requestResourceOverrides'));

    await fixture.runtime.pause('parity_plugin');
    await expectLater(
      () async => fixture.host.resources.read(),
      throwsA(isA<PluginStateException>()),
    );
  });

  test('每个新 API 不再按旧授权参数逐项拒绝，声明后调用进入宿主', () async {
    // 旧调用方的 grantedPermissions 参数不参与授权，运行态以清单声明为准。
    final fixture = _Fixture({
      'variables.read',
      'variables.write',
      'chat.write',
      'prompt.read',
      'prompt.write',
      'chat.generate',
      'resources.read',
      'resources.write',
      'commands.register',
    }, grantedPermissions: {});
    addTearDown(fixture.dispose);
    await fixture.start();
    expect(
      fixture.release.grantedPermissions,
      fixture.release.manifest.contributions.permissions,
    );
    final host = fixture.host;
    const message = NyxPluginMessage(id: 'm', role: 'assistant', text: 'a');
    for (final call in <FutureOr<Object?> Function()>[
      () => host.variables.readScope(NyxVariableScope.global),
      () => host.variables.replaceScope(NyxVariableScope.chat, {}),
      () => host.variables.patchScope(NyxVariableScope.chat, {}),
      () => host.variables.updateVariablesWith(NyxVariableScope.chat, (v) => v),
      () => host.chat.insertMessage(message),
      () => host.chat.updateMessage('m', message),
      () => host.chat.deleteMessage('m'),
      () => host.chat.setMessageHidden('m', true),
      () => host.chat.selectSwipe('m', 0),
      () => host.chat.addSwipe('m', 'b'),
      () => host.prompt.inject(NyxPromptInjection(key: 'a', content: 'a')),
      () => host.prompt.uninject('a'),
      () => host.prompt.listInjections(),
      () => host.generation.requestRaw(NyxRawGenerationRequest()),
      () => host.generation.streamRaw(NyxRawGenerationRequest()).toList(),
      () => host.resources.read(),
      () => host.resources.requestOverrides({}),
      () => host.commands.registered,
      () {
        host.commands.register(
          NyxPluginCommand(name: 'run', description: 'run', action: (_) {}),
        );
        return null;
      },
      () => host.commands.run('run', {}),
      () => host.commands.unregister('run'),
    ]) {
      await Future.sync(call);
    }
    expect(fixture.ports.calls, containsAll([
      'readScope',
      'replaceScope',
      'requestRaw',
      'streamRaw',
      'injectPrompt',
      'readResources',
      'requestResourceOverrides',
    ]));
    expect(fixture.ports.chatCalls, [
      'insert:m',
      'update:m',
      'delete:m',
      'hidden:m:true',
      'selectSwipe:m:0',
      'addSwipe:m',
    ]);
  });

  test('五个变量作用域隔离，输入立即冻结，MVU 可修改嵌套副本', () async {
    final fixture = _Fixture({'variables.read', 'variables.write'});
    addTearDown(fixture.dispose);
    await fixture.start();
    final variables = fixture.host.variables;
    for (final scope in NyxVariableScope.values) {
      await variables.replaceScope(scope, {'scope': scope.name});
    }
    final nested = <String, Object?>{'count': 1};
    final pending = variables.patchScope(NyxVariableScope.chat, {
      'nested': nested,
    });
    nested['count'] = 999;
    await pending;
    await variables.updateVariablesWith(NyxVariableScope.chat, (current) {
      (current['nested'] as Map)['count'] = 2;
      return current;
    });
    await variables.patchScope(NyxVariableScope.chat, {'scope': null});
    expect(await variables.readScope(NyxVariableScope.chat), {
      'nested': {'count': 2},
    });
    for (final scope in NyxVariableScope.values.where(
      (s) => s != NyxVariableScope.chat,
    )) {
      expect(await variables.readScope(scope), {'scope': scope.name});
    }
    final cycle = <String, Object?>{};
    cycle['cycle'] = cycle;
    await expectLater(
      variables.replaceScope(NyxVariableScope.chat, cycle),
      throwsA(anything),
    );
    await variables.patchScope(NyxVariableScope.chat, {'afterFailure': true});
    expect(
      (await variables.readScope(NyxVariableScope.chat))['afterFailure'],
      true,
    );
  });

  test('共享宿主多个 SDK 的并发 patch 不丢更新，读后撤销不提交', () async {
    final shared = _Ports();
    final first = _Fixture({
      'variables.read',
      'variables.write',
    }, portsOverride: shared);
    final second = _Fixture({
      'variables.read',
      'variables.write',
    }, portsOverride: shared);
    addTearDown(first.dispose);
    addTearDown(second.dispose);
    await first.start();
    await second.start();
    await Future.wait([
      first.host.variables.patchScope(NyxVariableScope.chat, {'a': 1}),
      second.host.variables.patchScope(NyxVariableScope.chat, {'b': 2}),
    ]);
    expect(shared.variables[NyxVariableScope.chat], {'a': 1, 'b': 2});
    shared.readGate = Completer<void>();
    shared.readEntered = Completer<void>();
    final pending = first.host.variables.patchScope(NyxVariableScope.chat, {
      'stale': true,
    });
    final assertion = expectLater(
      pending,
      throwsA(isA<PluginStateException>()),
    );
    await shared.readEntered!.future;
    final queued = first.host.variables.replaceScope(NyxVariableScope.chat, {
      'queued': true,
    });
    final queuedAssertion = expectLater(
      queued,
      throwsA(isA<PluginStateException>()),
    );
    await first.runtime.pause('parity_plugin');
    shared.readGate!.complete();
    await assertion;
    await queuedAssertion;
    expect(shared.variables[NyxVariableScope.chat], {'a': 1, 'b': 2});
  });

  test('消息角色、稳定 ID、长度及 swipe 范围在宿主调用前拒绝', () async {
    final fixture = _Fixture({'chat.write'});
    addTearDown(fixture.dispose);
    await fixture.start();
    final chat = fixture.host.chat;
    for (final message in [
      const NyxPluginMessage(id: 'm', role: 'tool', text: ''),
      NyxPluginMessage(id: 'm', role: 'user', text: 'x' * 65537),
      const NyxPluginMessage(
        id: 'm',
        role: 'assistant',
        text: '',
        swipeIndex: 2,
        swipes: ['a'],
      ),
    ]) {
      await expectLater(chat.insertMessage(message), throwsArgumentError);
    }
    await expectLater(
      chat.updateMessage(
        'm',
        const NyxPluginMessage(id: 'other', role: 'assistant', text: ''),
      ),
      throwsArgumentError,
    );
    await expectLater(chat.selectSwipe('m', -1), throwsRangeError);
    expect(fixture.ports.chatCalls, isEmpty);
    await fixture.runtime.pause('parity_plugin');
    await expectLater(
      chat.deleteMessage('m'),
      throwsA(isA<PluginStateException>()),
    );
  });

  test('结构化注入按顺序交付宿主，覆盖幂等且撤销后注册表不再返回', () async {
    final fixture = _Fixture({'prompt.read', 'prompt.write'});
    addTearDown(fixture.dispose);
    await fixture.start();
    await fixture.host.prompt.inject(
      NyxPromptInjection(key: 'late', content: 'a', order: 2),
    );
    await fixture.host.prompt.inject(
      NyxPromptInjection(
        key: 'early',
        content: 'b',
        role: 'assistant',
        position: NyxPromptPosition.inChat,
        depth: 3,
        order: -1,
        ephemeral: false,
      ),
    );
    await fixture.host.prompt.inject(
      NyxPromptInjection(key: 'late', content: 'updated', order: 2),
    );
    final snapshot = fixture.runtime.promptInjections['parity_plugin']!;
    expect(snapshot.map((e) => e.key), ['early', 'late']);
    expect(snapshot.first.depth, 3);
    expect(snapshot.first.ephemeral, false);
    expect(fixture.ports.injections['late']!.content, 'updated');
    await fixture.host.prompt.uninject('late');
    expect(fixture.ports.injections.containsKey('late'), false);
    await fixture.runtime.pause('parity_plugin');
    expect(fixture.runtime.promptInjections, isEmpty);
    await Future<void>.delayed(Duration.zero);
    expect(fixture.ports.injections, isEmpty);
    await expectLater(
      fixture.host.prompt.inject(snapshot.first),
      throwsA(isA<PluginStateException>()),
    );
  });

  test('Raw pending 调用取消立即终止、传递宿主令牌，迟到结果不返回', () async {
    final fixture = _Fixture({'chat.generate'});
    addTearDown(fixture.dispose);
    await fixture.start();
    fixture.ports.rawGate = Completer<String?>();
    final token = NyxPluginCancellationToken();
    final pending = fixture.host.generation.requestRaw(
      NyxRawGenerationRequest(
        stream: true,
        cancellationToken: token,
        maxTokens: 32,
      ),
    );
    final assertion = expectLater(pending, throwsStateError);
    expect(fixture.ports.lastRequest!.stream, false);
    token.cancel();
    token.cancel();
    await assertion.timeout(const Duration(seconds: 2));
    expect(fixture.ports.lastRequest!.cancellationToken!.isCancelled, true);
    fixture.ports.rawGate!.complete('late result');
    expect(
      () => NyxRawGenerationRequest(maxTokens: 32769),
      throwsArgumentError,
    );
    expect(
      () => NyxRawGenerationRequest(
        messages: const [NyxPluginMessage(id: 'm', role: 'invalid', text: 'a')],
      ),
      throwsArgumentError,
    );
  });

  for (final revoke in [false, true]) {
    test('静默生成流${revoke ? '租约撤销' : '取消'}立即结束并取消上游订阅', () async {
      final fixture = _Fixture({'chat.generate'});
      addTearDown(fixture.dispose);
      await fixture.start();
      final source = StreamController<String>();
      fixture.ports.rawStream = source.stream;
      final token = NyxPluginCancellationToken();
      final iterator = StreamIterator(
        fixture.host.generation.streamRaw(
          NyxRawGenerationRequest(cancellationToken: token),
        ),
      );
      final first = iterator.moveNext();
      source.add('first');
      expect(await first, true);
      expect(iterator.current, 'first');
      expect(fixture.ports.lastRequest!.stream, true);
      final waiting = iterator.moveNext();
      final assertion = expectLater(
        waiting,
        throwsA(revoke ? isA<PluginStateException>() : isA<StateError>()),
      );
      if (revoke) {
        await fixture.runtime.pause('parity_plugin');
      } else {
        token.cancel();
      }
      await assertion.timeout(const Duration(seconds: 2));
      expect(source.hasListener, false);
      expect(fixture.ports.lastRequest!.cancellationToken!.isCancelled, true);
      await iterator.cancel();
      await source.close();
    });
  }

  test('订阅者取消生成流也取消宿主令牌', () async {
    final fixture = _Fixture({'chat.generate'});
    addTearDown(fixture.dispose);
    await fixture.start();
    final source = StreamController<String>();
    fixture.ports.rawStream = source.stream;
    final subscription = fixture.host.generation
        .streamRaw(NyxRawGenerationRequest())
        .listen((_) {});
    await subscription.cancel();
    expect(source.hasListener, false);
    expect(fixture.ports.lastRequest!.cancellationToken!.isCancelled, true);
    await source.close();
  });

  test('资源覆盖按顺序提交，等候期间撤销的覆盖不会进入宿主', () async {
    final fixture = _Fixture({'resources.write'});
    addTearDown(fixture.dispose);
    await fixture.start();
    fixture.ports.resourceGate = Completer<void>();
    fixture.ports.resourceEntered = Completer<void>();
    final first = fixture.host.resources.requestOverrides({'regex': true});
    final firstAssertion = expectLater(
      first,
      throwsA(isA<PluginStateException>()),
    );
    await fixture.ports.resourceEntered!.future;
    final second = fixture.host.resources.requestOverrides({'regex': false});
    final secondAssertion = expectLater(
      second,
      throwsA(isA<PluginStateException>()),
    );
    await fixture.runtime.pause('parity_plugin');
    fixture.ports.resourceGate!.complete();
    await firstAssertion;
    await secondAssertion;
    expect(
      fixture.ports.calls.where((c) => c == 'requestResourceOverrides'),
      hasLength(1),
    );
    expect(fixture.ports.resourceOverrides, isEmpty);
  });

  test('命令参数、重入、保留回调与卸载租约均守卫执行', () async {
    final gate = Completer<void>();
    var count = 0;
    final fixture = _Fixture(
      {'commands.register'},
      onStart: (host) {
        host.commands.register(
          NyxPluginCommand(
            name: 'long',
            description: 'long action',
            parameters: {'input': 'text'},
            action: (_) async {
              count++;
              await gate.future;
            },
          ),
        );
      },
    );
    addTearDown(fixture.dispose);
    await fixture.start();
    final retained = fixture.runtime.commands['parity_plugin']!['long']!;
    await expectLater(
      fixture.host.commands.run('long', {}),
      throwsArgumentError,
    );
    final pending = fixture.host.commands.run('long', {'input': 'one'});
    final assertion = expectLater(
      pending,
      throwsA(isA<PluginStateException>()),
    );
    await expectLater(
      fixture.host.commands.run('long', {'input': 'two'}),
      throwsStateError,
    );
    await fixture.runtime.pause('parity_plugin');
    gate.complete();
    await assertion;
    expect(fixture.runtime.commands, isEmpty);
    await expectLater(
      Future.sync(() => retained.action({'input': 'stale'})),
      throwsA(isA<PluginStateException>()),
    );
    expect(count, 1);
  });

  testWidgets('表单 slot 可输入并联动变量，重复按钮不重入，撤销后卡片与动作收回', (tester) async {
    final gate = Completer<void>();
    var count = 0;
    final fixture = _Fixture(
      {'ui.render', 'variables.read', 'variables.write'},
      onStart: (host) {
        host.ui.register(
          PluginSlotContribution(
            contributionId: 'form',
            pluginId: host.pluginId,
            slot: PluginSlotId.messageAfterContent,
            label: '状态表单',
            metadata: const {
              'presentation': 'form',
              'expanded': true,
              'actionLabel': '提交',
              'fields': [
                {'key': 'value', 'label': '状态值', 'initialValue': '原值'},
              ],
            },
            onAction: (data) async {
              count++;
              await gate.future;
              await host.variables.patchScope(NyxVariableScope.chat, {
                'status': (data['formValues'] as Map)['value'],
              });
            },
          ),
        );
      },
    );
    addTearDown(fixture.dispose);
    await fixture.start();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PluginSlotScope(
            registry: fixture.runtime,
            child: const PluginSlotHost(slot: PluginSlotId.messageAfterContent),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byType(TextField));
    await tester.pump();
    expect(
      tester.widget<EditableText>(find.byType(EditableText)).focusNode.hasFocus,
      true,
    );
    await tester.enterText(find.byType(TextField), '新状态');
    await tester.tap(find.text('提交'));
    await tester.tap(find.text('提交'));
    await tester.pump();
    expect(count, 1);
    gate.complete();
    await tester.pumpAndSettle();
    expect(await fixture.host.variables.readScope(NyxVariableScope.chat), {
      'status': '新状态',
    });
    final item = fixture.runtime
        .contributionsFor(PluginSlotId.messageAfterContent)
        .single;
    await fixture.runtime.pause('parity_plugin');
    await tester.pumpAndSettle();
    expect(find.text('状态表单'), findsNothing);
    await fixture.runtime.runAction(item, {});
    expect(count, 1);
    expect(tester.takeException(), isNull);
  });
}

final class _Fixture {
  _Fixture(
    Set<String> permissions, {
    void Function(NyxPluginHostContext)? onStart,
    Set<String>? grantedPermissions,
    _Ports? portsOverride,
  }) {
    bus = NyxEventBus();
    ports = portsOverride ?? _Ports();
    final manifest = PluginManifestV2(
      id: 'parity_plugin',
      name: 'Parity',
      version: '1.0.0',
      minAppVersion: '1.0.0',
      contributions: PluginContributionManifest(
        permissions: permissions,
        slots: {PluginSlotId.messageAfterContent},
      ),
    );
    release = NyxPluginRelease(
      manifest: manifest,
      digest: 'a' * 64,
      grantedPermissions: grantedPermissions ?? permissions,
    );
    runtime = NyxPluginRuntimeRegistry(
      sessionId: 'session-parity',
      eventBus: bus,
      stateRepository: _States(),
      ports: ports,
      startPlugin: (_, context) {
        host = context;
        onStart?.call(context);
      },
    );
  }
  late final NyxEventBus bus;
  late final _Ports ports;
  late final NyxPluginRelease release;
  late final NyxPluginRuntimeRegistry runtime;
  late NyxPluginHostContext host;
  Future<void> start() => runtime.activate(release);
  void dispose() {
    runtime.dispose();
    bus.dispose();
  }
}

final class _Ports
    implements
        NyxPluginHostPorts,
        NyxPluginScopedVariablePorts,
        NyxPluginExtendedChatPorts,
        NyxPluginRawGenerationPorts,
        NyxPluginPromptPorts,
        NyxPluginResourcePorts {
  final variables = <NyxVariableScope, Map<String, Object?>>{};
  final chatCalls = <String>[];
  Map<String, Object?> resourceOverrides = {};
  final calls = <String>[];
  final injections = <String, NyxPromptInjection>{};
  Completer<void>? readGate;
  Completer<void>? readEntered;
  Completer<String?>? rawGate;
  Completer<void>? resourceGate;
  Completer<void>? resourceEntered;
  Stream<String>? rawStream;
  NyxRawGenerationRequest? lastRequest;
  @override
  Future<Map<String, Object?>> readScope(
    NyxPluginAccess access,
    NyxVariableScope scope,
  ) async {
    calls.add('readScope');
    if (readEntered?.isCompleted == false) readEntered!.complete();
    await readGate?.future;
    return Map<String, Object?>.from(variables[scope] ?? const {});
  }

  @override
  Future<void> replaceScope(
    NyxPluginAccess access,
    NyxVariableScope scope,
    Map<String, Object?> values,
  ) async {
    calls.add('replaceScope');
    variables[scope] = values;
  }

  @override
  Future<NyxPluginMessage> insertMessage(
    NyxPluginAccess access,
    NyxPluginMessage message, {
    int? beforeIndex,
  }) async {
    chatCalls.add('insert:${message.id}');
    return message;
  }

  @override
  Future<NyxPluginMessage> updateMessage(
    NyxPluginAccess access,
    String messageId,
    NyxPluginMessage message,
  ) async {
    chatCalls.add('update:$messageId');
    return message;
  }

  @override
  Future<void> deleteMessage(NyxPluginAccess access, String messageId) async =>
      chatCalls.add('delete:$messageId');
  @override
  Future<void> setMessageHidden(
    NyxPluginAccess access,
    String messageId,
    bool hidden,
  ) async => chatCalls.add('hidden:$messageId:$hidden');
  @override
  Future<void> selectSwipe(
    NyxPluginAccess access,
    String messageId,
    int swipeIndex,
  ) async => chatCalls.add('selectSwipe:$messageId:$swipeIndex');
  @override
  Future<void> addSwipe(
    NyxPluginAccess access,
    String messageId,
    String text,
  ) async => chatCalls.add('addSwipe:$messageId');
  @override
  Future<String?> requestRaw(
    NyxPluginAccess access,
    NyxRawGenerationRequest request,
  ) async {
    calls.add('requestRaw');
    lastRequest = request;
    return rawGate == null ? 'raw result' : rawGate!.future;
  }

  @override
  Stream<String> streamRaw(
    NyxPluginAccess access,
    NyxRawGenerationRequest request,
  ) {
    calls.add('streamRaw');
    lastRequest = request;
    return rawStream ?? Stream.fromIterable(['one', 'two']);
  }

  @override
  Future<void> injectPrompt(
    NyxPluginAccess access,
    NyxPromptInjection injection,
  ) async {
    calls.add('injectPrompt');
    injections[injection.key] = injection;
  }

  @override
  Future<void> uninjectPrompt(NyxPluginAccess access, String key) async {
    calls.add('uninjectPrompt');
    injections.remove(key);
  }

  @override
  Future<NyxPluginResourceSnapshot> readResources(
    NyxPluginAccess access,
  ) async {
    calls.add('readResources');
    return NyxPluginResourceSnapshot(
      worldbookEntries: const [
        {'id': 'entry-1', 'content': 'session lore'},
      ],
      regexState: const {'enabled': true},
    );
  }

  @override
  Future<void> requestResourceOverrides(
    NyxPluginAccess access,
    Map<String, Object?> overrides,
  ) async {
    calls.add('requestResourceOverrides');
    if (resourceEntered?.isCompleted == false) resourceEntered!.complete();
    await resourceGate?.future;
    if (!access.isCurrent) {
      throw const PluginStateException(PluginStateIssue.stale);
    }
    resourceOverrides = overrides;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnsupportedError('Unexpected host call: ${invocation.memberName}');
}

final class _States implements PluginSessionStateRepository {
  final values = <String, String>{};
  @override
  Future<Map<String, String>> read(PluginStateScope scope) async =>
      Map.of(values);
  @override
  Future<String?> get(PluginStateScope scope, String key) async => values[key];
  @override
  Future<void> set(
    PluginStateScope scope,
    String key,
    String value, {
    required bool Function() isCurrent,
  }) async {
    if (!isCurrent()) throw const PluginStateException(PluginStateIssue.stale);
    values[key] = value;
  }
}
