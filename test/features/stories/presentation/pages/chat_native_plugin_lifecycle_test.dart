// 验证父级闭包重建保留聊天插件租约，真实开关变化才替换宿主。
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/di/app_plugin_composition.dart';
import 'package:nyx/app/theme/app_theme.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';
import 'package:nyx/features/plugins/domain/repositories/plugin_session_state_repository.dart';
import 'package:nyx/features/plugins/domain/services/dynamic_story_events_native_plugin.dart';
import 'package:nyx/features/plugins/domain/services/nyx_plugin_sdk.dart';
import 'package:nyx/features/rules/domain/repositories/rule_repository.dart';
import 'package:nyx/features/stories/presentation/pages/chat_page.dart';
import 'package:nyx/features/stories/presentation/services/chat_native_plugin_host.dart';
import 'package:nyx/features/tables/domain/models/table_query.dart';
import 'package:nyx/features/tables/domain/models/table_row.dart';
import 'package:nyx/features/tables/domain/repositories/table_repository.dart';

import '../../../../support/memory_chat_generation_repository.dart';
import '../../../../support/memory_chat_session_repository.dart';
import '../../../../support/memory_model_connection_repository.dart';

void main() {
  testWidgets('父级闭包重建不重启插件，浮动层与全屏往返持续可用', (tester) async {
    final fixture = await _mount(tester);
    expect(fixture.contexts, hasLength(1));
    final original = fixture.contexts.single;

    await tester.tap(find.byTooltip('剧情事件'));
    await tester.pumpAndSettle();
    expect(find.text('暂无剧情事件'), findsOneWidget);

    for (var round = 0; round < 3; round++) {
      await tester.tap(find.byTooltip('剧情事件全览'));
      await tester.pumpAndSettle();
      expect(find.text('剧情事件全览'), findsOneWidget);
      expect(find.text('暂无剧情事件'), findsOneWidget);

      fixture.rebuild();
      await tester.pumpAndSettle();
      expect(fixture.contexts, hasLength(1));
      expect(original.isCurrent, isTrue);
      expect(find.text('暂无剧情事件'), findsOneWidget);

      await tester.tap(find.byType(CloseButton));
      await tester.pumpAndSettle();
      expect(find.byTooltip('打开对话抽屉'), findsOneWidget);
      expect(find.text('暂无剧情事件'), findsOneWidget);
      expect(original.isCurrent, isTrue);
      expect(tester.takeException(), isNull);
    }
    expect(fixture.generation.calls, isEmpty);
  });

  testWidgets('真实插件开关变化撤销旧租约并只启动一次新宿主', (tester) async {
    final fixture = await _mount(tester);
    final original = fixture.contexts.single;
    expect(find.byTooltip('剧情事件'), findsOneWidget);

    fixture.rebuild(enabled: false);
    await tester.pumpAndSettle();
    expect(original.isCurrent, isFalse);
    expect(find.byTooltip('剧情事件'), findsNothing);
    expect(find.byTooltip('剧情事件全览'), findsNothing);
    expect(fixture.contexts, hasLength(1));

    fixture.rebuild(enabled: true);
    await tester.pumpAndSettle();
    expect(fixture.contexts, hasLength(2));
    final replacement = fixture.contexts.last;
    expect(replacement.isCurrent, isTrue);
    expect(find.byTooltip('剧情事件'), findsOneWidget);

    fixture.rebuild();
    await tester.pumpAndSettle();
    expect(fixture.contexts, hasLength(2));
    expect(replacement.isCurrent, isTrue);
    expect(fixture.generation.calls, isEmpty);
    expect(tester.takeException(), isNull);
  });
}

Future<_Fixture> _mount(WidgetTester tester) async {
  final fixture = _Fixture();
  final sessions = MemoryChatSessionRepository();
  final connections = MemoryModelConnectionRepository();
  final states = _States();
  final tables = _EmptyTables();
  final rules = _EmptyRules();
  final builtin = ChatNativePluginHost.builtinRegistrations(
    catalog: AppPluginComposition().catalog,
    enabledIds: {DynamicStoryEventsNativePlugin.id},
  ).single;
  final registration = ChatNativePluginRegistration(
    release: builtin.release,
    start: (release, context) {
      fixture.contexts.add(context);
      return builtin.start(release, context);
    },
  );
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(480, 900);
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    await fixture.generation.dispose();
    fixture.revision.dispose();
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
  await tester.pumpWidget(
    MaterialApp(
      theme: buildNyxTheme(NyxTheme.paperInk),
      themeAnimationDuration: Duration.zero,
      home: ValueListenableBuilder<int>(
        valueListenable: fixture.revision,
        builder: (_, revision, child) => ChatPage(
          initialCharacter: const CharacterCard(
            id: 'synthetic-plugin-lifecycle',
            name: '合成插件角色',
            description: '仅用于插件生命周期回归。',
            tags: [],
            openingMessage: '合成开场白',
          ),
          connectionRepository: connections,
          generationRepository: fixture.generation,
          sessionRepository: sessions,
          tableRepository: tables,
          ruleRepository: rules,
          pluginStateRepository: states,
          nativePlugins: (_) => fixture.enabled ? [registration] : [],
          onOpenCharacters: () async => null,
          onOpenStudio: () {},
          onOpenImport: () {},
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return fixture;
}

final class _Fixture {
  final revision = ValueNotifier<int>(0);
  final contexts = <NyxPluginHostContext>[];
  final generation = MemoryChatGenerationRepository();
  var enabled = true;

  void rebuild({bool? enabled}) {
    if (enabled != null) this.enabled = enabled;
    revision.value++;
  }
}

final class _States extends Fake implements PluginSessionStateRepository {
  @override
  Future<Map<String, String>> read(PluginStateScope scope) async => const {};
}

// 页面回归只检查宿主生命周期，隔离需要平台通道的表格持久化。
final class _EmptyTables extends Fake implements TableRepository {
  @override
  Future<List<TableDocument>> listTables(String sessionId) async => const [];

  @override
  Stream<TableChangeEvent> watchChanges(String sessionId, {String? tableId}) =>
      const Stream.empty();
}

final class _EmptyRules extends Fake implements RuleRepository {
  @override
  Future<StoredRulePack?> loadPack(String sessionId) async => null;
}
