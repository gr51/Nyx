// 组合插件中心标题、本地与链接安装菜单、搜索栏与列表，忙碌时阻止重复导入。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/widgets/nyx_page_scaffold.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/core/theme/nyx_icons.dart';
import 'package:nyx/core/widgets/nyx_app_bar_action.dart';
import 'package:nyx/core/widgets/nyx_form_chrome.dart';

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
  Widget build(BuildContext context) {
    final s = NyxStrings.of(context);
    return NyxPageScaffold(
      title: s.text('插件中心', 'Plugins'),
      actions: [
        if (onImportFromUrl != null)
          MenuAnchor(
            key: const Key('plugins-install-menu'),
            menuChildren: [
              MenuItemButton(
                leadingIcon: const Icon(Icons.folder_open_rounded, size: 18),
                onPressed: busy ? null : onImport,
                child: Text(s.text('从本地文件安装 (.tpg)', 'Install from Local File (.tpg)')),
              ),
              MenuItemButton(
                leadingIcon: const Icon(Icons.link_rounded, size: 18),
                onPressed: busy ? null : onImportFromUrl,
                child: Text(s.text('从链接安装 (.tpg)', 'Install from URL (.tpg)')),
              ),
            ],
            builder: (context, controller, _) => NyxAppBarPrimaryAction(
              icon: NyxIcons.addAction,
              label: s.text('安装', 'Install'),
              onPressed: busy
                  ? null
                  : () {
                      if (controller.isOpen) {
                        controller.close();
                      } else {
                        controller.open();
                      }
                    },
            ),
          )
        else
          NyxAppBarPrimaryAction(
            icon: NyxIcons.addAction,
            label: s.text('安装', 'Install'),
            onPressed: busy ? null : onImport,
          ),
      ],
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
            child: searchField,
          ),
          if (error != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
              child: NyxNoticeBanner(
                message: error!,
                actions: [
                  TextButton(
                    onPressed: busy ? null : onRetry,
                    child: Text(s.retry),
                  ),
                  TextButton(
                    onPressed: onDismissError,
                    child: Text(s.text('关闭提示', 'Dismiss')),
                  ),
                ],
              ),
            ),
          Expanded(child: body),
        ],
      ),
    );
  }
}
