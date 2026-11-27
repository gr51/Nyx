// 组装本地背景资源管理页面，并保留应用的通用资源导入入口。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/widgets/nyx_page_scaffold.dart';
import 'package:nyx/features/local_assets/presentation/widgets/local_asset_list.dart';

class LocalAssetsPage extends StatelessWidget {
  const LocalAssetsPage({super.key, required this.onImport});

  final VoidCallback onImport;

  @override
  Widget build(BuildContext context) {
    return NyxPageScaffold(
      title: '本地资源管理器',
      body: LocalAssetList(onImport: onImport),
      actions: [
        IconButton(
          tooltip: '导入资源',
          onPressed: onImport,
          icon: const Icon(Icons.add_rounded),
        ),
      ],
    );
  }
}
