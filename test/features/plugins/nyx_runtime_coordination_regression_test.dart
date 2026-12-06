// 验证延迟注册、暂停撤销和依赖重启期间的会话租约回收。
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/plugins/domain/extensions/nyx_plugin_extensions.dart';
import 'package:nyx/features/plugins/domain/models/plugin_abi_v2.dart';
import 'package:nyx/features/plugins/domain/repositories/plugin_session_state_repository.dart';
import 'package:nyx/features/plugins/domain/services/nyx_event_bus.dart';
import 'package:nyx/features/plugins/domain/services/nyx_plugin_sdk.dart';
import 'package:nyx/features/rules/domain/services/rule_import_detector.dart';
import 'package:nyx/features/smart_import/domain/services/native_status_hud_source.dart';
import 'package:nyx/features/stories/domain/models/chat_turn.dart';
import 'package:nyx/features/stories/domain/services/reply_variable_projection.dart';

void main() {
  test(
    'late session layers and processors notify and disappear on pause',
    () async {
      final bus = NyxEventBus();
      late NyxPluginHostContext plugin;
      final runtime = NyxPluginRuntimeRegistry(
        sessionId: 'coordination-test',
        eventBus: bus,
        stateRepository: _States(),
        ports: _Ports(),
        startPlugin: (_, host) => plugin = host,
      );
      addTearDown(runtime.dispose);
      addTearDown(bus.dispose);
      final revisions = <int>[];
      final subscription = runtime.changes.listen(revisions.add);
      addTearDown(subscription.cancel);
      await runtime.activate(_release('runtime-plugin'));
      await Future<void>.delayed(Duration.zero);
      final activated = runtime.revision;
      plugin.extensions.registerSessionLayer(_Layer('late-layer'));
      plugin.extensions.registerReplyProcessor(_ReplyProcessor('late-reply'));
      await Future<void>.delayed(Duration.zero);
      expect(runtime.revision, activated + 2);
      expect(revisions.last, runtime.revision);
      expect(runtime.sessionLayers.single.value.id, 'late-layer');
      expect(runtime.replyProcessors.single.value.id, 'late-reply');
      final presentation = plugin.extensions.requestPresent('late-layer');
      expect(runtime.presentRequest, isNotNull);
      plugin.extensions.unregister('sessionLayer', 'late-layer');
      expect(await presentation, isFalse);
      expect(runtime.presentRequest, isNull);
      await runtime.pause('runtime-plugin');
      expect(runtime.sessionLayers, isEmpty);
      expect(runtime.replyProcessors, isEmpty);
      expect(
        () => plugin.extensions.registerSessionLayer(_Layer('stale')),
        throwsA(
          isA<PluginStateException>().having(
            (error) => error.issue,
            'issue',
            PluginStateIssue.stale,
          ),
        ),
      );
    },
  );

  test(
    'synchronous revocation invalidates an in-flight dependency restart',
    () async {
      final bus = NyxEventBus();
      final entered = Completer<void>();
      final gate = Completer<void>();
      final hosts = <String, NyxPluginHostContext>{};
      var upgrading = false;
      final runtime = NyxPluginRuntimeRegistry(
        sessionId: 'coordination-test',
        eventBus: bus,
        stateRepository: _States(),
        ports: _Ports(),
        startPlugin: (release, host) async {
          hosts[release.manifest.id] = host;
          if (upgrading && release.manifest.id == 'base-plugin') {
            entered.complete();
            await gate.future;
          }
        },
      );
      addTearDown(runtime.dispose);
      addTearDown(bus.dispose);
      final base = _release('base-plugin');
      final dependent = _release(
        'dependent-plugin',
        dependencies: {'base-plugin': '^1.0.0'},
      );
      await runtime.reconcile([dependent, base]);
      final oldDependent = hosts['dependent-plugin']!;
      upgrading = true;
      final pending = runtime.reconcile([
        _release('base-plugin', version: '1.1.0', digest: 'b' * 64),
        dependent,
      ]);
      final assertion = expectLater(pending, throwsA(anything));
      await entered.future;
      runtime.revoke('base-plugin');
      expect(runtime.activePluginIds, isEmpty);
      gate.complete();
      await assertion;
      expect(runtime.activePluginIds, isEmpty);
      expect(
        () => oldDependent.extensions.registerSessionLayer(_Layer('stale')),
        throwsA(
          isA<PluginStateException>().having(
            (error) => error.issue,
            'issue',
            PluginStateIssue.stale,
          ),
        ),
      );
      upgrading = false;
      await runtime.reconcile([base, dependent]);
      expect(runtime.activePluginIds, {'base-plugin', 'dependent-plugin'});
    },
  );

  test('domain extensions publish only on successful activation and revoke synchronously', () async {
    final bus = NyxEventBus();
    late NyxPluginHostContext plugin;
    final runtime = NyxPluginRuntimeRegistry(
      sessionId: 'public-domain-extensions',
      eventBus: bus,
      stateRepository: _States(),
      ports: _Ports(),
      startPlugin: (_, host) {
        plugin = host;
        _registerDomainExtensions(host, 'first');
        expect(ReplyVariableProjection.isInstalledFor(host.sessionId), isFalse);
        expect(RuleImportInterpreters.instance.interpreters.where((item) => item.id == 'public-interpreter'), isEmpty);
        expect(NativeStatusHudSources.instance.sources.where((item) => item.id == 'public-hud'), isEmpty);
      },
    );
    addTearDown(bus.dispose);
    addTearDown(runtime.dispose);
    await runtime.activate(_release('third-party-domain'));
    final projector = ReplyVariableProjection.createProjector(sessionId: runtime.sessionId)!;
    final interpreter = RuleImportInterpreters.instance.interpreters.singleWhere((item) => item.id == 'public-interpreter');
    final hud = NativeStatusHudSources.instance.sources.singleWhere((item) => item.id == 'public-hud');
    expect(projector.project(base: const {}, turns: const []), {'projectedBy': 'first'});
    expect(interpreter.ownsText('owned'), isTrue);
    expect(hud.ownsReplacement('owned'), isTrue);
    expect(plugin.extensions.unregister('ruleImportInterpreter', 'public-interpreter'), isTrue);
    expect(interpreter.ownsText('owned'), isFalse);
    runtime.revoke('third-party-domain');
    expect(ReplyVariableProjection.isInstalledFor(runtime.sessionId), isFalse);
    expect(projector.project(base: const {'base': 1}, turns: const []), {'base': 1});
    expect(hud.ownsReplacement('owned'), isFalse);
    expect(() => _registerDomainExtensions(plugin, 'stale'), throwsA(isA<PluginStateException>()));
  });

  test('failed replacement leaves old domain projection and imports intact', () async {
    final bus = NyxEventBus();
    var fail = false;
    var marker = 'old';
    final runtime = NyxPluginRuntimeRegistry(
      sessionId: 'domain-rollback', eventBus: bus,
      stateRepository: _States(), ports: _Ports(),
      startPlugin: (_, host) {
        _registerDomainExtensions(host, marker);
        if (fail) {
          expect(ReplyVariableProjection.createProjector(sessionId: host.sessionId)!.project(base: const {}, turns: const []), {'projectedBy': 'old'});
          throw StateError('package failed after registration');
        }
      },
    );
    addTearDown(bus.dispose);
    addTearDown(runtime.dispose);
    await runtime.activate(_release('replacement-domain'));
    final oldProjection = ReplyVariableProjection.createProjector(sessionId: runtime.sessionId)!;
    fail = true;
    marker = 'new';
    await expectLater(runtime.activate(_release('replacement-domain', digest: 'b' * 64)), throwsStateError);
    expect(runtime.activePluginIds, {'replacement-domain'});
    expect(oldProjection.project(base: const {}, turns: const []), {'projectedBy': 'old'});
    expect(RuleImportInterpreters.instance.interpreters.where((item) => item.id == 'public-interpreter').length, 1);
    fail = false;
    await runtime.activate(_release('replacement-domain', digest: 'c' * 64));
    expect(ReplyVariableProjection.createProjector(sessionId: runtime.sessionId)!.project(base: const {}, turns: const []), {'projectedBy': 'new'});
    expect(oldProjection.project(base: const {}, turns: const []), isEmpty);
    expect(RuleImportInterpreters.instance.interpreters.where((item) => item.id == 'public-interpreter').length, 1);
  });
}

