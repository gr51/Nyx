// 展示本机采集的未捕获异常与原生崩溃日志，支持复制、导出与清空。
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/widgets/nyx_page_scaffold.dart';
import 'package:nyx/core/diagnostics/nyx_crash_log_store.dart';
import 'package:nyx/core/platform/local_document_save.dart';
import 'package:nyx/core/widgets/nyx_form_chrome.dart';
import 'package:nyx/core/widgets/nyx_notice.dart';

class CrashLogPage extends StatefulWidget {
  const CrashLogPage({super.key});

  @override
  State<CrashLogPage> createState() => _CrashLogPageState();
}

class _CrashLogPageState extends State<CrashLogPage> {
  String _log = '';
  bool _loading = true;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final text = await NyxCrashLogStore.instance.readAll();
    if (!mounted) return;
    setState(() {
      _log = text;
      _loading = false;
    });
  }

  Future<void> _copy() async {
    if (_log.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: _log));
    if (!mounted) return;
    showNyxNotice(context, '已复制诊断日志');
  }

  Future<void> _export() async {
    if (_log.isEmpty || _busy) return;
    setState(() => _busy = true);
    try {
      final stamp = DateTime.now()
          .toIso8601String()
          .replaceAll(':', '-')
          .split('.')
          .first;
      final result = await saveLocalDocument(
        suggestedName: 'nyx-diagnostics-$stamp.txt',
        mimeType: 'text/plain',
        bytes: Uint8List.fromList(utf8.encode(_log)),
      );
      if (!mounted) return;
      if (result == LocalDocumentSaveResult.saved) {
        showNyxNotice(context, '已导出诊断日志');
      }
    } catch (_) {
      if (!mounted) return;
      showNyxNotice(context, '导出日志失败，请重试');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _clear() async {
    if (_log.isEmpty || _busy) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('清空诊断日志'),
        content: const Text('将删除本机保存的所有未捕获异常与崩溃记录。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('清空'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _busy = true);
    await NyxCrashLogStore.instance.clear();
    if (!mounted) return;
    setState(() {
      _log = '';
      _busy = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final hasLog = _log.isNotEmpty;

    return NyxPageScaffold(
      title: '崩溃与诊断日志',
      actions: [
        if (hasLog) ...[
          IconButton(
            tooltip: '复制日志',
            onPressed: _busy ? null : _copy,
            icon: const Icon(Icons.copy_rounded),
          ),
          IconButton(
            tooltip: '导出日志',
            onPressed: _busy ? null : _export,
            icon: const Icon(Icons.ios_share_rounded),
          ),
          IconButton(
            tooltip: '清空日志',
            onPressed: _busy ? null : _clear,
            icon: const Icon(Icons.delete_outline_rounded),
          ),
        ],
      ],
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : !hasLog
          ? const Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: NyxEmptyStateCard(
                  icon: Icons.verified_user_outlined,
                  title: '暂无异常记录',
                  description: '未捕获的 Dart 与 Android 异常会自动脱敏并保存在此处，方便排查与导出。',
                ),
              ),
            )
          : SelectionArea(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: colors.surfaceContainerLow,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: colors.outlineVariant),
                  ),
                  child: Text(
                    _log,
                    style: theme.textTheme.bodySmall?.copyWith(
                      fontFamily: 'monospace',
                      height: 1.45,
                    ),
                  ),
                ),
              ),
            ),
    );
  }
}
