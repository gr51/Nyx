// 只读展示最近一次恢复的时间、结果、分区与未完成的回滚；有异常时提供重试恢复，否则显示无异常。
import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/widgets/nyx_page_scaffold.dart';
import 'package:nyx/core/widgets/nyx_form_chrome.dart';

import '../../domain/backup_section.dart';
import '../../domain/restore_diagnosis.dart';
import '../view_models/backup_view_model.dart';
import '../view_models/restore_diagnosis_view_model.dart';
import '../widgets/backup_section_picker.dart';

class RestoreDiagnosisPage extends StatefulWidget {
  const RestoreDiagnosisPage({super.key, required this.backup});

  final BackupViewModel backup;

  @override
  State<RestoreDiagnosisPage> createState() => _RestoreDiagnosisPageState();
}

class _RestoreDiagnosisPageState extends State<RestoreDiagnosisPage> {
  late final RestoreDiagnosisViewModel _model =
      RestoreDiagnosisViewModel(backup: widget.backup);

  @override
  void initState() {
    super.initState();
    unawaited(_model.load());
  }

  @override
  void dispose() {
    _model.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _model,
    builder: (context, _) => NyxPageScaffold(
      title: '恢复诊断',
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
        children: _body(context),
      ),
    ),
  );

  List<Widget> _body(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final diagnosis = _model.diagnosis;
    if (_model.loading && diagnosis == null) {
      return const [
        Padding(
          padding: EdgeInsets.symmetric(vertical: 40),
          child: Center(child: CircularProgressIndicator()),
        ),
      ];
    }
    if (_model.loadFailed && diagnosis == null) {
      return [
        NyxNoticeBanner(
          message: '无法读取恢复状态',
          actions: [
            TextButton(onPressed: _model.load, child: const Text('重试')),
          ],
        ),
      ];
    }
    final last = diagnosis?.lastRestore;
    final pending = diagnosis?.pending;
    return [
      Card(
        clipBehavior: Clip.antiAlias,
        child: Column(
          children: [
            _Row(
              label: '最近一次恢复',
              value: last == null
                  ? (diagnosis?.historyUnreadable == true ? '记录无法读取' : '无记录')
                  : _formatTime(last.at),
            ),
            if (last != null) ...[
              const Divider(height: 1),
              _Row(label: '结果', value: _outcomeLabel(last.outcome)),
              const Divider(height: 1),
              _Row(label: '涉及分区', value: _sectionsLabel(last.sections)),
            ],
            const Divider(height: 1),
            _Row(
              key: const Key('restore-diagnosis-pending'),
              label: '未完成的回滚',
              value: _pendingLabel(diagnosis),
              emphasize: pending != null || diagnosis?.journalUnreadable == true,
            ),
            if (pending != null) ...[
              const Divider(height: 1),
              _Row(label: '遗留事务分区', value: _sectionsLabel(pending.sections)),
              const Divider(height: 1),
              _Row(label: '遗留事务更新于', value: _formatTime(pending.updatedAt)),
            ],
          ],
        ),
      ),
      const SizedBox(height: 20),
      if (_model.retrying)
        Semantics(
          liveRegion: true,
          child: const Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('正在恢复，请勿关闭应用…'),
              SizedBox(height: 12),
              LinearProgressIndicator(),
            ],
          ),
        )
      else if (_model.hasIssue) ...[
        if (_model.retryFailed)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Semantics(
              liveRegion: true,
              child: Text(
                '恢复仍未完成，请检查可用空间后重试。',
                style: TextStyle(color: colors.error),
              ),
            ),
          ),
        FilledButton(
          key: const Key('restore-diagnosis-retry'),
          onPressed: _model.canRetry ? _model.retry : null,
          child: const Text('重试恢复'),
        ),
      ] else
        Text(
          '无异常',
          key: const Key('restore-diagnosis-ok'),
          style: theme.textTheme.titleMedium,
        ),
    ];
  }

  String _pendingLabel(RestoreDiagnosis? diagnosis) {
    if (diagnosis?.journalUnreadable == true) return '恢复记录损坏，无法确认';
    if (_model.sessionRecoveryPending && diagnosis?.pending == null) {
      return '本次恢复未完成';
    }
    return switch (diagnosis?.pending?.stage) {
      null => '无',
      PendingRestoreStage.rollback => '有，需要撤销未提交的恢复',
      PendingRestoreStage.cleanup => '数据已恢复，收尾未完成',
      PendingRestoreStage.rollbackCleanup => '已撤销，收尾未完成',
    };
  }

  static String _outcomeLabel(RestoreOutcome outcome) => switch (outcome) {
    RestoreOutcome.restored => '已恢复',
    RestoreOutcome.rolledBack => '已撤销，数据保持恢复前',
    RestoreOutcome.interrupted => '未完成',
  };

  static String _sectionsLabel(Set<BackupSection> sections) => [
    for (final section in BackupSection.values)
      if (sections.contains(section)) backupSectionLabel(section),
  ].join('、');

  static String _formatTime(DateTime utc) {
    final t = utc.toLocal();
    String two(int v) => v.toString().padLeft(2, '0');
    return '${t.year}-${two(t.month)}-${two(t.day)} ${two(t.hour)}:${two(t.minute)}';
  }
}

class _Row extends StatelessWidget {
  const _Row({
    super.key,
    required this.label,
    required this.value,
    this.emphasize = false,
  });

  final String label;
  final String value;
  final bool emphasize;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final labelStyle = theme.textTheme.bodyMedium?.copyWith(
      color: colors.onSurfaceVariant,
    );
    final valueStyle = theme.textTheme.bodyMedium?.copyWith(
      color: emphasize ? colors.error : colors.onSurface,
    );
    final largeText = MediaQuery.textScalerOf(context).scale(14) > 20;
    return MergeSemantics(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
        child: LayoutBuilder(
          builder: (context, constraints) {
            if (largeText || constraints.maxWidth < 260) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 4,
                children: [
                  Text(label, style: labelStyle),
                  Text(value, style: valueStyle),
                ],
              );
            }
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 16,
              children: [
                Flexible(child: Text(label, style: labelStyle)),
                Expanded(
                  child: Text(
                    value,
                    textAlign: TextAlign.end,
                    style: valueStyle,
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
