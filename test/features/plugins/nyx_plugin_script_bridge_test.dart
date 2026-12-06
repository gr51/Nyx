// 覆盖脚本任务取消、注册身份与有界二进制句柄，不依赖平台 WebView。
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/plugins/data/services/nyx_plugin_script_bridge.dart';
import 'package:nyx/features/plugins/domain/extensions/nyx_plugin_extensions.dart';
import 'package:nyx/features/plugins/domain/models/plugin_abi_v2.dart';
import 'package:nyx/features/plugins/domain/repositories/plugin_session_state_repository.dart';
import 'package:nyx/features/plugins/domain/services/nyx_event_bus.dart';
import 'package:nyx/features/plugins/domain/services/nyx_plugin_sdk.dart';
import 'package:nyx/features/rules/domain/services/rule_import_detector.dart';
import 'package:nyx/features/smart_import/domain/services/native_status_hud_source.dart';
import 'package:nyx/features/stories/domain/models/chat_reply.dart';
import 'package:nyx/features/stories/domain/models/chat_turn.dart';
import 'package:nyx/features/stories/domain/services/reply_variable_projection.dart';

void main() {
  test('外部脚本声明同步投影，按释放候选重放且旧句柄不能撤销替代者', () async {
    final fixture = _Fixture();
    addTearDown(fixture.dispose);
    await fixture.start();
    final spec = <String, Object?>{
      'id': 'external-projection',
      'directivePattern': {'prefix': '<external>', 'suffix': '</external>'},
    };
    final first = await fixture.bridge.invoke(
      'extensions.registerReplyVariableProjection',
      spec,
    ) as Map;
    final projector = ReplyVariableProjection.createProjector(
      sessionId: 'session-script-test',
    )!;
    ChatReply reply(int value) {
      final text = '<external>{"score":$value}</external>';
      return ChatReply(
        text: text,
        status: ChatTurnStatus.complete,
        variableReleaseRanges: [(start: 0, end: text.length)],
      );
    }

    final turn = ChatTurn.withReplies(
      id: 'external-turn',
      userText: '',
      replies: [reply(2), reply(8)],
    );
    const base = <String, Object?>{'score': 1, 'untouched': true};
    expect(projector.project(base: base, turns: [turn])['score'], 2);
    expect(
      projector.project(base: base, turns: [turn.selectReply(1)])['score'],
      8,
    );
    expect(projector.project(base: base, turns: [turn])['score'], 2);
    expect(fixture.ports.commits, 0);
    expect(base, {'score': 1, 'untouched': true});
    final second = await fixture.bridge.invoke(
      'extensions.registerReplyVariableProjection',
      spec,
    ) as Map;
    expect(
      await fixture.bridge.invoke('extensions.unregister', {
        'kind': 'replyVariableProjection',
        'id': spec['id'],
        'registrationId': first['registrationId'],
      }),
      isFalse,
    );
    // Captured consumers from the replaced registration also become inert.
    expect(projector.project(base: base, turns: [turn]), base);
    expect(
      ReplyVariableProjection.createProjector(sessionId: 'session-script-test')!
          .project(base: base, turns: [turn])['score'],
      2,
    );
    expect(
      await fixture.bridge.invoke('extensions.unregister', {
        'kind': 'replyVariableProjection',
        'id': spec['id'],
        'registrationId': second['registrationId'],
      }),
      isTrue,
    );
    expect(
      ReplyVariableProjection.isInstalledFor('session-script-test'),
      isFalse,
    );
  });

  test('脚本规则解释和 HUD 来源真正发布给消费者，撤销后旧引用失效', () async {
    final fixture = _Fixture();
    addTearDown(fixture.dispose);
    await fixture.start();
    await fixture.bridge.invoke('extensions.registerRuleImportInterpreter', {
      'id': 'external-import',
      'blockPattern': {'prefix': '<facts>', 'suffix': '</facts>'},
    });
    await fixture.bridge.invoke('extensions.registerStatusHudSource', {
      'id': 'external-hud',
      'sourcePattern': {'prefix': '<hud>', 'suffix': '</hud>'},
    });
    final interpreter = RuleImportInterpreters.instance.interpreters
        .singleWhere((value) => value.id == 'external-import');
    const rule = '<facts>[{"key":"score","value":7}]</facts>';
    expect(interpreter.ownsText(rule), isTrue);
    expect(interpreter.interpret(rule).declarations.single.value, 7);
    final hud = NativeStatusHudSources.instance.sources.singleWhere(
      (value) => value.id == 'external-hud',
    );
    const source =
        '<hud>[{"key":"score","label":"Score","kind":"value"}]</hud>';
    expect(hud.ownsReplacement(source), isTrue);
    expect(hud.parse(source)!.single.key, 'score');
    fixture.runtime.revoke('script_test');
    expect(interpreter.ownsText(rule), isFalse);
    expect(interpreter.interpret(rule).declarations, isEmpty);
    expect(hud.ownsReplacement(source), isFalse);
    expect(hud.parse(source), isNull);
    expect(
      RuleImportInterpreters.instance.interpreters.where(
        (value) => value.id == 'external-import',
      ),
      isEmpty,
    );
    expect(
      NativeStatusHudSources.instance.sources.where(
        (value) => value.id == 'external-hud',
      ),
      isEmpty,
    );
  });

  test('同步声明不接受异步回调或任意正则且失败注册不污染消费者', () async {
    final fixture = _Fixture();
    addTearDown(fixture.dispose);
    await fixture.start();
    for (final invalid in [
      <String, Object?>{
        'id': 'external-invalid',
        'directivePattern': {'prefix': '<p>', 'suffix': '</p>'},
        'callbackId': 'not-a-synchronous-projector',
      },
      <String, Object?>{
        'id': 'external-invalid',
        'directivePattern': {'regexp': r'(.+)+$'},
      },
    ]) {
      await expectLater(
        fixture.bridge.invoke(
          'extensions.registerReplyVariableProjection',
          invalid,
        ),
        throwsA(
          isA<PlatformException>().having(
            (error) => error.code,
            'code',
            'invalid_arguments',
          ),
        ),
      );
      expect(
        ReplyVariableProjection.isInstalledFor('session-script-test'),
        isFalse,
      );
    }
  });

  test('外部卡运行时通过同一公开登记分别交接与构建 HTML 表面', () async {
    final fixture = _Fixture();
    addTearDown(fixture.dispose);
    await fixture.start();
    final registered = await fixture.bridge.invoke(
      'extensions.registerCardRuntime',
      {
        'protocols': ['external-card-protocol'],
        'callbackId': 'external-card',
        'renderSurface': true,
      },
    ) as Map;
    const request = NyxCardRuntimeRequest(
      cardId: 'user-card',
      protocol: 'external-card-protocol',
      requires: 'script_test',
    );
    final resolved = fixture.runtime.cardRuntimeFor(request)!;
    expect(resolved.runtime, isA<NyxCardRuntimeSurface>());
    final attachEvent = fixture.next('callback');
    final attaching = resolved.runtime!.attach(request);
    final attach = await attachEvent;
    expect((attach['arguments'] as Map)['cardId'], 'user-card');
    expect((attach['arguments'] as Map).containsKey('phase'), isFalse);
    await fixture.bridge.invoke('callbacks.complete', {
      'id': attach['id'],
      'ok': true,
      'value': null,
    });
    await attaching;
    final surfaceEvent = fixture.next('callback');
    final rendering = (resolved.runtime! as NyxCardRuntimeSurface).buildSurface(
      request,
    );
    final event = await surfaceEvent;
    expect((event['arguments'] as Map)['phase'], 'surface');
    await fixture.bridge.invoke('callbacks.complete', {
      'id': event['id'],
      'ok': true,
      'value': {'type': 'html', 'html': '<strong>external card</strong>'},
    });
    expect(
      await rendering,
      isA<NyxHtmlContent>().having(
        (v) => v.html,
        'html',
        '<strong>external card</strong>',
      ),
    );
    expect(
      await fixture.bridge.invoke('extensions.unregister', {
        'kind': 'cardRuntime',
        'id': registered['id'],
        'registrationId': registered['registrationId'],
      }),
      isTrue,
    );
    expect(fixture.runtime.cardRuntimeFor(request)!.enabled, isFalse);
    await expectLater(
      Future.sync(
        () =>
            (resolved.runtime! as NyxCardRuntimeSurface).buildSurface(request),
      ),
      throwsA(
        isA<PlatformException>().having(
          (e) => e.code,
          'code',
          'callback_revoked',
        ),
      ),
    );
  });

  test('取消等待脚本的变量任务后忽略迟到结果，且不提交', () async {
    final fixture = _Fixture();
    addTearDown(fixture.dispose);
    await fixture.start();
    final callback = fixture.next('callback');
    await fixture.update('cancel-before-reply');
    final event = await callback;
    final cancelled = fixture.next('task.complete');
    expect(
      await fixture.bridge.invoke('tasks.cancel', {
        'id': 'cancel-before-reply',
      }),
      isTrue,
    );
    expect((await cancelled)['ok'], isFalse);
    await expectLater(
      fixture.bridge.invoke('callbacks.complete', {
        'id': event['id'],
        'ok': true,
        'value': {'late': true},
      }),
      throwsA(
        isA<PlatformException>().having(
          (e) => e.code,
          'code',
          'callback_revoked',
        ),
      ),
    );
    await Future<void>.delayed(Duration.zero);
    expect(fixture.ports.commits, 0);
    expect(fixture.ports.values, {'old': true});
  });

  test('脚本已返回但事务提交尚未恢复时，取消仍阻止写入', () async {
    final fixture = _Fixture();
    addTearDown(fixture.dispose);
    await fixture.start();
    fixture.ports.commitGate = Completer<void>();
    final callback = fixture.next('callback');
    await fixture.update('cancel-during-commit');
    await fixture.bridge.invoke('callbacks.complete', {
      'id': (await callback)['id'],
      'ok': true,
      'value': {'late': true},
    });
    await fixture.ports.commitEntered.future;
    expect(
      await fixture.bridge.invoke('tasks.cancel', {
        'id': 'cancel-during-commit',
      }),
      isTrue,
    );
    fixture.ports.commitGate!.complete();
    await Future<void>.delayed(Duration.zero);
    expect(fixture.ports.commits, 0);
    expect(fixture.ports.values, {'old': true});
  });

  test('替换注册后旧注册身份不能撤销命令或扩展', () async {
    final fixture = _Fixture();
    addTearDown(fixture.dispose);
    await fixture.start();
    for (final kind in ['command', 'exporter']) {
      final operation = kind == 'command'
          ? 'commands.register'
          : 'extensions.registerExporter';
      final args = <String, Object?>{
        if (kind == 'command') 'name': 'same' else 'id': 'same',
        if (kind == 'command') 'description': 'Same command',
        if (kind == 'exporter') ...{
          'label': 'Same',
          'fileName': 'same.bin',
          'mimeType': 'application/octet-stream',
        },
        'callbackId': '$kind-old',
      };
      final remove = kind == 'command'
          ? 'commands.unregister'
          : 'extensions.unregister';
      final target = kind == 'command'
          ? {'name': 'same'}
          : {'kind': 'exporter', 'id': 'same'};
      final first = await fixture.bridge.invoke(operation, args) as Map;
      expect(
        await fixture.bridge.invoke(remove, {
          ...target,
          'registrationId': first['registrationId'],
        }),
        isTrue,
      );
      final second = await fixture.bridge.invoke(operation, {
        ...args,
        'callbackId': '$kind-new',
      }) as Map;
      expect(first['registrationId'], isNot(second['registrationId']));
      expect(
        await fixture.bridge.invoke(remove, {
          ...target,
          'registrationId': first['registrationId'],
        }),
        isFalse,
      );
      if (kind == 'command') {
        expect(fixture.host.commands.registered.containsKey('same'), isTrue);
      } else {
        expect(fixture.runtime.exporters.single.value.id, 'same');
      }
      expect(
        await fixture.bridge.invoke(remove, {
          ...target,
          'registrationId': second['registrationId'],
        }),
        isTrue,
      );
    }
  });

  test('1 MiB 资产和导入回调以有界分块读取，句柄不能跨文档', () async {
    final fixture = _Fixture();
    final other = _Fixture();
    addTearDown(fixture.dispose);
    addTearDown(other.dispose);
    await fixture.start();
    await other.start();
    final source = Uint8List.fromList(
      List.generate(1024 * 1024, (i) => i % 256),
    );
    fixture.ports.asset = source;
    final reference = await fixture.bridge.invoke('files.readAsset', {
      'path': 'large.bin',
    }) as Map;
    expect(reference['length'], source.length);
    await expectLater(
      other.bridge.invoke('bytes.read', {
        'id': reference[r'$nyxBytes'],
        'offset': 0,
      }),
      throwsA(isA<PlatformException>()),
    );
    expect(await fixture.download(reference), source);

    await fixture.bridge.invoke('extensions.registerImporter', {
      'id': 'large-import',
      'label': 'Large',
      'callbackId': 'import-callback',
    });
    final callback = fixture.next('callback');
    final importing = NyxImporterRegistry.instance.importers.single.tryImport(
      'large.bin',
      source,
    );
    final event = await callback;
    final args = event['arguments'] as Map;
    expect(await fixture.download(args['bytes'] as Map), source);
    await fixture.bridge.invoke('callbacks.complete', {
      'id': event['id'],
      'ok': true,
      'value': null,
    });
    expect(await importing, isNull);
  });

  test('1 MiB 导出由有界上传句柄还原，并拒绝越界与未完成上传', () async {
    final fixture = _Fixture();
    addTearDown(fixture.dispose);
    await fixture.start();
    await fixture.bridge.invoke('extensions.registerExporter', {
      'id': 'large-export',
      'label': 'Large',
      'callbackId': 'export-callback',
      'fileName': 'large.bin',
      'mimeType': 'application/octet-stream',
    });
    final callback = fixture.next('callback');
    final exporting = fixture.runtime.exporters.single.value.export();
    final event = await callback;
    final bytes = Uint8List.fromList(
      List.generate(1024 * 1024, (i) => i % 251),
    );
    final reference = await fixture.bridge.invoke('bytes.open', {
      'length': bytes.length,
    }) as Map;
    final id = reference[r'$nyxBytes'];
    await expectLater(
      fixture.bridge.invoke('bytes.write', {
        'id': id,
        'offset': 1,
        'data': 'AA==',
      }),
      throwsA(isA<PlatformException>()),
    );
    for (var offset = 0; offset < bytes.length; offset += 48 * 1024) {
      final end = (offset + 48 * 1024).clamp(0, bytes.length);
      await fixture.bridge.invoke('bytes.write', {
        'id': id,
        'offset': offset,
        'data': base64Encode(bytes.sublist(offset, end)),
      });
    }
    await fixture.bridge.invoke('callbacks.complete', {
      'id': event['id'],
      'ok': true,
      'value': reference,
    });
    expect(await exporting, bytes);
    expect(await fixture.bridge.invoke('bytes.close', {'id': id}), isFalse);
    final nextCallback = fixture.next('callback');
    final incomplete = fixture.runtime.exporters.single.value.export();
    final rejected = expectLater(incomplete, throwsA(isA<PlatformException>()));
    final nextEvent = await nextCallback;
    final partial =
        await fixture.bridge.invoke('bytes.open', {'length': 10}) as Map;
    await fixture.bridge.invoke('callbacks.complete', {
      'id': nextEvent['id'],
      'ok': true,
      'value': partial,
    });
    await rejected;
    expect(
      await fixture.bridge.invoke('bytes.close', {'id': partial[r'$nyxBytes']}),
      isTrue,
    );
    await expectLater(
      fixture.bridge.invoke('bytes.open', {'length': 16 * 1024 * 1024 + 1}),
      throwsA(isA<PlatformException>()),
    );
  });
}

