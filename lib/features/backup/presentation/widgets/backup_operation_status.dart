// 仅在手动备份操作或失败恢复时展示反馈，不占用正常空闲状态的页面空间。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/core/widgets/nyx_status_banner.dart';

import '../../domain/backup_failure.dart';
import '../view_models/backup_view_model.dart';

String backupFailureLabel(BackupFailureKind kind, {NyxStrings? strings}) =>
    switch (kind) {
      BackupFailureKind.notBackup =>
        strings?.text(
              '这不是 Nyx 备份，请选择备份 ZIP。',
              'This is not a Nyx backup. Please choose a backup ZIP.',
            ) ??
            '这不是 Nyx 备份，请选择备份 ZIP。',
      BackupFailureKind.corrupted =>
        strings?.text(
              '备份不完整或已损坏，请重新选择文件。',
              'The backup is incomplete or corrupted. Please choose another file.',
            ) ??
            '备份不完整或已损坏，请重新选择文件。',
      BackupFailureKind.versionTooNew =>
        strings?.text(
              '备份来自较新版本，请更新 Nyx 后再恢复。',
              'This backup was created by a newer version. Update Nyx before restoring.',
            ) ??
            '备份来自较新版本，请更新 Nyx 后再恢复。',
      BackupFailureKind.limitExceeded =>
        strings?.text(
              '备份超过可处理的大小或数量限制，请缩小备份范围。',
              'The backup exceeds the supported size or item limit. Reduce the selection and retry.',
            ) ??
            '备份超过可处理的大小或数量限制，请缩小备份范围。',
      BackupFailureKind.storage =>
        strings?.text(
              '无法完成文件操作，请检查可用空间后重试。',
              'File operation failed. Check available storage and retry.',
            ) ??
            '无法完成文件操作，请检查可用空间后重试。',
      BackupFailureKind.unavailable =>
        strings?.text(
              '当前无法访问文件，请返回后重试。',
              'Unable to access the file right now. Go back and try again.',
            ) ??
            '当前无法访问文件，请返回后重试。',
      BackupFailureKind.busy =>
        strings?.text(
              '请等待当前操作完成。',
              'Please wait for the current operation to finish.',
            ) ??
            '请等待当前操作完成。',
    };

class BackupOperationStatus extends StatelessWidget {
  const BackupOperationStatus({super.key, required this.model});

  final BackupViewModel model;

  @override
  Widget build(BuildContext context) {
    final s = NyxStrings.of(context);
    if (model.busy) {
      final label = switch (model.phase) {
        BackupPhase.measuring => s.text('正在读取备份范围…', 'Scanning backup data…'),
        BackupPhase.exporting => s.text('正在导出备份…', 'Exporting backup…'),
        BackupPhase.picking => s.text('请选择备份文件', 'Select a backup file'),
        BackupPhase.previewing => s.text('正在检查备份…', 'Checking backup…'),
        BackupPhase.restoring => s.text(
          '正在恢复，请勿关闭应用…',
          'Restoring, please keep the app open…',
        ),
        BackupPhase.idle => s.text('正在处理…', 'Processing…'),
      };
      return Padding(
        padding: const EdgeInsets.only(top: 20),
        child: Semantics(
          liveRegion: true,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(label),
              const SizedBox(height: 12),
              const LinearProgressIndicator(),
            ],
          ),
        ),
      );
    }
    final String text;
    final VoidCallback? retry;
    if (model.rollbackPending) {
      if (model.canRetryRecovery) {
        text = model.commitDirectionUnknown
            ? s.text(
                '尚未确认恢复结果。请重试，其他操作保持暂停。',
                'Restore outcome is not confirmed yet. Retry to continue; other actions remain paused.',
              )
            : model.commitCleanupPending
            ? s.text(
                '数据已恢复，收尾未完成。请重试，其他操作保持暂停。',
                'Data restored, but cleanup is incomplete. Retry to finish; other actions remain paused.',
              )
            : s.text(
                '备份恢复未能撤销。请重试撤销，完成前其他操作保持暂停。',
                'Restore rollback did not complete. Retry rollback; other actions remain paused until done.',
              );
        retry = model.retryRollback;
      } else {
        text = model.commitDirectionUnknown
            ? s.text(
                '恢复已中断，尚未确认恢复结果。写入已暂停。',
                'Restore was interrupted and the outcome is unconfirmed. Writes are paused.',
              )
            : model.commitCleanupPending
            ? s.text(
                '数据已恢复，但恢复进程已中断，无法完成清理。写入已暂停。',
                'Data restored, but the process was interrupted before cleanup finished. Writes are paused.',
              )
            : s.text(
                '恢复进程已中断，无法确认数据已撤销。写入已暂停。',
                'Restore was interrupted and rollback could not be confirmed. Writes are paused.',
              );
        retry = null;
      }
    } else if (model.rebuildFailed) {
      text = s.text(
        '数据已恢复，但尚未重新载入。请重试，完成前其他操作保持暂停。',
        'Data restored, but reloading failed. Retry to finish; other actions remain paused.',
      );
      retry = model.retryRebuild;
    } else if (model.resumeFailed) {
      text = s.text('未能恢复应用操作，请重试。', 'Failed to resume app operations. Please retry.');
      retry = model.retryResume;
    } else if (model.failure case final failure?) {
      text = backupFailureLabel(failure.kind, strings: s);
      retry = null;
    } else {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.only(top: 20),
      child: NyxStatusBanner(
        message: text,
        actions: [
          if (retry != null)
            TextButton(
              key: const Key('backup-recover'),
              onPressed: retry,
              style: nyxBannerActionStyle(context),
              child: Text(s.retry),
            ),
        ],
      ),
    );
  }
}
