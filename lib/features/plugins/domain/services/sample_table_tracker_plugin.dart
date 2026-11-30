// 实现会话级原生表格跟踪插件，提供提取审阅、设置开关与消息槽位更新。
import 'dart:async';

import '../../../tables/domain/models/table_row.dart';
import '../../../tables/domain/services/table_extraction_service.dart';
import '../../../tables/domain/services/table_status_panel_renderer.dart';
import '../models/plugin_abi_v2.dart';
import 'nyx_plugin_sdk.dart';

final class SampleTableTrackerPlugin {
  const SampleTableTrackerPlugin._();
  static const id = 'sample-table-tracker';
  static const tableSetting = 'tableId';
  static const enabledSetting = 'enabled';
  static const defaultTable = 'tracker';

  static PluginManifestV2 manifest() => PluginManifestV2(
    id: id,
    name: '原生表格跟踪',
    version: '1.0.0',
    minAppVersion: '1.0.0',
    contributions: PluginContributionManifest(
      slots: {
        PluginSlotId.messageActionMenu,
        PluginSlotId.messageAfterContent,
        PluginSlotId.composerToolbar,
        PluginSlotId.pluginSettings,
      },
      settingsSchema: [
        PluginSettingField(
          key: enabledSetting,
          label: '启用表格跟踪',
          type: PluginSettingFieldType.toggle,
          defaultValue: true,
        ),
        PluginSettingField(
          key: tableSetting,
          label: '目标表 ID',
          description: '先在表格页创建表格，再填写其 ID。',
          type: PluginSettingFieldType.text,
          defaultValue: defaultTable,
        ),
      ],
      permissions: {
        'chat.read',
        'chat.generate',
        'tables.read',
        'tables.write',
        'ui.render',
        'events.subscribe',
      },
    ),
  );

  static Future<void> start(
    NyxPluginRelease release,
    NyxPluginHostContext host,
  ) async {
    final state = _TrackerState(host);
    // 设置贡献保持同一对象，避免设置保存时被视为已撤销的页面。
    host.ui.register(
      PluginSlotContribution(
        contributionId: 'settings',
        pluginId: id,
        slot: PluginSlotId.pluginSettings,
        label: '原生表格跟踪设置',
        iconName: 'settings',
      ),
    );
    final settings = host.settings.changes.listen((_) {
      state.configurationEpoch++;
      unawaited(state.refresh());
    });
    final tables = host.events.subscribe('tables.changed').listen((_) {
      unawaited(state.refresh());
    });
    unawaited(
      host.revoked.then((_) async {
        state.disposed = true;
        await settings.cancel();
        await tables.cancel();
      }),
    );
    await state.refresh();
  }
}

final class _TrackerState {
  _TrackerState(this.host);
  final NyxPluginHostContext host;
  static const extractor = TableExtractionService();
  static const panelRenderer = TableStatusPanelRenderer(maxOutputBytes: 4096);
  bool disposed = false;
  bool enabled = true;
  bool busy = false;
  int configurationEpoch = 0;
  int refreshEpoch = 0;
  String tableId = SampleTableTrackerPlugin.defaultTable;
  TableDocument? table;
  final Set<String> statusIds = {};

  Future<void> refresh() async {
    final epoch = ++refreshEpoch;
    try {
      final values = await host.settings.read();
      if (disposed || epoch != refreshEpoch) return;
      enabled = values[SampleTableTrackerPlugin.enabledSetting] != false;
      final target = values[SampleTableTrackerPlugin.tableSetting];
      tableId = target is String && target.trim().isNotEmpty
          ? target.trim()
          : SampleTableTrackerPlugin.defaultTable;
      final snapshot = enabled ? await host.tables.snapshot(tableId) : null;
      if (disposed || epoch != refreshEpoch) return;
      table = snapshot;
      _register();
    } catch (_) {
      if (!disposed && epoch == refreshEpoch) {
        table = null;
        _register();
      }
    }
  }

