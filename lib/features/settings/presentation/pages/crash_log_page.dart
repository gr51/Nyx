// 展示本机采集的未捕获异常与原生崩溃日志，支持复制、导出与清空。
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/widgets/nyx_page_scaffold.dart';
import 'package:nyx/core/diagnostics/nyx_crash_log_store.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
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
    showNyxNotice(
      context,
      NyxStrings.tr(context, '已复制诊断日志', 'Diagnostics log copied'),
    );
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
        showNyxNotice(
          context,
          NyxStrings.tr(context, '已导出诊断日志', 'Diagnostics log exported'),
        );
      }
    } catch (_) {
      if (!mounted) return;
      showNyxNotice(
        context,
        NyxStrings.tr(context, '导出日志失败，请重试', 'Failed to export log. Please try again'),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _clear() async {
    if (_log.isEmpty || _busy) return;
    final s = NyxStrings.of(context);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(s.text('清空诊断日志', 'Clear Diagnostics Log')),
        content: Text(
          s.text(
            '将删除本机保存的所有未捕获异常与崩溃记录。',
            'This will delete all locally saved uncaught exception and crash records.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(s.cancel),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(s.text('清空', 'Clear')),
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
    final s = NyxStrings.of(context);
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final hasLog = _log.isNotEmpty;

    return NyxPageScaffold(
      title: s.text('崩溃与诊断日志', 'Crash & Diagnostics Log'),
      actions: [
        if (hasLog) ...[
          IconButton(
            tooltip: s.text('复制日志', 'Copy log'),
            onPressed: _busy ? null : _copy,
            icon: const Icon(Icons.copy_rounded),
          ),
          IconButton(
            tooltip: s.text('导出日志', 'Export log'),
            onPressed: _busy ? null : _export,
            icon: const Icon(Icons.ios_share_rounded),
          ),
          IconButton(
            tooltip: s.text('清空日志', 'Clear log'),
            onPressed: _busy ? null : _clear,
            icon: const Icon(Icons.delete_outline_rounded),
          ),
        ],
      ],
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : !hasLog
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: NyxEmptyStateCard(
                  icon: Icons.verified_user_outlined,
                  title: s.text('暂无异常记录', 'No Exception Records'),
                  description: s.text(
                    '未捕获的 Dart 与 Android 异常会自动脱敏并保存在此处，方便排查与导出。',
                    'Uncaught Dart and Android exceptions are automatically sanitized and saved here for troubleshooting and export.',
                  ),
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
