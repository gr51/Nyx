// 展示角色导入草稿的资料与头像，并提供头像选择和查看入口。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';
import 'package:nyx/features/library/domain/models/character_import_draft.dart';
import 'package:nyx/features/library/domain/services/character_macros.dart';
import 'package:nyx/features/library/presentation/widgets/character_portrait.dart';

class CharacterImportPreview extends StatelessWidget {
  const CharacterImportPreview({
    super.key,
    required this.draft,
    required this.onChoosePortrait,
    this.allowViewingPortrait = true,
    this.showPortraitAction = true,
  });

  final CharacterImportDraft draft;
  final VoidCallback? onChoosePortrait;
  final bool allowViewingPortrait;
  final bool showPortraitAction;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final s = NyxStrings.of(context);
    final card = draft.card;
    final portrait = draft.portraitBytes;
    final format = switch (card.format) {
      CharacterCardFormat.v1 => s.text('V1 角色卡', 'V1 Character Card'),
      CharacterCardFormat.v2 => s.text('V2 角色卡', 'V2 Character Card'),
      CharacterCardFormat.v3 => s.text('V3 角色卡', 'V3 Character Card'),
      CharacterCardFormat.nyxCard => s.text('Nyx 原生卡', 'Nyx Card'),
      CharacterCardFormat.builtIn => s.text('内置', 'Built-in'),
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 12,
      children: [
        Semantics(
          header: true,
          child: Text(s.text('导入预览', 'Import Preview'), style: theme.textTheme.titleSmall),
        ),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 12,
          children: [
            if (portrait != null)
              CharacterPortrait(
                name: card.name,
                width: 88,
                height: 132,
                image: MemoryImage(portrait),
                canOpen: allowViewingPortrait,
              ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 6,
                children: [
                  Text(card.name, style: theme.textTheme.titleLarge),
                  Text(card.hasLorebook
                      ? s.text('$format · 含世界书', '$format · Includes Worldbook')
                      : format),
                  if (card.tags.isNotEmpty)
                    Text(card.tags.join(s.isEnglish ? ', ' : '、'), style: theme.textTheme.bodySmall),
                  if (showPortraitAction && onChoosePortrait != null)
                    TextButton.icon(
                      onPressed: onChoosePortrait,
                      icon: const Icon(Icons.add_photo_alternate_outlined),
                      label: Text(portrait == null
                          ? s.text('选择头像', 'Choose Portrait')
                          : s.text('更换头像', 'Change Portrait')),
                    ),
                ],
              ),
            ),
          ],
        ),
        if (card.description.isNotEmpty)
          _PreviewText(
            title: s.text('简介', 'Description'),
            text: previewCharacterText(card, card.description),
          ),
        if (card.openingMessage.isNotEmpty)
          _PreviewText(
            title: s.text('开场白', 'First Message'),
            text: previewCharacterText(card, card.openingMessage),
          ),
      ],
    );
  }
}

class _PreviewText extends StatelessWidget {
  const _PreviewText({required this.title, required this.text});

  final String title;
  final String text;

  @override
  Widget build(BuildContext context) => ExpansionTile(
    title: Text(title),
    tilePadding: EdgeInsets.zero,
    expandedCrossAxisAlignment: CrossAxisAlignment.start,
    children: [
      SizedBox(
        width: double.infinity,
        child: SelectableText(text),
      ),
    ],
  );
}
