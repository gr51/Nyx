// 编辑角色表情立绘：按 SillyTavern 标签上传、替换或删除每一张图片。
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';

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

String characterExpressionName(String expression) =>
    characterExpressionNames[expression] ?? expression;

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
      builder: (context) => SafeArea(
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
                    '选择表情',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
              ),
              for (final label in unused)
                ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 24),
                  title: Text(characterExpressionName(label)),
                  subtitle: Text(label),
                  onTap: () => Navigator.of(context).pop(label),
                ),
            ],
          ),
        ),
      ),
    );
    if (picked != null) await draft.chooseExpression(picked);
  }

  @override
  Widget build(BuildContext context) {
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
                '表情立绘',
                style: theme.textTheme.labelMedium?.copyWith(
                  color: nyx.muted,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            TextButton.icon(
              onPressed: busy ? null : () => _add(context),
              icon: const Icon(Icons.add_photo_alternate_outlined, size: 18),
              label: const Text('添加表情'),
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
          Semantics(
            liveRegion: true,
            child: Text(
              error,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.error,
              ),
            ),
          ),
      ],
    );
  }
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
      width: 84,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 4,
        children: [
          Stack(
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
                      : Image.memory(bytes, fit: BoxFit.cover),
                ),
              ),
              Positioned(
                top: 0,
                right: 0,
                child: IconButton(
                  tooltip: '删除 ${characterExpressionName(label)}',
                  visualDensity: VisualDensity.compact,
                  style: IconButton.styleFrom(
                    backgroundColor: Colors.black54,
                    foregroundColor: Colors.white,
                    minimumSize: const Size(28, 28),
                    padding: EdgeInsets.zero,
                  ),
                  onPressed: busy ? null : onDelete,
                  icon: const Icon(Icons.close_rounded, size: 16),
                ),
              ),
            ],
          ),
          Text(
            characterExpressionName(label),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: theme.textTheme.bodySmall?.copyWith(color: nyx.muted),
          ),
        ],
      ),
    );
  }
}
