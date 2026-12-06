// 验证表格跟踪插件的生成审阅闭环、原生槽位焦点及声明式设置交互。
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/widgets/nyx_select_field.dart';
import 'package:nyx/features/stories/presentation/pages/chat_plugins_page.dart';
import 'package:nyx/features/plugins/domain/models/plugin_abi_v2.dart';
import 'package:nyx/features/plugins/domain/repositories/plugin_session_state_repository.dart';
import 'package:nyx/features/plugins/domain/services/nyx_event_bus.dart';
import 'package:nyx/features/plugins/domain/services/nyx_plugin_sdk.dart';
import 'package:nyx/features/plugins/domain/services/sample_table_tracker_plugin.dart';
import 'package:nyx/features/plugins/presentation/widgets/plugin_settings_view.dart';
import 'package:nyx/features/plugins/presentation/widgets/plugin_slot_host.dart';
import 'package:nyx/features/tables/domain/models/table_batch.dart';
import 'package:nyx/features/tables/domain/models/table_row.dart';
import 'package:nyx/features/tables/domain/models/table_schema.dart';
import 'package:nyx/features/tables/domain/services/table_extraction_service.dart';

import '../../support/memory_plugin_package_repository.dart';

const _session = 'session-plugin-widgets';
const _message = <String, Object?>{
  'sourceMessageId': 'message-assistant',
  'sourceSwipeIndex': 2,
  'sourceCandidateId': 'candidate-assistant',
  'isUser': false,
  'rawText': '旅人阿青拥有三枚硬币。',
};
const _status = '1 条表格记录';
const _settingsTitle = '原生表格跟踪设置';
const _tableField = '目标表 ID';
const _generatedRows = '{"tableId":"tracker","rows":[{"name":"阿青","coins":3}]}';

