// 只读展示最近一次恢复的时间、结果、分区与未完成的回滚；有异常时提供重试恢复，否则显示无异常。
import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/widgets/nyx_page_scaffold.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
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
      title: NyxStrings.tr(context, '恢复诊断', 'Restore Diagnosis'),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
        children: _body(context),
      ),
    ),
  );

  List<Widget> _body(BuildContext context) {
    final s = NyxStrings.of(context);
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
          message: s.text('无法读取恢复状态', 'Unable to read restore status'),
          actions: [TextButton(onPressed: _model.load, child: Text(s.retry))],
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
              label: s.text('最近一次恢复', 'Last Restore'),
              value: last == null
                  ? (diagnosis?.historyUnreadable == true
                        ? s.text('记录无法读取', 'Record unreadable')
                        : s.text('无记录', 'No record'))
                  : _formatTime(last.at),
            ),
            if (last != null) ...[
              const Divider(height: 1),
              _Row(
                label: s.text('结果', 'Outcome'),
                value: _outcomeLabel(s, last.outcome),
              ),
              const Divider(height: 1),
              _Row(
                label: s.text('涉及分区', 'Sections'),
                value: _sectionsLabel(s, last.sections),
              ),
            ],
            const Divider(height: 1),
            _Row(
              key: const Key('restore-diagnosis-pending'),
              label: s.text('未完成的回滚', 'Pending Rollback'),
              value: _pendingLabel(s, diagnosis),
              emphasize: pending != null || diagnosis?.journalUnreadable == true,
            ),
            if (pending != null) ...[
              const Divider(height: 1),
              _Row(
                label: s.text('遗留事务分区', 'Pending Sections'),
                value: _sectionsLabel(s, pending.sections),
              ),
              const Divider(height: 1),
              _Row(
                label: s.text('遗留事务更新于', 'Pending Updated'),
                value: _formatTime(pending.updatedAt),
              ),
            ],
          ],
        ),
      ),
      const SizedBox(height: 20),
      if (_model.retrying)
        Semantics(
          liveRegion: true,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                s.text('正在恢复，请勿关闭应用…', 'Restoring, please keep the app open…'),
              ),
              const SizedBox(height: 12),
              const LinearProgressIndicator(),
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
                s.text(
                  '恢复仍未完成，请检查可用空间后重试。',
                  'Restore is still incomplete. Check available storage and retry.',
                ),
                style: TextStyle(color: colors.error),
              ),
            ),
          ),
        FilledButton(
          key: const Key('restore-diagnosis-retry'),
          onPressed: _model.canRetry ? _model.retry : null,
          child: Text(s.text('重试恢复', 'Retry Restore')),
        ),
      ] else
        Text(
          s.text('无异常', 'No Issues'),
          key: const Key('restore-diagnosis-ok'),
          style: theme.textTheme.titleMedium,
        ),
    ];
  }

  String _pendingLabel(NyxStrings s, RestoreDiagnosis? diagnosis) {
    if (diagnosis?.journalUnreadable == true) {
      return s.text('恢复记录损坏，无法确认', 'Restore journal corrupted; unable to verify');
    }
    if (_model.sessionRecoveryPending && diagnosis?.pending == null) {
      return s.text('本次恢复未完成', 'Current restore incomplete');
    }
    return switch (diagnosis?.pending?.stage) {
      null => s.text('无', 'None'),
      PendingRestoreStage.rollback => s.text(
        '有，需要撤销未提交的恢复',
        'Yes, uncommitted restore needs rollback',
      ),
      PendingRestoreStage.cleanup => s.text(
        '数据已恢复，收尾未完成',
        'Data restored, cleanup pending',
      ),
      PendingRestoreStage.rollbackCleanup => s.text(
        '已撤销，收尾未完成',
        'Rolled back, cleanup pending',
      ),
    };
  }

  static String _outcomeLabel(NyxStrings s, RestoreOutcome outcome) =>
      switch (outcome) {
        RestoreOutcome.restored => s.text('已恢复', 'Restored'),
        RestoreOutcome.rolledBack => s.text(
          '已撤销，数据保持恢复前',
          'Rolled back; original data preserved',
        ),
        RestoreOutcome.interrupted => s.text('未完成', 'Interrupted'),
      };

  static String _sectionsLabel(NyxStrings s, Set<BackupSection> sections) => [
    for (final section in BackupSection.values)
      if (sections.contains(section)) backupSectionLabel(section, strings: s),
  ].join(s.text('、', ', '));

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
