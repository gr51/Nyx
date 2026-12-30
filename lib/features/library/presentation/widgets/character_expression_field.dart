// 编辑角色表情立绘：按 SillyTavern 标签上传、替换或删除每一张图片。
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/core/widgets/nyx_status_banner.dart';

import '../../domain/models/character_expression.dart';
import '../view_models/character_editor_view_model.dart';

/// 常用表情的中文名；未列出的标签直接显示英文。
const characterExpressionNames = {
  'admiration': '敬佩',
  'amusement': '觉得好笑',
  'anger': '生气',
  'annoyance': '烦躁',
  'approval': '赞同',
  'caring': '关心',
  'confusion': '困惑',
  'curiosity': '好奇',
  'desire': '渴望',
  'disappointment': '失望',
  'disapproval': '反对',
  'disgust': '厌恶',
  'embarrassment': '害羞',
  'excitement': '兴奋',
  'fear': '害怕',
  'gratitude': '感激',
  'grief': '悲痛',
  'joy': '开心',
  'love': '爱意',
  'nervousness': '紧张',
  'neutral': '平静',
  'optimism': '乐观',
  'pride': '骄傲',
  'realization': '恍然',
  'relief': '释然',
  'remorse': '懊悔',
  'sadness': '悲伤',
  'surprise': '惊讶',
};

String characterExpressionName(
  String expression, {
  BuildContext? context,
}) {
  if (context != null && NyxStrings.of(context).isEnglish) {
    final english = _characterExpressionEnglishNames[expression];
    if (english != null) return english;
    return expression.isEmpty
        ? expression
        : '${expression[0].toUpperCase()}${expression.substring(1)}';
  }
  return characterExpressionNames[expression] ?? expression;
}

const _characterExpressionEnglishNames = {
  'admiration': 'Admiration',
  'amusement': 'Amusement',
  'anger': 'Anger',
  'annoyance': 'Annoyance',
  'approval': 'Approval',
  'caring': 'Caring',
  'confusion': 'Confusion',
  'curiosity': 'Curiosity',
  'desire': 'Desire',
  'disappointment': 'Disappointment',
  'disapproval': 'Disapproval',
  'disgust': 'Disgust',
  'embarrassment': 'Embarrassment',
  'excitement': 'Excitement',
  'fear': 'Fear',
  'gratitude': 'Gratitude',
  'grief': 'Grief',
  'joy': 'Joy',
  'love': 'Love',
  'nervousness': 'Nervousness',
  'neutral': 'Neutral',
  'optimism': 'Optimism',
  'pride': 'Pride',
  'realization': 'Realization',
  'relief': 'Relief',
  'remorse': 'Remorse',
  'sadness': 'Sadness',
  'surprise': 'Surprise',
};

class CharacterExpressionField extends StatelessWidget {
  const CharacterExpressionField({
    super.key,
    required this.draft,
    required this.expressions,
  });

  final CharacterEditorViewModel draft;

  /// 当前已有的表情标签，按 SillyTavern 顺序排列。
  final List<String> expressions;

  Future<void> _add(BuildContext context) async {
    final unused = [
      for (final label in characterExpressionLabels)
        if (!expressions.contains(label)) label,
    ];
    if (unused.isEmpty) return;
    final picked = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (context) {
        final s = NyxStrings.of(context);
        return SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(context).height * 0.7,
            ),
            child: ListView(
              shrinkWrap: true,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
                  child: Semantics(
                    header: true,
                    child: Text(
                      s.text('选择表情', 'Select Expression'),
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ),
                ),
                for (final label in unused)
                  ListTile(
                    contentPadding: const EdgeInsets.symmetric(horizontal: 24),
                    title: Text(
                      characterExpressionName(label, context: context),
                    ),
                    subtitle: s.isEnglish ? null : Text(label),
                    onTap: () => Navigator.of(context).pop(label),
                  ),
              ],
            ),
          ),
        );
      },
    );
    if (picked != null) await draft.chooseExpression(picked);
  }

  @override
  Widget build(BuildContext context) {
    final s = NyxStrings.of(context);
    final theme = Theme.of(context);
    final nyx = context.nyx;
    final busy = draft.saving || draft.pickingExpression;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 6,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                s.text('表情立绘', 'Expression Sprites'),
                style: theme.textTheme.labelMedium?.copyWith(
                  color: nyx.muted,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            TextButton.icon(
              onPressed: busy ? null : () => _add(context),
              icon: const Icon(Icons.add_photo_alternate_outlined, size: 18),
              label: Text(s.text('添加表情', 'Add Expression')),
            ),
          ],
        ),
        if (expressions.isNotEmpty)
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              for (final label in expressions)
                _ExpressionTile(
                  key: ValueKey('expression-$label'),
                  label: label,
                  image: draft.expressionImages[label],
                  busy: busy,
                  onTap: () => draft.chooseExpression(label),
                  onDelete: () => draft.removeExpression(label),
                ),
            ],
          ),
        if (draft.expressionError case final error?)
          NyxStatusBanner(
            compact: true,
            message: _localizeExpressionError(s, error),
          ),
      ],
    );
  }

  String _localizeExpressionError(NyxStrings s, String error) => switch (error) {
    '图片无法读取。' => s.text(error, 'Could not read image.'),
    '无法读取图片，请重新选择。' => s.text(error, 'Could not read image. Please choose another.'),
    '图片损坏或格式不受支持，请换一张图片。' => s.text(
      error,
      'Image is corrupted or unsupported. Please choose another.',
    ),
    '表情立绘未能保存，请重试。' => s.text(
      error,
      'Could not save expression sprite. Please retry.',
    ),
    _ => error,
  };
}

class _ExpressionTile extends StatelessWidget {
  const _ExpressionTile({
    super.key,
    required this.label,
    required this.image,
    required this.busy,
    required this.onTap,
    required this.onDelete,
  });

  final String label;
  final Uint8List? image;
  final bool busy;
  final VoidCallback onTap;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final nyx = context.nyx;
    final bytes = image;
    return SizedBox(
      width: 100,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 4,
        children: [
          InkWell(
            onTap: busy ? null : onTap,
            borderRadius: BorderRadius.circular(10),
            child: Container(
              height: 84,
              decoration: BoxDecoration(
                color: nyx.surfaceAlt,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: nyx.border, width: 0.8),
              ),
              clipBehavior: Clip.antiAlias,
              child: bytes == null
                  ? Icon(Icons.image_outlined, color: nyx.muted)
                  : Image.memory(
                      bytes,
                      fit: BoxFit.cover,
                      cacheWidth: 256,
                    ),
            ),
          ),
          Row(
            children: [
              Expanded(
                child: Text(
                  characterExpressionName(label, context: context),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(color: nyx.muted),
                ),
              ),
              IconButton(
                tooltip: NyxStrings.tr(
                  context,
                  '删除 ${characterExpressionName(label, context: context)}',
                  'Delete ${characterExpressionName(label, context: context)}',
                ),
                onPressed: busy ? null : onDelete,
                icon: Icon(
                  Icons.close_rounded,
                  size: 16,
                  color: nyx.muted,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
