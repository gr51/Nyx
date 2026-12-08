// 组装当前会话剧情大纲与分幕剧本草稿表单，支持显式保存与手动推进分幕。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/app/widgets/draft_page_scaffold.dart';
import 'package:nyx/core/widgets/nyx_empty_note.dart';
import 'package:nyx/core/widgets/nyx_form_chrome.dart';
import 'package:nyx/core/widgets/nyx_segmented_control.dart';
import 'package:nyx/domain/models/prompt_role.dart';

import '../../domain/models/chat_story_script.dart';
import '../view_models/chat_story_script_view_model.dart';

class ChatStoryScriptPage extends StatefulWidget {
  const ChatStoryScriptPage({
    super.key,
    required this.initial,
    required this.onSave,
    required this.canSave,
  });

  final ChatStoryScript initial;
  final Future<String?> Function(ChatStoryScript) onSave;
  final bool canSave;

  @override
  State<ChatStoryScriptPage> createState() => _ChatStoryScriptPageState();
}

class _ChatStoryScriptPageState extends State<ChatStoryScriptPage> {
  late final _model = ChatStoryScriptViewModel(widget.initial);
  late final _outline = TextEditingController(text: widget.initial.outline);
  late final _depth = TextEditingController(text: '${widget.initial.depth}');

  Future<void> _save() async {
    if (!widget.canSave) return;
    if (await _model.save(widget.onSave) && mounted) Navigator.pop(context);
  }