final class _Fixture {
  final bus = NyxEventBus();
  final ports = _Ports();
  final events = StreamController<Map<String, Object?>>.broadcast(sync: true);
  late final NyxPluginRuntimeRegistry runtime;
  late NyxPluginHostContext host;
  late NyxPluginScriptBridge bridge;

  Future<void> start() async {
    runtime = NyxPluginRuntimeRegistry(
      sessionId: 'session-script-test',
      eventBus: bus,
      stateRepository: _States(),
      ports: ports,
      startPlugin: (_, context) => host = context,
    );
    await runtime.activate(
      NyxPluginRelease(
        manifest: PluginManifestV2(
          id: 'script_test',
          name: 'Script test',
          version: '1.0.0',
          minAppVersion: '1.0.0',
          contributions: PluginContributionManifest(
            permissions: {
              'variables.read',
              'variables.write',
              'commands.register',
              'files.read',
            },
          ),
        ),
        digest: 'a' * 64,
        grantedPermissions: {},
      ),
    );
    bridge = NyxPluginScriptBridge(
      host: host,
      publishEvent: (event) async {
        expect(utf8.encode(jsonEncode(event)).length, lessThan(240 * 1024));
        events.add(event);
        return true;
      },
    );
  }

  Future<Map<String, Object?>> next(String type) =>
      events.stream.firstWhere((event) => event['type'] == type);
  Future<Object?> update(String id) => bridge.invoke('tasks.start', {
    'id': id,
    'operation': 'variables.updateVariablesWith',
    'arguments': {'scope': 'chat', 'callbackId': '$id-callback'},
  });
  Future<List<int>> download(Map reference) async {
    final id = reference[r'$nyxBytes'];
    final out = BytesBuilder();
    var offset = 0;
    while (offset < (reference['length'] as int)) {
      final chunk = await bridge.invoke('bytes.read', {
        'id': id,
        'offset': offset,
      }) as Map;
      expect(utf8.encode(jsonEncode(chunk)).length, lessThan(240 * 1024));
      out.add(base64Decode(chunk['data'] as String));
      offset = chunk['offset'] as int;
    }
    await bridge.invoke('bytes.close', {'id': id});
    return out.takeBytes();
  }

  void dispose() {
    bridge.dispose();
    runtime.dispose();
    bus.dispose();
    unawaited(events.close());
  }
}

final class _Ports
    implements NyxPluginHostPorts, NyxPluginVariableTransactionPorts {
  Map<String, Object?> values = {'old': true};
  List<int> asset = [];
  int commits = 0;
  Completer<void>? commitGate;
  final commitEntered = Completer<void>();
  @override
  Future<NyxPluginVariableTransaction> captureVariableTransaction(
    NyxPluginAccess access,
    NyxVariableScope scope,
  ) async => NyxPluginVariableTransaction(
    values: values,
    commit: (next, checkCurrent) async {
      if (!commitEntered.isCompleted) commitEntered.complete();
      await commitGate?.future;
      checkCurrent();
      values = next;
      commits++;
    },
  );
  @override
  Future<List<int>> readAsset(
    NyxPluginAccess access,
    String relativePath,
  ) async => asset;
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnsupportedError('${invocation.memberName}');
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
