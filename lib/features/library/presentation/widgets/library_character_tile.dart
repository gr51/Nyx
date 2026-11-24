// 展示角色库中的单张角色卡、头像与简介，并转发角色选择操作。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/platform/local_image_provider.dart';

import '../../domain/models/character_card.dart';
import 'character_portrait.dart';

class LibraryCharacterTile extends StatelessWidget {
  const LibraryCharacterTile({
    super.key,
    required this.card,
    required this.onSelect,
  });

  final CharacterCard card;
  final ValueChanged<CharacterCard> onSelect;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final path = card.portraitPath;
    final sourceLabel = switch (card.source) {
      TestCharacterSource.builtIn => '内置',
      TestCharacterSource.imported => '已导入',
      TestCharacterSource.test => '测试',
    };
    final description = card.description.replaceAll('{{char}}', card.name);
    return Card(
      semanticContainer: false,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => onSelect(card),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              CharacterPortrait(
                name: card.name,
                width: path == null ? 46 : 68,
                height: path == null ? 46 : 102,
                radius: path == null ? 23 : 8,
                image: path == null ? null : localImageProvider(path),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 6,
                  children: [
                    Wrap(
                      spacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(card.name, style: theme.textTheme.titleMedium),
                        Text(
                          sourceLabel,
                          style: theme.textTheme.labelSmall,
                        ),
                      ],
                    ),
                    if (description.isNotEmpty)
                      _Description(text: description, name: card.name),
                    if (card.tags.isNotEmpty)
                      Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        children: [
                          for (final tag in card.tags.take(5))
                            Text(tag, style: theme.textTheme.labelMedium),
                        ],
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Description extends StatelessWidget {
  const _Description({required this.text, required this.name});

  final String text;
  final String name;

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.bodyMedium;
    return LayoutBuilder(
      builder: (context, constraints) {
        final painter = TextPainter(
          text: TextSpan(text: text, style: style),
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
          maxLines: 3,
        )..layout(maxWidth: constraints.maxWidth);
        final exceeds = painter.didExceedMaxLines;
        painter.dispose();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              text,
              style: style,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
            ),
            if (exceeds)
              TextButton(
                onPressed: () => showDialog<void>(
                  context: context,
                  builder: (context) => AlertDialog(
                    title: Text(name),
                    scrollable: true,
                    content: SelectableText(text),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.of(context).pop(),
                        child: const Text('关闭'),
                      ),
                    ],
                  ),
                ),
                child: const Text('查看简介'),
              ),
          ],
        );
      },
    );
  }
}
