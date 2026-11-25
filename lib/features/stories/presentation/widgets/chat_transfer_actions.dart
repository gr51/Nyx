// 在会话列表提供显式文件交换入口及简短失败反馈。
import 'package:material_ui/material_ui.dart';

class ChatTransferActions extends StatelessWidget {
  const ChatTransferActions({super.key, this.onImport, this.onExportJsonl, this.error});
  final VoidCallback? onImport;
  final VoidCallback? onExportJsonl;
  final String? error;
  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      PopupMenuButton<String>(tooltip: '聊天文件',
        enabled: onImport != null || onExportJsonl != null,
        onSelected: (value) { if (value == 'import') onImport?.call(); else onExportJsonl?.call(); },
        itemBuilder: (_) => [
          PopupMenuItem(value: 'import', enabled: onImport != null, child: const Text('导入聊天 JSONL')),
          PopupMenuItem(value: 'export', enabled: onExportJsonl != null, child: const Text('导出聊天 JSONL')),
        ],
        child: const Padding(padding: EdgeInsets.all(12), child: Row(mainAxisAlignment: MainAxisAlignment.center,
          children: [Icon(Icons.import_export), SizedBox(width: 8), Text('聊天文件')]))),
      if (error != null) Semantics(liveRegion: true, child: Text(error!,
        style: TextStyle(color: Theme.of(context).colorScheme.error))),
    ]);
}

Future<bool> confirmJsonlExport(BuildContext context) async => await showDialog<bool>(
  context: context, builder: (context) => AlertDialog(title: const Text('导出聊天 JSONL'),
    content: const Text('仅导出可见或折叠的开场与完整问答原文。隐藏、删除、单边及未完成回合不导出。'),
    actions: [TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('取消')),
      FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('导出'))])) ?? false;
