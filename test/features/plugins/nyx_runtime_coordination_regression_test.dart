// 验证延迟注册、暂停撤销和依赖重启期间的会话租约回收。
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/plugins/domain/extensions/nyx_plugin_extensions.dart';
import 'package:nyx/features/plugins/domain/models/plugin_abi_v2.dart';
import 'package:nyx/features/plugins/domain/repositories/plugin_session_state_repository.dart';
import 'package:nyx/features/plugins/domain/services/nyx_event_bus.dart';
import 'package:nyx/features/plugins/domain/services/nyx_plugin_sdk.dart';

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