void main() {
  group('SampleTableTrackerPlugin', () {
    testWidgets('从消息按钮生成并审阅写表，刷新来源槽位，重启后恢复设置', (tester) async {
      final fixture = _WidgetFixture(start: SampleTableTrackerPlugin.start);
      addTearDown(fixture.dispose);
      final release = _trackerRelease();
      final generation = Completer<String?>();
      final approval = Completer<bool>();
      fixture.ports.generationGate = generation;
      fixture.ports.approvalGate = approval;
      await fixture.runtime.activate(release);
      await _pump(tester, fixture.runtime, _trackerSlots());
      expect(find.text('表格 · 0'), findsOneWidget);
      expect(find.text(_status), findsNothing);
      expect(fixture.ports.prompts, isEmpty);

      // 从真实槽位按钮进入 SDK 生成，分别控制生成返回及宿主批准的时机。
      await tester.tap(find.text('提取表格'));
      await tester.pumpAndSettle();
      expect(fixture.ports.prompts, hasLength(1));
      expect(fixture.ports.prompts.single, contains(_message['rawText']));
      expect(fixture.ports.prompts.single, contains('"tableId": "tracker"'));
      expect(find.text('正在提取…'), findsOneWidget);
      expect(fixture.ports.drafts, isEmpty);

      generation.complete(_generatedRows);
      await tester.pumpAndSettle();
      final draft = fixture.ports.drafts.single;
      expect(draft.sessionId, _session);
      expect(draft.tableId, 'tracker');
      expect(draft.expectedRevision, 7);
      expect(draft.sourceMessageId, _message['sourceMessageId']);
      expect(draft.sourceSwipeIndex, 2);
      expect(draft.operations.single.kind, TableBatchOpKind.insertRow);
      expect(draft.operations.single.cells, {'name': '阿青', 'coins': 3});
      expect(fixture.ports.document.rows, isEmpty, reason: '审阅批准前不能写入表格');
      expect(find.text('表格 · 0'), findsOneWidget);
      expect(find.text(_status), findsNothing);

      approval.complete(true);
      await tester.pumpAndSettle();
      expect(fixture.ports.trace, ['generation', 'review', 'commit']);
      expect(fixture.ports.document.revision, 8);
      final row = fixture.ports.document.rows.single;
      expect(row.cells, {'name': '阿青', 'coins': 3});
      expect(row.sourceMessageId, _message['sourceMessageId']);
      expect(row.sourceSwipeIndex, 2);
      expect(find.text('表格 · 1'), findsOneWidget);
      expect(find.text(_status), findsOneWidget, reason: '状态只显示在匹配的消息和候选回复下');
      expect(find.text('正在提取…'), findsNothing);
      expect(fixture.bus.history.single.topic, 'tables.changed');
      await tester.tap(find.text('表格 · 1'));
      await tester.pumpAndSettle();
      expect(fixture.ports.openCalls, 1);

      await tester.tap(find.text(_settingsTitle));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(SwitchListTile));
      await tester.pumpAndSettle();
      await tester.enterText(_textField(_tableField), ' tracker ');
      await tester.pumpAndSettle();
      expect(
        find.byType(PluginSettingsView),
        findsOneWidget,
        reason: '更新槽位时仍保留当前设置页面',
      );
      expect(await fixture.host.settings.read(), {
        'enabled': false,
        'tableId': ' tracker ',
      });
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('表格跟踪已关闭'), findsOneWidget);
      expect(find.text('提取表格'), findsNothing);
      expect(find.text(_status), findsNothing);

      final oldHost = fixture.host;
      await fixture.runtime.pause(SampleTableTrackerPlugin.id);
      await fixture.runtime.resume(release);
      await tester.pumpAndSettle();
      expect(fixture.host, isNot(same(oldHost)));
      expect(find.text('表格跟踪已关闭'), findsOneWidget);
      await tester.tap(find.text(_settingsTitle));
      await tester.pumpAndSettle();
      expect(
        tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
        isFalse,
      );
      expect(
        tester.widget<TextField>(_textField(_tableField)).controller!.text,
        ' tracker ',
      );
      await tester.tap(find.byType(SwitchListTile));
      await tester.pumpAndSettle();
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('提取表格'), findsOneWidget);
      expect(find.text('表格 · 1'), findsOneWidget);
      expect(find.text(_status), findsOneWidget);
      expect(fixture.ports.prompts, hasLength(1));
      expect(fixture.ports.document.revision, 8);
      expect(tester.takeException(), isNull);
    });

    testWidgets('审阅拒绝不写表，按钮恢复可操作', (tester) async {
      final fixture = _WidgetFixture(start: SampleTableTrackerPlugin.start);
      addTearDown(fixture.dispose);
      fixture.ports.approvalGate = Completer<bool>()..complete(false);
      await fixture.runtime.activate(_trackerRelease());
      await _pump(tester, fixture.runtime, _trackerSlots());
      await tester.tap(find.text('提取表格'));
      await tester.pumpAndSettle();
      expect(fixture.ports.drafts, hasLength(1));
      expect(fixture.ports.trace, ['generation', 'review']);
      expect(fixture.ports.document.revision, 7);
      expect(fixture.ports.document.rows, isEmpty);
      expect(find.text('表格 · 0'), findsOneWidget);
      expect(find.text(_status), findsNothing);
      expect(
        tester
            .widget<TextButton>(find.widgetWithText(TextButton, '提取表格'))
            .onPressed,
        isNotNull,
      );
    });
  });

  group('PluginSlotHost', () {
    testWidgets('全部槽位能渲染和交互，编辑焦点保留在输入框', (tester) async {
      final actions = <Map<String, Object?>>[];
      final focus = FocusNode();
      addTearDown(focus.dispose);
      late (String, Map<String, Object?>) suggestion;
      const iconSlots = {
        PluginSlotId.composerLeading,
        PluginSlotId.composerTrailing,
        PluginSlotId.chatAppBarActions,
        PluginSlotId.chatOverlay,
      };
      final fixture = _WidgetFixture(
        start: (release, host) {
          for (final slot in PluginSlotId.values) {
            host.ui.register(
              PluginSlotContribution(
                contributionId: slot.id,
                pluginId: host.pluginId,
                slot: slot,
                label: slot.id,
                metadata: slot == PluginSlotId.composerSuggestions
                    ? const {'text': '建议正文'}
                    : const {},
                onAction: slot == PluginSlotId.composerSuggestions
                    ? null
                    : actions.add,
              ),
            );
          }
        },
      );
      addTearDown(fixture.dispose);
      await fixture.runtime.activate(
        _uiRelease(
          slots: PluginSlotId.values,
          fields: [_settingsFields().first],
        ),
      );
      await _pump(
        tester,
        fixture.runtime,
        Column(
          children: [
            TextField(focusNode: focus),
            for (final slot in PluginSlotId.values)
              PluginSlotHost(slot: slot, contextData: _message),
          ],
        ),
        onSuggestionSelected: (text, data) {
          suggestion = (text, data);
        },
      );
      await tester.enterText(find.byType(TextField), '保留输入焦点');
      expect(focus.hasPrimaryFocus, isTrue);

      for (final slot in PluginSlotId.values) {
        // 消息内联卡的标题与操作按钮使用同一文案，交互控件取按钮本身。
        final control = iconSlots.contains(slot)
            ? find.byTooltip(slot.id)
            : slot == PluginSlotId.messageInlineCard
            ? find.widgetWithText(TextButton, slot.id)
            : find.text(slot.id);
        expect(control, findsOneWidget, reason: slot.id);
        await tester.ensureVisible(control);
        await tester.tap(control);
        await tester.pumpAndSettle();
        expect(focus.hasPrimaryFocus, isTrue, reason: slot.id);
        if (slot == PluginSlotId.chatOverlay) {
          expect(find.widgetWithText(AlertDialog, slot.id), findsOneWidget);
          await tester.tap(find.text('执行'));
          await tester.pumpAndSettle();
          expect(focus.hasPrimaryFocus, isTrue);
          await tester.tap(find.text('关闭'));
          await tester.pumpAndSettle();
          expect(find.byType(AlertDialog), findsNothing);
          expect(fixture.runtime.overlay, isNull);
        } else if (slot == PluginSlotId.pluginSettings) {
          expect(find.byType(PluginSettingsView), findsOneWidget);
          await tester.pageBack();
          await tester.pumpAndSettle();
        }
        expect(focus.hasPrimaryFocus, isTrue, reason: slot.id);
      }
      expect(fixture.runtime.overlay, isNull);
      expect(suggestion.$1, '建议正文');
      expect(suggestion.$2, {
        ..._message,
        'sessionId': _session,
        'slot': 'composerSuggestions',
      });
      expect(actions, [
        for (final slot in PluginSlotId.values)
          if (slot != PluginSlotId.composerSuggestions &&
              slot != PluginSlotId.pluginSettings)
            {..._message, 'sessionId': _session, 'slot': slot.id},
      ]);
      expect(
        tester.widget<EditableText>(find.byType(EditableText)).controller.text,
        '保留输入焦点',
      );
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('浮动按钮与底部面板支持交互且不抢占焦点', (tester) async {
      final focus = FocusNode();
      addTearDown(focus.dispose);
      var taps = 0;
      final fixture = _WidgetFixture(
        start: (release, host) {
          for (final kind in ['floatingButton', 'bottomSheet']) {
            host.ui.register(
              PluginSlotContribution(
                contributionId: kind,
                pluginId: host.pluginId,
                slot: PluginSlotId.chatOverlay,
                label: kind,
                metadata: {'presentation': kind},
                onAction: (_) {
                  taps++;
                },
              ),
            );
          }
        },
      );
      addTearDown(fixture.dispose);
      await fixture.runtime.activate(
        _uiRelease(slots: [PluginSlotId.chatOverlay]),
      );
      await _pump(
        tester,
        fixture.runtime,
        Column(
          children: [
            TextField(focusNode: focus),
            const PluginSlotHost(slot: PluginSlotId.chatOverlay),
          ],
        ),
      );
      await tester.enterText(find.byType(TextField), '输入中');
      expect(find.byType(FloatingActionButton), findsOneWidget);
      await tester.tap(find.byTooltip('floatingButton'));
      await tester.pumpAndSettle();
      expect(taps, 1);
      expect(fixture.runtime.overlay, isNull);
      expect(focus.hasPrimaryFocus, isTrue);
      await tester.tap(find.byTooltip('bottomSheet'));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(BottomSheet, 'bottomSheet'), findsOneWidget);
      expect(focus.hasPrimaryFocus, isTrue);
      await tester.tap(find.text('执行'));
      await tester.pumpAndSettle();
      expect(taps, 2);
      await tester.tap(find.text('关闭'));
      await tester.pumpAndSettle();
      expect(find.byType(BottomSheet), findsNothing);
      expect(fixture.runtime.overlay, isNull);
      expect(focus.hasPrimaryFocus, isTrue);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  });

  testWidgets('会话插件页可配置原生插件、读回保存值、恢复默认及撤销入口', (tester) async {
    final fixture = _WidgetFixture(start: SampleTableTrackerPlugin.start);
    addTearDown(fixture.dispose);
    final release = _trackerRelease();
    final repository = MemoryPluginPackageRepository();
    await fixture.runtime.activate(release);
    await tester.pumpWidget(
      MaterialApp(
        home: ChatPluginsPage(
          repository: repository,
          registry: fixture.runtime,
          grants: const [],
          canChange: true,
          onChanged: (_) async => true,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('插件配置'), findsOneWidget);
    expect(find.text('暂无包插件，可在工坊安装'), findsOneWidget);
    expect(find.text(_settingsTitle), findsOneWidget);
    await tester.tap(find.text(_settingsTitle));
    await tester.pumpAndSettle();
    expect(find.byType(PluginSettingsView), findsOneWidget);
    await tester.enterText(_textField(_tableField), 'inventory');
    await tester.tap(find.byType(SwitchListTile));
    await tester.pumpAndSettle();
    expect(await fixture.host.settings.read(), {
      SampleTableTrackerPlugin.enabledSetting: false,
      SampleTableTrackerPlugin.tableSetting: 'inventory',
    });
    // 保存会刷新插件其他槽位，但不能误将当前设置页面当作已撤销。
    expect(find.byType(PluginSettingsView), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.text(_settingsTitle));
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextField>(_textField(_tableField)).controller!.text,
      'inventory',
    );
    expect(
      tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
      isFalse,
    );
    await tester.tap(find.text('恢复默认值'));
    await tester.pumpAndSettle();
    expect(await fixture.host.settings.read(), {
      SampleTableTrackerPlugin.enabledSetting: true,
      SampleTableTrackerPlugin.tableSetting:
          SampleTableTrackerPlugin.defaultTable,
    });
    await fixture.runtime.pause(release.manifest.id);
    await tester.pumpAndSettle();
    expect(find.byType(PluginSettingsView), findsNothing);
    expect(find.text('插件配置'), findsNothing);
    expect(find.text(_settingsTitle), findsNothing);
    expect(find.text('会话插件'), findsOneWidget);
    await fixture.runtime.resume(release);
    await tester.pumpAndSettle();
    expect(find.text(_settingsTitle), findsOneWidget);
    expect(repository.previews, 0);
    expect(repository.confirms, 0);
    expect(repository.removals, 0);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('声明式设置编辑五种控件，非法数字拦截，重建后读回保存值', (tester) async {
    final fixture = _WidgetFixture(start: (_, _) {});
    addTearDown(fixture.dispose);
    final fields = _settingsFields();
    final release = _uiRelease(fields: fields);
    await fixture.runtime.activate(release);
    Future<void> showForm() async {
      await _pump(
        tester,
        fixture.runtime,
        PluginSettingsView(
          fields: fields,
          values: await fixture.host.settings.read(),
          onChanged: fixture.host.settings.set,
        ),
      );
    }

    await showForm();
    expect(
      tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
      isFalse,
    );
    expect(tester.widget<TextField>(_textField('名称')).controller!.text, '默认');
    expect(tester.widget<TextField>(_textField('数量')).controller!.text, '2');
    final dropdown = find.byType(NyxSelectField<String?>);
    expect(tester.widget<NyxSelectField<String?>>(dropdown).value, '手动');
    final slider = find.byType(Slider);
    expect(tester.widget<Slider>(slider).value, 0.25);

    await tester.tap(find.byType(SwitchListTile));
    await tester.enterText(_textField('名称'), '已编辑');
    await tester.enterText(_textField('数量'), '999');
    await tester.pumpAndSettle();
    expect(find.text('请输入范围内的数字'), findsOneWidget);
    expect(await fixture.host.settings.get<num>('count'), 2);
    await tester.enterText(_textField('数量'), '4.5');
    await tester.pumpAndSettle();
    expect(find.text('请输入范围内的数字'), findsNothing);
    await tester.ensureVisible(dropdown);
    await tester.tap(dropdown);
    await tester.pumpAndSettle();
    await tester.tap(find.text('自动').last);
    await tester.pumpAndSettle();
    await tester.ensureVisible(slider);
    await tester.tapAt(
      tester.getRect(slider).centerRight - const Offset(35, 0),
    );
    await tester.pumpAndSettle();
    final savedRatio = tester.widget<Slider>(slider).value;
    expect(savedRatio, allOf(greaterThan(0.75), lessThanOrEqualTo(1)));
    expect(await fixture.host.settings.read(), {
      'enabled': true,
      'name': '已编辑',
      'count': 4.5,
      'mode': '自动',
      'ratio': savedRatio,
    });

    await tester.pumpWidget(const SizedBox.shrink());
    await fixture.runtime.pause(release.manifest.id);
    await fixture.runtime.resume(release);
    await showForm();
    expect(
      tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
      isTrue,
    );
    expect(tester.widget<TextField>(_textField('名称')).controller!.text, '已编辑');
    expect(tester.widget<TextField>(_textField('数量')).controller!.text, '4.5');
    expect(tester.widget<NyxSelectField<String?>>(dropdown).value, '自动');
    expect(tester.widget<Slider>(slider).value, savedRatio);
  });
}

Future<void> _pump(
  WidgetTester tester,
  NyxPluginRuntimeRegistry registry,
  Widget child, {
  PluginSuggestionSelected? onSuggestionSelected,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: PluginSlotScope(
          registry: registry,
          onSuggestionSelected: onSuggestionSelected,
          child: SingleChildScrollView(child: child),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Finder _textField(String label) => find.byWidgetPredicate(
  (widget) => widget is TextField && widget.decoration?.labelText == label,
);

Widget _trackerSlots() => Column(
  children: [
    const PluginSlotHost(
      slot: PluginSlotId.messageActionMenu,
      contextData: _message,
    ),
    const PluginSlotHost(
      slot: PluginSlotId.messageAfterContent,
      contextData: _message,
    ),
    PluginSlotHost(
      slot: PluginSlotId.messageAfterContent,
      contextData: {..._message, 'sourceSwipeIndex': 1},
    ),
    PluginSlotHost(
      slot: PluginSlotId.messageAfterContent,
      contextData: {..._message, 'sourceMessageId': 'other-message'},
    ),
    const PluginSlotHost(slot: PluginSlotId.composerToolbar),
    const PluginSlotHost(slot: PluginSlotId.pluginSettings),
  ],
);

List<PluginSettingField> _settingsFields() => [
  PluginSettingField(
    key: 'enabled',
    label: '启用',
    type: PluginSettingFieldType.toggle,
    defaultValue: false,
  ),
  PluginSettingField(
    key: 'name',
    label: '名称',
    type: PluginSettingFieldType.text,
    defaultValue: '默认',
  ),
  PluginSettingField(
    key: 'count',
    label: '数量',
    type: PluginSettingFieldType.number,
    defaultValue: 2,
    min: 1,
    max: 10,
  ),
  PluginSettingField(
    key: 'mode',
    label: '模式',
    type: PluginSettingFieldType.select,
    defaultValue: '手动',
    options: ['手动', '自动'],
  ),
  PluginSettingField(
    key: 'ratio',
    label: '比例',
    type: PluginSettingFieldType.slider,
    defaultValue: 0.25,
  ),
];

NyxPluginRelease _trackerRelease() {
  final manifest = SampleTableTrackerPlugin.manifest();
  return NyxPluginRelease(
    manifest: manifest,
    digest: 'a' * 64,
    grantedPermissions: manifest.contributions.permissions,
  );
}

NyxPluginRelease _uiRelease({
  Iterable<PluginSlotId> slots = const [],
  Iterable<PluginSettingField> fields = const [],
}) => NyxPluginRelease(
  manifest: PluginManifestV2(
    id: 'test_widgets',
    name: '槽位测试',
    version: '1.0.0',
    minAppVersion: '1.0.0',
    contributions: PluginContributionManifest(
      slots: slots,
      settingsSchema: fields,
      permissions: {'ui.render'},
    ),
  ),
  digest: 'b' * 64,
  grantedPermissions: {'ui.render'},
);

final class _WidgetFixture {
  _WidgetFixture({required NyxPluginEntrypoint start}) {
    ports = _TrackerPorts(bus);
    runtime = NyxPluginRuntimeRegistry(
      sessionId: _session,
      eventBus: bus,
      stateRepository: _MemoryStates(),
      ports: ports,
      startPlugin: (release, context) {
        host = context;
        return start(release, context);
      },
    );
  }

  final bus = NyxEventBus();
  late final _TrackerPorts ports;
  late final NyxPluginRuntimeRegistry runtime;
  late NyxPluginHostContext host;

  void dispose() {
    runtime.dispose();
    bus.dispose();
  }
}

final class _MemoryStates implements PluginSessionStateRepository {
  final _values = <(String, String, String), Map<String, String>>{};

  Map<String, String> _for(PluginStateScope scope) => _values.putIfAbsent((
    scope.sessionId,
    scope.pluginId,
    scope.digest,
  ), () => {});

  @override
  Future<Map<String, String>> read(PluginStateScope scope) async =>
      Map.of(_for(scope));

  @override
  Future<String?> get(PluginStateScope scope, String key) async =>
      _for(scope)[key];

  @override
  Future<void> set(
    PluginStateScope scope,
    String key,
    String value, {
    required bool Function() isCurrent,
  }) async {
    if (!isCurrent()) throw const PluginStateException(PluginStateIssue.stale);
    _for(scope)[key] = value;
  }
}

// 只替代应用的生成和审阅宿主；插件运行时、提取器和槽位都是实际实现。
final class _TrackerPorts
    implements NyxPluginHostPorts, NyxPluginTableReviewPorts {
  _TrackerPorts(this.bus);

  final NyxEventBus bus;
  final prompts = <String>[];
  final drafts = <TableExtractionDraft>[];
  final trace = <String>[];
  Completer<String?>? generationGate;
  Completer<bool>? approvalGate;
  int openCalls = 0;
  TableDocument document = TableDocument(
    sessionId: _session,
    tableId: 'tracker',
    schema: TableSchema(
      id: 'tracker',
      name: '物品记录',
      columns: const [
        TableColumn(
          id: 'name',
          name: '姓名',
          type: TableColumnType.text,
          required: true,
        ),
        TableColumn(id: 'coins', name: '硬币', type: TableColumnType.number),
      ],
    ),
    rows: const [],
    revision: 7,
  );

  void _check(NyxPluginAccess access) {
    if (!access.isCurrent ||
        access.sessionId != _session ||
        access.pluginId != SampleTableTrackerPlugin.id) {
      throw StateError('不是当前会话的跟踪插件租约');
    }
  }

  @override
  Future<String?> generate(NyxPluginAccess access, String prompt) async {
    _check(access);
    prompts.add(prompt);
    trace.add('generation');
    return generationGate == null
        ? _generatedRows
        : await generationGate!.future;
  }

  @override
  Future<TableDocument?> tableSnapshot(
    NyxPluginAccess access,
    String table,
  ) async {
    _check(access);
    return table == document.tableId ? document : null;
  }

  @override
  Future<void> openTables(NyxPluginAccess access) async {
    _check(access);
    openCalls++;
  }

  @override
  Future<TableDocument?> reviewTableDraft(
    NyxPluginAccess access,
    TableExtractionDraft draft,
  ) async {
    _check(access);
    drafts.add(draft);
    trace.add('review');
    if (approvalGate != null && !await approvalGate!.future) return null;
    _check(access);
    final approved = const TableExtractionService().preview(document, draft);
    document = TableDocument(
      sessionId: approved.sessionId,
      tableId: approved.tableId,
      schema: approved.schema,
      rows: approved.rows,
      revision: approved.revision + 1,
    );
    trace.add('commit');
    bus.publish('tables.changed', access.sessionId, {
      'tableId': document.tableId,
    });
    return document;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw StateError('不应调用宿主能力：${invocation.memberName}');
}