void _registerDomainExtensions(NyxPluginHostContext host, String marker) {
  host.extensions.registerReplyVariableProjection(NyxReplyVariableProjection(
    id: 'public-projection', create: () => _Projector(marker), stripDirectives: (text) => text.replaceAll('<owned>', ''),
  ));
  host.extensions.registerRuleImportInterpreter(_Interpreter());
  host.extensions.registerStatusHudSource(_Hud());
}

final class _Projector extends Fake implements ReplyVariableProjector {
  _Projector(this.marker);
  final String marker;
  @override
  Map<String, Object?> project({required Map<String, Object?> base, required List<ChatTurn> turns, int? endBefore}) => {...base, 'projectedBy': marker};
}

final class _Interpreter extends Fake implements RuleImportBlockInterpreter {
  @override
  String get id => 'public-interpreter';
  @override
  bool ownsText(String text) => text == 'owned';
}

final class _Hud extends Fake implements NativeStatusHudSource {
  @override
  String get id => 'public-hud';
  @override
  bool ownsReplacement(String text) => text == 'owned';
}

NyxPluginRelease _release(
  String id, {
  String version = '1.0.0',
  String? digest,
  Map<String, String> dependencies = const {},
}) => NyxPluginRelease(
  manifest: PluginManifestV2(
    id: id,
    name: id,
    version: version,
    minAppVersion: '1.0.0',
    contributions: PluginContributionManifest(
      permissions: {'ui.render'},
      dependencies: dependencies,
    ),
  ),
  digest: digest ?? 'a' * 64,
  grantedPermissions: {'ui.render'},
);

final class _Layer extends Fake implements NyxSessionLayer {
  _Layer(this.id);
  @override
  final String id;
}

final class _ReplyProcessor extends Fake implements NyxReplyProcessor {
  _ReplyProcessor(this.id);
  @override
  final String id;
  @override
  int get priority => 0;
}

final class _States extends Fake implements PluginSessionStateRepository {}

final class _Ports extends Fake implements NyxPluginHostPorts {}
