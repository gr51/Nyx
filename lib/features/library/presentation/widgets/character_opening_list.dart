// 以单选列表展示默认与备选开场白，供角色详情页挑选新对话的开局，支持逐条展开全文。
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';

import '../../domain/models/character_card.dart';
import '../../domain/services/character_macros.dart';

class CharacterOpeningList extends StatelessWidget {
  const CharacterOpeningList({
    super.key,
    required this.card,
    required this.openings,
    required this.selected,
    required this.onSelect,
  });

  final CharacterCard card;
  final List<String> openings;
  final int selected;
  final ValueChanged<int> onSelect;

  static final _hiddenBlocks = RegExp(
    r'<!--[\s\S]*?-->|'
    r'<(script|style|updatevariable|initvar|thinking|thought)(?:\s[^>]*)?>[\s\S]*?</\1\s*>|'
    r'\[initvar\][\s\S]*?\[/initvar\]|'
    r'```html[\s\S]*?```',
    caseSensitive: false,
  );
  static final _htmlTags = RegExp(r'</?[a-zA-Z][^>]*>');

  static String _cleanOpeningPreview(String raw, NyxStrings s) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return '';
    final withoutTags = trimmed
        .replaceAll(_hiddenBlocks, '')
        .replaceAll(_htmlTags, '');
    final lines = <String>[];
    var blankRun = 0;
    for (final rawLine in withoutTags.split(String.fromCharCode(10))) {
      final line = rawLine.replaceAll(String.fromCharCode(13), '').trimRight();
      if (line.isEmpty) {
        if (lines.isNotEmpty && blankRun == 0) {
          lines.add('');
          blankRun++;
        }
      } else {
        lines.add(line);
        blankRun = 0;
      }
    }
    final cleaned = lines.join(String.fromCharCode(10)).trim();
    if (cleaned.isEmpty) {
      return s.text('（交互式卡片开场白）', '(Interactive card greeting)');
    }
    return cleaned;
  }

  @override
  Widget build(BuildContext context) {
    final s = NyxStrings.of(context);
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 10,
      children: [
        Semantics(
          header: true,
          child: Text(
            s.text('开场白', 'Greetings'),
            style: theme.textTheme.titleSmall,
          ),
        ),
        for (var i = 0; i < openings.length; i++)
          _OpeningTile(
            key: ValueKey(i),
            label: i == 0
                ? s.text('默认', 'Default')
                : s.text('备选 $i', 'Alternate $i'),
            text: _cleanOpeningPreview(
              previewCharacterText(card, openings[i]),
              s,
            ),
            selected: i == selected,
            onTap: () => onSelect(i),
          ),
      ],
    );
  }
}

class _OpeningTile extends StatefulWidget {
  const _OpeningTile({
    super.key,
    required this.label,
    required this.text,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final String text;
  final bool selected;
  final VoidCallback onTap;

  @override
  State<_OpeningTile> createState() => _OpeningTileState();
}

class _OpeningTileState extends State<_OpeningTile> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final s = NyxStrings.of(context);
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final nyx = context.nyx;
    final selected = widget.selected;
    final text = widget.text.isEmpty
        ? s.text('（空白开场白）', '(Empty greeting)')
        : widget.text;
    return Material(
      color: selected ? colors.secondaryContainer : colors.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(
          color: selected ? nyx.accent : nyx.border,
          width: selected ? 1.4 : 0.8,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: Semantics(
        selected: selected,
        inMutuallyExclusiveGroup: true,
        button: true,
        label: s.text('${widget.label}开场白', '${widget.label} greeting'),
        child: InkWell(
          onTap: () {
            if (!selected) HapticFeedback.selectionClick();
            widget.onTap();
          },
          child: Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(14, 12, 4, 12),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 8,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Icon(
                    selected
                        ? Icons.radio_button_checked_rounded
                        : Icons.radio_button_unchecked_rounded,
                    size: 20,
                    color: selected ? nyx.accent : nyx.muted,
                  ),
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 4,
                    children: [
                      Text(
                        widget.label,
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: nyx.muted,
                        ),
                      ),
                      Text(
                        text,
                        maxLines: _expanded ? null : 3,
                        overflow: _expanded
                            ? TextOverflow.visible
                            : TextOverflow.ellipsis,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          height: 1.5,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: _expanded
                      ? s.text('收起${widget.label}开场白', 'Collapse ${widget.label} greeting')
                      : s.text('展开${widget.label}开场白', 'Expand ${widget.label} greeting'),
                  onPressed: () => setState(() => _expanded = !_expanded),
                  icon: Icon(
                    _expanded
                        ? Icons.expand_less_rounded
                        : Icons.expand_more_rounded,
                    color: nyx.muted,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
