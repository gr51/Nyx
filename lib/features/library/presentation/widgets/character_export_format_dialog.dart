// 在导出前选择文件格式，说明每种文件实际包含的内容。
import 'package:material_ui/material_ui.dart';

import '../../domain/models/character_export.dart';

Future<CharacterExportFormat?> chooseCharacterExportFormat(
  BuildContext context, {
  required bool supportsManagedPortrait,
  bool? supportsCharx,
}) => showDialog<CharacterExportFormat>(
  context: context,
  builder: (context) => AlertDialog(
    title: const Text('导出角色卡'),
    scrollable: true,
    contentPadding: const EdgeInsetsDirectional.fromSTEB(8, 8, 8, 0),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        ListTile(
          leading: const Icon(Icons.description_outlined),
          title: const Text('JSON'),
          subtitle: const Text('仅角色卡数据'),
          onTap: () => Navigator.pop(context, CharacterExportFormat.json),
        ),
        ListTile(
          enabled: supportsManagedPortrait,
          leading: const Icon(Icons.image_outlined),
          title: const Text('PNG'),
          subtitle: Text(
            supportsManagedPortrait ? '在主头像中嵌入角色卡' : '需要本地 PNG 头像',
          ),
          onTap: supportsManagedPortrait
              ? () => Navigator.pop(context, CharacterExportFormat.png)
              : null,
        ),
        ListTile(
          enabled: supportsCharx ?? supportsManagedPortrait,
          leading: const Icon(Icons.folder_zip_outlined),
          title: const Text('CHARX'),
          subtitle: Text(
            (supportsCharx ?? supportsManagedPortrait)
                ? '打包角色卡和已托管图片'
                : '需要本地图片',
          ),
          onTap: (supportsCharx ?? supportsManagedPortrait)
              ? () => Navigator.pop(context, CharacterExportFormat.charx)
              : null,
        ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
    ],
  ),
);
