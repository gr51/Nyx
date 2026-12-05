// 验证脚本依赖与失败重试，以及按运行时实例去重的迟到卡挂载。
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/platform/local_plugin_runtime.dart';
import 'package:nyx/features/plugins/domain/extensions/nyx_plugin_extensions.dart';
import 'package:nyx/features/plugins/domain/models/plugin_abi_v2.dart';
import 'package:nyx/features/plugins/domain/repositories/plugin_session_state_repository.dart';
import 'package:nyx/features/plugins/domain/services/nyx_plugin_sdk.dart';
import 'package:nyx/features/plugins/presentation/widgets/plugin_extension_views.dart';
import 'package:nyx/features/plugins/presentation/widgets/plugin_session_routes.dart';
import 'package:nyx/features/plugins/presentation/widgets/plugin_slot_host.dart';
import 'package:nyx/features/stories/presentation/services/chat_native_plugin_host.dart';
import 'package:nyx/features/stories/presentation/services/chat_plugin_script_lease.dart';
import 'package:nyx/features/stories/presentation/view_models/chat_view_model.dart';
import 'package:nyx/features/tables/domain/repositories/table_repository.dart';

import '../../../../support/chat_session_storage_fixture.dart';
import '../../../../support/memory_chat_generation_repository.dart';
import '../../../../support/memory_chat_session_repository.dart';
import '../../../../support/memory_model_connection_repository.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('插件全屏及嵌套路由保留原路由租约，无关导航不保留', (tester) async {
    final fixture = await _host();
    final routes = PluginSessionRoutes.forRegistry(fixture.host.registry);
    late BuildContext rootContext;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) {
            rootContext = context;
            return const Scaffold(body: Text('chat'));
          },
        ),
      ),
    );
    final source = ModalRoute.of(rootContext)!;
    late BuildContext pluginContext;
    Navigator.of(rootContext).push(
      routes.fullscreen(
        source: source,
        builder: (context) {
          pluginContext = context;
          return const Scaffold(body: Text('plugin'));
        },
      ),
    );
    await tester.pumpAndSettle();
    expect(routes.isCurrent(source), isTrue);
    final first = ModalRoute.of(pluginContext)!;
    Navigator.of(pluginContext).push(
      routes.fullscreen(
        source: first,
        builder: (_) => const Scaffold(body: Text('nested-plugin')),
      ),
    );
    await tester.pumpAndSettle();
    expect(routes.isCurrent(source), isTrue);
    expect(routes.isCurrent(first), isTrue);

    Navigator.of(pluginContext).push(
      MaterialPageRoute<void>(
        builder: (_) => const Scaffold(body: Text('unrelated')),
      ),
    );
    await tester.pumpAndSettle();
    expect(routes.isCurrent(source), isFalse);
    expect(routes.isCurrent(first), isFalse);
    Navigator.of(pluginContext).pop();
    await tester.pumpAndSettle();
    expect(routes.isCurrent(source), isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('正文同步原生展示，异步空结果或失败继续后继渲染器，替换后丢弃旧结果', (tester) async {
    final fixture = await _host();
    final extensions = fixture.plugin.extensions;
    extensions.registerMessageRenderer(
      _Renderer('first', 10, () => const NyxMarkdownContent('native')),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: PluginSlotScope(
          registry: fixture.host.registry,
          child: PluginMessageBody(
            message: const NyxMessageRenderContext(
              messageId: 'message',
              role: 'assistant',
              text: 'source',
              isStreaming: false,
            ),
            markdown: (_, text) => Text(text),
            fallback: (_) => const Text('fallback'),
          ),
        ),
      ),
    );
    expect(find.text('native'), findsOneWidget);
    final pending = Completer<NyxRenderedContent?>();
    extensions.registerMessageRenderer(
      _Renderer('first', 10, () => pending.future),
    );
    extensions.registerMessageRenderer(
      _Renderer('next', 0, () => const NyxMarkdownContent('next')),
    );
    await tester.pumpAndSettle();
    expect(find.text('fallback'), findsOneWidget);
    pending.complete(null);
    await tester.pumpAndSettle();
    expect(find.text('next'), findsOneWidget);

    final failed = Completer<NyxRenderedContent?>();
    extensions.registerMessageRenderer(
      _Renderer('first', 10, () => failed.future),
    );
    await tester.pumpAndSettle();
    failed.completeError(StateError('render failed'));
    await tester.pumpAndSettle();
    expect(find.text('next'), findsOneWidget);

    final stale = Completer<NyxRenderedContent?>();
    extensions.registerMessageRenderer(
      _Renderer('first', 10, () => stale.future),
    );
    await tester.pumpAndSettle();
    extensions.registerMessageRenderer(
      _Renderer('first', 10, () => const NyxMarkdownContent('replacement')),
    );
    await tester.pumpAndSettle();
    stale.complete(const NyxMarkdownContent('stale'));
    await tester.pumpAndSettle();
    expect(find.text('replacement'), findsOneWidget);
    expect(find.text('stale'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('会话层等待异步内容，失败显示降级信息且替换后旧结果失效', (tester) async {
    final fixture = await _host();
    final pending = Completer<NyxRenderedContent>();
    fixture.plugin.extensions.registerSessionLayer(
      _Layer(() => pending.future),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: PluginSlotScope(
          registry: fixture.host.registry,
          child: Scaffold(
            body: Stack(
              children: [
                PluginSessionLayers(markdown: (_, text) => Text(text)),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byTooltip('layer'));
    await tester.pumpAndSettle();
    pending.complete(const NyxMarkdownContent('async-layer'));
    await tester.pumpAndSettle();
    expect(find.text('async-layer'), findsOneWidget);

    final stale = Completer<NyxRenderedContent>();
    fixture.plugin.extensions.registerSessionLayer(_Layer(() => stale.future));
    await tester.pumpAndSettle();
    fixture.plugin.extensions.registerSessionLayer(
      _Layer(() => const NyxMarkdownContent('new-layer')),
    );
    await tester.pumpAndSettle();
    stale.complete(const NyxMarkdownContent('stale-layer'));
    await tester.pumpAndSettle();
    expect(find.text('new-layer'), findsOneWidget);
    expect(find.text('stale-layer'), findsNothing);

    final failed = Completer<NyxRenderedContent>();
    fixture.plugin.extensions.registerSessionLayer(_Layer(() => failed.future));
    await tester.pumpAndSettle();
    failed.completeError(StateError('layer failed'));
    await tester.pumpAndSettle();
    expect(find.text('插件内容加载失败'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  test('依赖脚本可先调用 SDK，先登记的依赖声明不依赖调用顺序', () async {
    final fixture = await _host();
    final a = _lease(fixture.host, _release('script-a'));
    final b = _lease(
      fixture.host,
      _release('script-b', dependencies: const {'script-a': '^1.0.0'}),
    );
    addTearDown(a.revoke);
    addTearDown(b.revoke);

    expect(await b.invoke(_info()), containsPair('pluginId', 'script-b'));
    expect(
      fixture.host.registry.activePluginIds,
      containsAll(['script-a', 'script-b']),
    );
    final before = fixture.host.registry.activePluginIds;
    expect(await a.invoke(_info()), containsPair('pluginId', 'script-a'));
    expect(fixture.host.registry.activePluginIds, before);
    expect(await b.invoke(_info()), containsPair('pluginId', 'script-b'));
  });

  test('依赖缺失导致的挂载失败不会永久缓存，依赖登记后同一租约可重试', () async {
    final fixture = await _host();
    final b = _lease(
      fixture.host,
      _release('script-b', dependencies: const {'script-a': '^1.0.0'}),
    );
    addTearDown(b.revoke);
    await expectLater(b.invoke(_info()), throwsStateError);

    final a = _lease(fixture.host, _release('script-a'));
    addTearDown(a.revoke);
    expect(await b.invoke(_info()), containsPair('pluginId', 'script-b'));
  });

  test('撤销依赖同步撤销依赖方，依赖恢复后不复用已释放的桥', () async {
    final fixture = await _host();
    final a = _lease(fixture.host, _release('script-a'));
    final b = _lease(
      fixture.host,
      _release('script-b', dependencies: const {'script-a': '^1.0.0'}),
    );
    addTearDown(a.revoke);
    addTearDown(b.revoke);
    await b.invoke(_info());

    a.revoke();
    expect(fixture.host.registry.activePluginIds, isNot(contains('script-b')));
    await expectLater(b.invoke(_info()), throwsStateError);
    await a.invoke(_info());
    expect(await b.invoke(_info()), containsPair('pluginId', 'script-b'));
  });

  test('撤销或失效的文档不能用重试恢复旧调用', () async {
    final fixture = await _host();
    var current = true;
    final lease = _lease(
      fixture.host,
      _release('script-a'),
      isCurrent: () => current,
    );
    addTearDown(lease.revoke);
    await lease.invoke(_info());
    current = false;
    lease.revoke();
    await expectLater(lease.invoke(_info()), throwsStateError);
    expect(fixture.host.registry.activePluginIds, isNot(contains('script-a')));
  });

  test('迟到卡运行时挂载去重，替换后重挂载且失败可重试', () async {
    final fixture = await _host();
    const request = NyxCardRuntimeRequest(
      cardId: 'card',
      protocol: 'test-protocol',
      requires: 'runtime-owner',
    );
    expect(await fixture.host.attachCardRuntime(request), 'runtime-owner');

    final gate = Completer<void>();
    final first = _CardRuntime(() => gate.future);
    fixture.plugin.extensions.registerCardRuntime(first);
    final pending = fixture.host.attachCardRuntime(request);
    final repeated = fixture.host.attachCardRuntime(request);
    expect(identical(pending, repeated), isTrue);
    expect(first.calls, 1);
    gate.complete();
    await pending;
    await repeated;
    await fixture.host.attachCardRuntime(request);
    expect(first.calls, 1);

    var fail = true;
    final replacement = _CardRuntime(() async {
      if (fail) throw StateError('retry');
    });
    fixture.plugin.extensions.registerCardRuntime(replacement);
    await expectLater(
      fixture.host.attachCardRuntime(request),
      throwsStateError,
    );
    fail = false;
    await fixture.host.attachCardRuntime(request);
    await fixture.host.attachCardRuntime(request);
    expect(replacement.calls, 2);

    fixture.plugin.extensions.unregister('cardRuntime', 'runtime-owner');
    expect(await fixture.host.attachCardRuntime(request), 'runtime-owner');
    fixture.plugin.extensions.registerCardRuntime(replacement);
    await fixture.host.attachCardRuntime(request);
    expect(replacement.calls, 3);
  });
}

PluginSdkRequest _info() => PluginSdkRequest(
  operation: 'host.info',
  arguments: const {},
  isDocumentCurrent: () => true,
);

ChatPluginScriptLease _lease(
  ChatNativePluginHost host,
  NyxPluginRelease release, {
  bool Function()? isCurrent,
}) => ChatPluginScriptLease(
  host: host,
  release: release,
  isCurrent: isCurrent ?? () => true,
  readAsset: (_) async => const [],
  publishEvent: (_) async => true,
);

NyxPluginRelease _release(
  String id, {
  Map<String, String> dependencies = const {},
}) => NyxPluginRelease(
  manifest: PluginManifestV2(
    id: id,
    name: id,
    version: '1.0.0',
    minAppVersion: '0.0.0',
    contributions: PluginContributionManifest(dependencies: dependencies),
  ),
  digest: 'a' * 64,
);

Future<({ChatNativePluginHost host, NyxPluginHostContext plugin})>
_host() async {
  final sessions = MemoryChatSessionRepository();
  sessions.records['session-script-lease'] = storageSnapshot(
    id: 'session-script-lease',
  );
  final generation = MemoryChatGenerationRepository();
  final model = ChatViewModel(
    connections: MemoryModelConnectionRepository(),
    generation: generation,
    sessions: sessions,
  );
  await model.ready;
  model.openSession('session-script-lease');
  late NyxPluginHostContext plugin;
  final host = ChatNativePluginHost(
    model: model,
    sessionId: 'session-script-lease',
    states: _States(),
    tables: () => _Tables(),
    context: () => throw UnsupportedError('No UI operation'),
    isCurrent: () => true,
    includeTableTracker: false,
    plugins: [
      ChatNativePluginRegistration(
        release: _release('runtime-owner'),
        start: (_, context) => plugin = context,
      ),
    ],
  );
  addTearDown(() async {
    host.dispose();
    model.dispose();
    await generation.dispose();
  });
  await host.start();
  return (host: host, plugin: plugin);
}

final class _CardRuntime implements NyxCardRuntime {
  _CardRuntime(this.onAttach);
  final FutureOr<void> Function() onAttach;
  int calls = 0;

  @override
  String get pluginId => 'runtime-owner';
  @override
  Set<String> get protocols => const {'test-protocol'};
  @override
  FutureOr<void> attach(NyxCardRuntimeRequest request) {
    calls++;
    return onAttach();
  }
}

final class _Renderer implements NyxMessageRenderer {
  _Renderer(this.id, this.priority, this.onRender);
  @override
  final String id;
  @override
  final int priority;
  final FutureOr<NyxRenderedContent?> Function() onRender;
  @override
  FutureOr<NyxRenderedContent?> render(NyxMessageRenderContext context) =>
      onRender();
}

final class _Layer implements NyxSessionLayer {
  _Layer(this.onBuild);
  final FutureOr<NyxRenderedContent> Function() onBuild;
  @override
  String get id => 'layer';
  @override
  String get label => 'layer';
  @override
  String get iconName => 'apps';
  @override
  NyxSessionLayerKind get kind => NyxSessionLayerKind.floating;
  @override
  FutureOr<NyxRenderedContent> build() => onBuild();
}

final class _States extends Fake implements PluginSessionStateRepository {
  @override
  Future<Map<String, String>> read(PluginStateScope scope) async => const {};
}

final class _Tables extends Fake implements TableRepository {}