  void _register() {
    if (disposed) return;
    for (final id in statusIds) {
      host.ui.unregister(id);
    }
    statusIds.clear();
    host.ui.register(
      PluginSlotContribution(
        contributionId: 'extract',
        pluginId: host.pluginId,
        slot: PluginSlotId.messageActionMenu,
        label: busy ? '正在提取…' : '提取表格',
        enabled: enabled && !busy,
        visible: enabled,
        iconName: 'add',
        metadata: const {'assistantOnly': true},
        onAction: (data) => _extract(data, generate: true),
      ),
    );
    host.ui.register(
      PluginSlotContribution(
        contributionId: 'parse',
        pluginId: host.pluginId,
        slot: PluginSlotId.messageActionMenu,
        label: '解析消息表格',
        enabled: enabled && !busy,
        visible: enabled,
        iconName: 'table',
        metadata: const {'requiresSource': true},
        onAction: (data) => _extract(data, generate: false),
      ),
    );
    host.ui.register(
      PluginSlotContribution(
        contributionId: 'toolbar',
        pluginId: host.pluginId,
        slot: PluginSlotId.composerToolbar,
        label: enabled ? '表格 · ${table?.rows.length ?? 0}' : '表格跟踪已关闭',
        iconName: 'table',
        selected: enabled,
        onAction: (_) => host.tables.openManager(),
      ),
    );
    if (!enabled) return;
    final snapshot = table;
    final panelText = snapshot == null
        ? null
        : panelRenderer.renderData(
            template: '{{tableName}} · {{rowCount}} 行 · 修订 {{revision}}',
            data: panelRenderer.buildData(snapshot),
            markdown: false,
          );
    final counts = <(String, int), int>{};
    for (final row in snapshot?.rows ?? const <TableRowRecord>[]) {
      final source = row.sourceMessageId;
      if (source == null) continue;
      final key = (source, row.sourceSwipeIndex ?? 0);
      counts.update(key, (value) => value + 1, ifAbsent: () => 1);
    }
    var index = 0;
    for (final entry in counts.entries) {
      final id = 'source-${index++}';
      statusIds.add(id);
      host.ui.register(
        PluginSlotContribution(
          contributionId: id,
          pluginId: host.pluginId,
          slot: PluginSlotId.messageAfterContent,
          label: '${entry.value} 条表格记录',
          subtitle: panelText,
          iconName: 'check',
          metadata: {
            'presentation': 'status',
            'sourceMessageId': entry.key.$1,
            'sourceSwipeIndex': entry.key.$2,
          },
          onAction: (_) => host.tables.openManager(),
        ),
      );
    }
  }

  Future<NyxPluginMessage?> _readSource(String messageId) async {
    if (!host.release.grantedPermissions.contains('chat.read')) return null;
    try {
      for (final message in await host.chat.readMessages(limit: 1024)) {
        if (message.id == messageId) return message;
      }
    } on UnsupportedError {
      // 旧宿主仍可从消息动作提供的文本提取。
    } on StateError {
      // 部分仅提供表格审阅的宿主没有消息读取实现。
    }
    return null;
  }

  Future<void> _extract(
    Map<String, Object?> data, {
    required bool generate,
  }) async {
    if (disposed || !enabled || busy) return;
    final body = data['rawText'];
    final messageId = data['sourceMessageId'];
    final swipe = data['sourceSwipeIndex'];
    final candidateId = data['sourceCandidateId'];
    final sourceRevision = data['sourceSessionRevision'];
    if (body is! String ||
        messageId is! String ||
        swipe is! int ||
        (candidateId != null && candidateId is! String) ||
        (sourceRevision != null && sourceRevision is! int)) {
      throw const FormatException('缺少消息来源');
    }
    busy = true;
    final epoch = configurationEpoch;
    bool current() => !disposed && enabled && epoch == configurationEpoch;
    _register();
    try {
      // 稳定身份的动作已绑定原文；旧宿主仍按选中索引核对。
      final source = candidateId == null ? await _readSource(messageId) : null;
      if (!current()) return;
      if (source != null &&
          (source.hidden || source.swipeIndex != swipe || source.text != body)) {
        throw const FormatException('来源候选已切换，请从当前消息重新提取');
      }
      final snapshot = await host.tables.snapshot(tableId);
      if (!current()) return;
      if (snapshot == null) {
        throw const FormatException('请先从输入栏创建表格，并在原生表格跟踪设置中填写目标表 ID');
      }
      final result = generate
          ? await host.generation.request(
              extractor.generationPrompt(snapshot, source?.text ?? body),
            )
          : body;
      if (!current() || result == null) return;
      if (generate && source != null) {
        final latest = await _readSource(messageId);
        if (!current()) return;
        if (latest?.text != source.text || latest?.swipeIndex != swipe) {
          throw const FormatException('来源消息已变更，请重新提取后审阅');
        }
      }
      final draft = extractor.extract(
        snapshot: snapshot,
        text: result,
        sourceMessageId: messageId,
        sourceSwipeIndex: swipe,
        sourceCandidateValue: source?.text ?? body,
        sourceCandidateId: candidateId as String?,
        sourceSessionRevision: sourceRevision as int?,
      );
      if (!current()) return;
      // 提取器已核对重放内容，只把尚未提交的行交给宿主审阅。
      final existing = snapshot.rows.map((row) => row.rowId).toSet();
      final pending = draft.operations
          .where((operation) => !existing.contains(operation.rowId))
          .toList();
      if (pending.isEmpty) return;
      await host.tables.review(
        TableExtractionDraft(
          id: draft.id,
          sessionId: draft.sessionId,
          tableId: draft.tableId,
          expectedRevision: draft.expectedRevision,
          operations: pending,
          sourceMessageId: draft.sourceMessageId,
          sourceSwipeIndex: draft.sourceSwipeIndex,
          sourceCandidateValue: draft.sourceCandidateValue,
          sourceCandidateId: draft.sourceCandidateId,
          sourceSessionRevision: draft.sourceSessionRevision,
        ),
      );
    } finally {
      busy = false;
      if (!disposed) await refresh();
    }
  }
}