  Future<void> _editBeat({StoryBeat? existing}) async {
    final titleController = TextEditingController(text: existing?.title ?? '');
    final goalController = TextEditingController(text: existing?.goal ?? '');
    String? validationError;
    try {
      await showDialog<void>(
        context: context,
        builder: (context) => StatefulBuilder(
          builder: (context, setState) => AlertDialog(
            scrollable: true,
            title: Text(existing == null ? '新增分幕' : '编辑分幕'),
            content: SizedBox(
              width: 420,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    key: const Key('story-beat-title'),
                    controller: titleController,
                    autofocus: true,
                    maxLength: StoryBeat.maxTitleLength,
                    onChanged: (_) {
                      if (validationError != null) {
                        setState(() => validationError = null);
                      }
                    },
                    decoration: const InputDecoration(
                      labelText: '幕标题',
                      hintText: '例如：第一幕 · 雨夜重逢',
                      counterText: '',
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    key: const Key('story-beat-goal'),
                    controller: goalController,
                    minLines: 3,
                    maxLines: 6,
                    maxLength: StoryBeat.maxGoalLength,
                    onChanged: (_) {
                      if (validationError != null) {
                        setState(() => validationError = null);
                      }
                    },
                    decoration: const InputDecoration(
                      labelText: '本幕目标 / 冲突要点',
                      hintText: '描述本幕需要触发的事件、揭示的秘密或推进的关系转折',
                    ),
                  ),
                  if (validationError != null) ...[
                    const SizedBox(height: 8),
                    Text(
                      validationError!,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('取消'),
              ),
              FilledButton(
                key: const Key('story-beat-save'),
                onPressed: () {
                  final title = titleController.text.trim();
                  final goal = goalController.text.trim();
                  if (title.isEmpty && goal.isEmpty) {
                    setState(() => validationError = '请至少填写幕标题或本幕目标');
                    return;
                  }
                  final ok = existing == null
                      ? _model.addBeat(title: title, goal: goal)
                      : _model.editBeat(existing.id, title: title, goal: goal);
                  if (!ok) {
                    setState(() => validationError = '分幕内容超出长度限制');
                    return;
                  }
                  Navigator.pop(context);
                },
                child: const Text('确定'),
              ),
            ],
          ),
        ),
      );
    } finally {
      titleController.dispose();
      goalController.dispose();
    }
  }

  @override
  void dispose() {
    _outline.dispose();
    _depth.dispose();
    _model.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final nyx = context.nyx;
    return ListenableBuilder(
      listenable: _model,
      builder: (context, _) {
        final beats = _model.beats;
        final currentIndex = _model.currentBeatIndex;
        return DraftPageScaffold(
          title: '剧情剧本',
          changes: _model,
          hasChanges: () => _model.hasChanges,
          busy: _model.saving,
          saveEnabled: widget.canSave,
          saveLabel: _model.saving ? '保存中…' : '保存',
          error: _model.error,
          onSave: _save,
          body: ListView(
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            padding: const EdgeInsets.all(20),
            children: [
              SwitchListTile.adaptive(
                key: const Key('story-script-enabled'),
                contentPadding: EdgeInsets.zero,
                minTileHeight: kMinInteractiveDimension,
                title: const Text('每次请求注入剧情剧本'),
                subtitle: const Text('按大纲、当前幕目标与下一幕预告引导剧情推进'),
                value: _model.enabled,
                onChanged: _model.saving
                    ? null
                    : (value) => _model.update(enabled: value),
              ),
              const SizedBox(height: 12),
              const NyxFieldLabel('总体大纲'),
              TextField(
                key: const Key('story-script-outline'),
                controller: _outline,
                minLines: 3,
                maxLines: 6,
                enabled: !_model.saving,
                maxLength: ChatStoryScript.maxOutlineLength,
                onChanged: (value) => _model.update(outline: value),
                decoration: const InputDecoration(
                  hintText: '描述故事主线、核心矛盾或预期结局（支持 {{char}} / {{user}} 宏）',
                  hintMaxLines: 3,
                  counterText: '',
                ),
              ),
              const SizedBox(height: 20),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    '剧情分幕 (${beats.length}/${ChatStoryScript.maxBeats})',
                    style: theme.textTheme.titleMedium,
                  ),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (currentIndex != null)
                        TextButton.icon(
                          key: const Key('story-script-advance'),
                          onPressed: _model.saving
                              ? null
                              : _model.advanceCurrentBeat,
                          icon: const Icon(Icons.skip_next_rounded, size: 18),
                          label: const Text('推进下一幕'),
                        ),
                      TextButton.icon(
                        key: const Key('story-script-add-beat'),
                        onPressed: _model.canAddBeat ? () => _editBeat() : null,
                        icon: const Icon(Icons.add_rounded, size: 18),
                        label: const Text('新增分幕'),
                      ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 8),
              if (beats.isEmpty)
                const Card(
                  child: NyxEmptyNote(
                    '还没有剧情分幕',
                    hint: '点击「新增分幕」拆解章节节拍，也可仅填写上方总体大纲',
                    padding: EdgeInsets.all(20),
                  ),
                )
              else
                Card(
                  clipBehavior: Clip.antiAlias,
                  child: Column(
                    children: [
                      for (final (index, beat) in beats.indexed) ...[
                        if (index > 0) const Divider(height: 1),
                        _StoryBeatTile(
                          index: index,
                          total: beats.length,
                          beat: beat,
                          isCurrent: index == currentIndex,
                          enabled: !_model.saving,
                          accent: colors.primary,
                          muted: nyx.muted,
                          onTap: () => _editBeat(existing: beat),
                          onToggleDone: () => _model.toggleBeatDone(beat.id),
                          onSetCurrent: () => _model.setCurrentBeat(beat.id),
                          onMoveUp: index > 0
                              ? () => _model.moveBeat(index, -1)
                              : null,
                          onMoveDown: index + 1 < beats.length
                              ? () => _model.moveBeat(index, 1)
                              : null,
                          onDelete: () => _model.removeBeat(beat.id),
                        ),
                      ],
                    ],
                  ),
                ),
              const SizedBox(height: 20),
              const NyxFieldLabel('发送身份'),
              NyxSegmentedControl<PromptRole>(
                segments: const [
                  NyxSegment(value: PromptRole.system, label: '系统'),
                  NyxSegment(value: PromptRole.user, label: '用户'),
                  NyxSegment(value: PromptRole.assistant, label: '角色'),
                ],
                selected: _model.role,
                onChanged: _model.saving
                    ? null
                    : (role) => _model.update(role: role),
              ),
              const SizedBox(height: 16),
              const NyxFieldLabel('注入深度'),
              TextField(
                key: const Key('story-script-depth'),
                controller: _depth,
                enabled: !_model.saving,
                keyboardType: TextInputType.number,
                onChanged: (value) => _model.update(depth: value),
                decoration: const InputDecoration(
                  hintText: '${ChatStoryScript.defaultDepth}',
                  helperText: '0 为历史末尾；默认 2，使模型在最近两轮前接收剧本目标',
                  helperMaxLines: 4,
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _StoryBeatTile extends StatelessWidget {
  const _StoryBeatTile({
    required this.index,
    required this.total,
    required this.beat,
    required this.isCurrent,
    required this.enabled,
    required this.accent,
    required this.muted,
    required this.onTap,
    required this.onToggleDone,
    required this.onSetCurrent,
    required this.onMoveUp,
    required this.onMoveDown,
    required this.onDelete,
  });

  final int index;
  final int total;
  final StoryBeat beat;
  final bool isCurrent;
  final bool enabled;
  final Color accent;
  final Color muted;
  final VoidCallback onTap;
  final VoidCallback onToggleDone;
  final VoidCallback onSetCurrent;
  final VoidCallback? onMoveUp;
  final VoidCallback? onMoveDown;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final title = beat.title.isEmpty ? '第 ${index + 1} 幕' : beat.title;
    final badgeText = isCurrent
        ? '当前幕'
        : beat.done
        ? '已完成'
        : '待推进';
    final badgeColor = isCurrent
        ? accent
        : beat.done
        ? colors.tertiary
        : muted;

    return InkWell(
      onTap: enabled ? onTap : null,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 8, 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    '${index + 1}. $title',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleSmall?.copyWith(
                      decoration: beat.done ? TextDecoration.lineThrough : null,
                      color: beat.done ? muted : null,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: badgeColor.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 3,
                    ),
                    child: Text(
                      badgeText,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: badgeColor,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              ],
            ),
            if (beat.goal.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(
                beat.goal,
                maxLines: 4,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: beat.done ? muted : null,
                  height: 1.45,
                ),
              ),
            ],
            const SizedBox(height: 4),
            Row(
              children: [
                IconButton(
                  tooltip: beat.done ? '取消完成' : '标记完成',
                  isSelected: beat.done,
                  icon: const Icon(Icons.check_circle_outline_rounded),
                  selectedIcon: Icon(
                    Icons.check_circle_rounded,
                    color: colors.tertiary,
                  ),
                  onPressed: enabled ? onToggleDone : null,
                ),
                if (!isCurrent)
                  IconButton(
                    tooltip: '设为当前幕',
                    icon: const Icon(Icons.play_circle_outline_rounded),
                    onPressed: enabled ? onSetCurrent : null,
                  ),
                const Spacer(),
                IconButton(
                  tooltip: '上移',
                  icon: const Icon(Icons.arrow_upward_rounded, size: 19),
                  onPressed: enabled ? onMoveUp : null,
                ),
                IconButton(
                  tooltip: '下移',
                  icon: const Icon(Icons.arrow_downward_rounded, size: 19),
                  onPressed: enabled ? onMoveDown : null,
                ),
                IconButton(
                  tooltip: '删除分幕',
                  icon: Icon(
                    Icons.delete_outline_rounded,
                    color: colors.error,
                  ),
                  onPressed: enabled ? onDelete : null,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
