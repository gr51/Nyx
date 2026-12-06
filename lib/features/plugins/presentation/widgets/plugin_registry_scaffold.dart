// 组合插件中心标题、本地与链接安装菜单、搜索栏与列表，忙碌时阻止重复导入。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/widgets/nyx_page_scaffold.dart';
import 'package:nyx/core/widgets/nyx_form_chrome.dart';

enum _PluginInstallSource { localFile, url }

class PluginRegistryScaffold extends StatelessWidget {
  const PluginRegistryScaffold({
    super.key,
    required this.onImport,
    this.onImportFromUrl,
    required this.searchField,
    required this.body,
    this.busy = false,
    this.error,
    required this.onDismissError,
    required this.onRetry,
  });

  final VoidCallback onImport;
  final VoidCallback? onImportFromUrl;
  final Widget searchField;
  final Widget body;
  final bool busy;
  final String? error;
  final VoidCallback onDismissError;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => NyxPageScaffold(
    title: '插件中心',
    actions: [
      if (onImportFromUrl != null)
        PopupMenuButton<_PluginInstallSource>(
          key: const Key('plugins-install-menu'),
          enabled: !busy,
          tooltip: '安装插件',
          onSelected: (source) {
            switch (source) {
              case _PluginInstallSource.localFile:
                onImport();
              case _PluginInstallSource.url:
                onImportFromUrl!();
            }
          },
          itemBuilder: (_) => const [
            PopupMenuItem(
              value: _PluginInstallSource.localFile,
              child: Row(
                children: [
                  Icon(Icons.folder_open_rounded, size: 18),
                  SizedBox(width: 10),
                  Flexible(child: Text('从本地文件安装')),
                ],
              ),
            ),
            PopupMenuItem(
              value: _PluginInstallSource.url,
              child: Row(
                children: [
                  Icon(Icons.link_rounded, size: 18),
                  SizedBox(width: 10),
                  Flexible(child: Text('从链接安装 (.tpg)')),
                ],
              ),
            ),
          ],
          child: IgnorePointer(
            child: FilledButton.tonalIcon(
              onPressed: busy ? null : () {},
              icon: const Icon(Icons.add_rounded, size: 18),
              label: const Text('安装'),
              style: FilledButton.styleFrom(
                minimumSize: const Size(0, 36),
                padding: const EdgeInsets.symmetric(horizontal: 10),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
            ),
          ),
        )
      else
        FilledButton.tonalIcon(
          onPressed: busy ? null : onImport,
          icon: const Icon(Icons.add_rounded, size: 18),
          label: const Text('安装'),
          style: FilledButton.styleFrom(
            minimumSize: const Size(0, 36),
            padding: const EdgeInsets.symmetric(horizontal: 10),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
        ),
    ],
    body: Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
          child: searchField,
        ),
        if (error != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: NyxNoticeBanner(
              message: error!,
              actions: [
                TextButton(
                  onPressed: busy ? null : onRetry,
                  child: const Text('重试'),
                ),
                TextButton(
                  onPressed: onDismissError,
                  child: const Text('关闭提示'),
                ),
              ],
            ),
          ),
        Expanded(child: body),
      ],
    ),
  );
}
