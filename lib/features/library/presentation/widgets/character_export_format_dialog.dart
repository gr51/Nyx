// 在导出前选择文件格式，说明每种文件实际包含的内容。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';

import '../../domain/models/character_export.dart';

Future<CharacterExportFormat?> chooseCharacterExportFormat(
  BuildContext context, {
  required bool supportsManagedPortrait,
  required bool supportsCharx,
}) => showDialog<CharacterExportFormat>(
  context: context,
  builder: (context) {
    final s = NyxStrings.of(context);
    return AlertDialog(
      title: Text(s.text('导出角色卡', 'Export Character Card')),
      scrollable: true,
      contentPadding: const EdgeInsetsDirectional.fromSTEB(8, 8, 8, 0),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            leading: const Icon(Icons.description_outlined),
            title: const Text('JSON'),
            subtitle: Text(s.text('仅角色卡数据', 'Character card data only')),
            onTap: () => Navigator.pop(context, CharacterExportFormat.json),
          ),
          ListTile(
            enabled: supportsManagedPortrait,
            leading: const Icon(Icons.image_outlined),
            title: const Text('PNG'),
            subtitle: Text(
              supportsManagedPortrait
                  ? s.text('在主头像中嵌入角色卡', 'Embed character card in main portrait')
                  : s.text('需要本地 PNG 头像', 'Requires a local PNG portrait'),
            ),
            onTap: supportsManagedPortrait
                ? () => Navigator.pop(context, CharacterExportFormat.png)
                : null,
          ),
          ListTile(
            enabled: supportsCharx,
            leading: const Icon(Icons.folder_zip_outlined),
            title: const Text('CHARX'),
            subtitle: Text(
              supportsCharx
                  ? s.text('打包角色卡与可用素材', 'Package character card with available assets')
                  : s.text('当前角色卡不支持打包', 'Packaging is not supported for this card'),
            ),
            onTap: supportsCharx
                ? () => Navigator.pop(context, CharacterExportFormat.charx)
                : null,
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(s.cancel),
        ),
      ],
    );
  },
);
