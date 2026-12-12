// 角色编辑表单中的头像区：预览已保存或新选中的头像，并提供选择/更换入口与读取失败原因。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/core/platform/local_image_provider.dart';
import 'package:nyx/core/widgets/nyx_status_banner.dart';

import '../view_models/character_editor_view_model.dart';
import 'character_portrait.dart';

class CharacterPortraitField extends StatelessWidget {
  const CharacterPortraitField({super.key, required this.draft});

  final CharacterEditorViewModel draft;

  @override
  Widget build(BuildContext context) {
    final s = NyxStrings.of(context);
    final theme = Theme.of(context);
    final nyx = context.nyx;
    final picked = draft.portrait;
    final path = draft.portraitPath;
    final ImageProvider<Object>? image = picked != null
        ? MemoryImage(picked)
        : path == null
        ? null
        : localImageProvider(path);
    final name = draft.text(CharacterField.name).trim();
    final busy = draft.saving || draft.pickingPortrait;
    return Row(
      spacing: 14,
      children: [
        CharacterPortrait(
          name: name.isEmpty ? s.text('角色', 'Character') : name,
          width: 72,
          height: 72,
          radius: 16,
          showZoomIcon: false,
          image: image,
        ),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 4,
            children: [
              Text(
                s.text('头像', 'Portrait'),
                style: theme.textTheme.labelMedium?.copyWith(
                  color: nyx.muted,
                  fontWeight: FontWeight.w600,
                ),
              ),
              OutlinedButton.icon(
                onPressed: busy ? null : draft.choosePortrait,
                style: OutlinedButton.styleFrom(minimumSize: const Size(0, 48)),
                icon: const Icon(Icons.image_outlined, size: 18),
                label: Text(
                  image == null
                      ? s.text('选择头像', 'Choose Portrait')
                      : s.text('更换头像', 'Change Portrait'),
                ),
              ),
              if (draft.portraitError case final error?)
                NyxStatusBanner(
                  compact: true,
                  message: _localizePortraitError(s, error),
                ),
            ],
          ),
        ),
      ],
    );
  }

  String _localizePortraitError(NyxStrings s, String error) => switch (error) {
    '图片尺寸超出限制，请选择较小的图片。' => s.text(
      error,
      'Image exceeds the size limit. Please choose a smaller image.',
    ),
    '无法读取图片，请重新选择。' => s.text(error, 'Could not read image. Please choose another.'),
    '图片损坏或格式不受支持，请换一张图片。' => s.text(
      error,
      'Image is corrupted or unsupported. Please choose another.',
    ),
    _ => error,
  };
}
