// 组装本地背景资源管理页面，并保留应用的通用资源导入入口。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/widgets/nyx_page_scaffold.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/features/local_assets/presentation/widgets/local_asset_list.dart';

class LocalAssetsPage extends StatelessWidget {
  const LocalAssetsPage({super.key, required this.onImport});

  final VoidCallback onImport;

  @override
  Widget build(BuildContext context) {
    final s = NyxStrings.of(context);
    return NyxPageScaffold(
      title: s.text('本地背景图库', 'Local Backgrounds'),
      body: LocalAssetList(onImport: onImport),
      actions: [
        IconButton(
          tooltip: s.text('导入资源', 'Import Resource'),
          onPressed: onImport,
          icon: const Icon(Icons.add_rounded),
        ),
      ],
    );
  }
}
