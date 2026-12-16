// 会话级角色形象与生图工作室面板：支持零配置文生图、AI 提炼出场角色与画面词、绑定参考图/定妆照、并行排队与画廊管理。
import 'dart:async';
import 'dart:typed_data';

import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/core/widgets/nyx_notice.dart';

import '../../domain/models/image_generation_protocol.dart';
import '../../domain/models/session_visual_cast.dart';
import '../../domain/services/image_generation_scheduler.dart';

Future<void> showSessionVisualStudioSheet({
  required BuildContext context,
  required ImageGenerationScheduler scheduler,
  required String sessionId,
  required String storyContextText,
  required VoidCallback onOpenImageSettings,
  Future<bool> Function(VisualCastMember member)? onUseCastAsSessionPersona,
  String? messageKey,
  String? initialSceneText,
  int initialTab = 0,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (context) => SizedBox(
      height: MediaQuery.sizeOf(context).height * 0.86,
      child: _SessionVisualStudioSheet(
        scheduler: scheduler,
        sessionId: sessionId,
        storyContextText: storyContextText,
        onOpenImageSettings: onOpenImageSettings,
        onUseCastAsSessionPersona: onUseCastAsSessionPersona,
        messageKey: messageKey,
        initialSceneText: initialSceneText,
        initialTab: initialTab,
      ),
    ),
  );
}

class _SessionVisualStudioSheet extends StatefulWidget {
  const _SessionVisualStudioSheet({
    required this.scheduler,
    required this.sessionId,
    required this.storyContextText,
    required this.onOpenImageSettings,
    this.onUseCastAsSessionPersona,
    this.messageKey,
    this.initialSceneText,
    this.initialTab = 0,
  });

  final ImageGenerationScheduler scheduler;
  final String sessionId;
  final String storyContextText;
  final VoidCallback onOpenImageSettings;
  final Future<bool> Function(VisualCastMember member)?
  onUseCastAsSessionPersona;
  final String? messageKey;
  final String? initialSceneText;
  final int initialTab;

  @override
  State<_SessionVisualStudioSheet> createState() =>
      _SessionVisualStudioSheetState();
}

class _SessionVisualStudioSheetState extends State<_SessionVisualStudioSheet>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs;
  late final TextEditingController _prompt;
  late final TextEditingController _stylePrompt;
  final Set<String> _selectedCastIds = {};
  ImageAspectRatio _aspectRatio = ImageAspectRatio.landscape43;
  bool _extractingPrompt = false;
  bool _extractingCast = false;
  bool _configured = true;
  bool _galleryGridMode = true;
  int _galleryGridColumns = 2;
  int _presentCastPage = 0;
  int _castTabPage = 0;
  int _galleryPage = 0;
  String _castSearchQuery = '';

  static const _presentCastPageSize = 8;
  static const _castTabPageSize = 6;
  static const _galleryPageSize = 18;

  String get _draftKey =>
      (widget.messageKey == null || widget.messageKey!.isEmpty)
      ? '__default__'
      : widget.messageKey!;

  @override
  void initState() {
    super.initState();
    _tabs = TabController(
      length: 3,
      vsync: this,
      initialIndex: widget.initialTab.clamp(0, 2),
    );
    final state = widget.scheduler.stateOf(widget.sessionId);
    final savedDraft = state.scenePromptDrafts[_draftKey]?.trim() ?? '';
    _prompt = TextEditingController(
      text: savedDraft.isNotEmpty
          ? savedDraft
          : (widget.initialSceneText?.trim() ?? ''),
    );
    _stylePrompt = TextEditingController(text: state.stylePrompt);
    _aspectRatio = ImageAspectRatio.fromId(state.defaultAspectRatioId);
    for (final member in state.members) {
      if (_prompt.text.isNotEmpty &&
          (_prompt.text.contains(member.name) ||
              member.aliases.any(
                (a) => a.isNotEmpty && _prompt.text.contains(a),
              ))) {
        _selectedCastIds.add(member.id);
      }
    }
    _checkConfig();
  }

  Future<void> _checkConfig() async {
    final cfg = await widget.scheduler.configRepository.load();
    if (!mounted) return;
    setState(() => _configured = cfg.activeProfile?.isReady == true);
  }

  void _syncPresentCastFromText(SessionVisualState state, String text) {
    final next = <String>{};
    if (text.isNotEmpty) {
      for (final member in state.members) {
        if (text.contains(member.name) ||
            member.aliases.any((a) => a.isNotEmpty && text.contains(a))) {
          next.add(member.id);
        }
      }
    }
    if (next.length == _selectedCastIds.length &&
        next.every(_selectedCastIds.contains)) {
      return;
    }
    setState(() {
      _selectedCastIds
        ..clear()
        ..addAll(next);
      _presentCastPage = 0;
    });
  }

  Future<void> _aiExtractScenePrompt() async {
    final ext = widget.scheduler.extractor;
    if (ext == null || _extractingPrompt) return;
    final source = (widget.initialSceneText ?? _prompt.text).trim();
    if (source.isEmpty) return;
    setState(() => _extractingPrompt = true);
    try {
      final state = await widget.scheduler.ensureLoaded(widget.sessionId);
      final extracted = await ext.extractScenePrompt(
        sceneText: source,
        knownCast: state.members,
        stylePrompt: _stylePrompt.text.trim(),
      );
      if (!mounted) return;
      if (extracted == null) {
        showNyxNotice(
          context,
          NyxStrings.tr(
            context,
            '提炼失败或超时，请检查生图提炼/对话模型连接',
            'Extraction failed or timed out. Check your image prompt/chat model connection.',
          ),
          isError: true,
        );
        return;
      }
      await widget.scheduler.saveScenePromptDraft(
        sessionId: widget.sessionId,
        messageKey: widget.messageKey,
        prompt: extracted.prompt,
      );
      if (!mounted) return;
      setState(() {
        _prompt.text = extracted.prompt;
        _selectedCastIds.clear();
        if (extracted.presentNames.isNotEmpty) {
          for (final name in extracted.presentNames) {
            for (final m in state.members) {
              if (m.matchesName(name)) _selectedCastIds.add(m.id);
            }
          }
        }
        if (_selectedCastIds.isEmpty) {
          for (final member in state.members) {
            if (extracted.prompt.contains(member.name) ||
                member.aliases.any(
                  (a) => a.isNotEmpty && extracted.prompt.contains(a),
                )) {
              _selectedCastIds.add(member.id);
            }
          }
        }
        _presentCastPage = 0;
      });
    } finally {
      if (mounted) setState(() => _extractingPrompt = false);
    }
  }

  Future<void> _aiExtractCast() async {
    if (_extractingCast) return;
    setState(() => _extractingCast = true);
    try {
      final added = await widget.scheduler.extractAndMergeCast(
        sessionId: widget.sessionId,
        contextText: widget.storyContextText,
      );
      if (!mounted) return;
      final latestStyle = widget.scheduler
          .stateOf(widget.sessionId)
          .stylePrompt
          .trim();
      if (_stylePrompt.text.trim().isEmpty && latestStyle.isNotEmpty) {
        setState(() => _stylePrompt.text = latestStyle);
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            added.isEmpty
                ? (latestStyle.isNotEmpty
                      ? NyxStrings.tr(
                          context,
                          '已同步世界观画风，未发现新的出场角色',
                          'Synced world style; no new cast members found',
                        )
                      : NyxStrings.tr(
                          context,
                          '未发现新的出场角色',
                          'No new cast members found',
                        ))
                : NyxStrings.tr(
                    context,
                    '已提炼并更新 ${added.length} 位角色档案',
                    'Extracted and updated ${added.length} character profiles',
                  ),
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _extractingCast = false);
    }
  }

  Future<void> _submitGenerate({
    bool isPortraitSheet = false,
    String? bindToMemberId,
    String? overridePrompt,
    List<String>? overrideCastIds,
  }) async {
    final promptText = (overridePrompt ?? _prompt.text).trim();
    if (promptText.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            NyxStrings.tr(
              context,
              '请先输入或提炼画面描述',
              'Enter or extract a scene description first',
            ),
          ),
        ),
      );
      return;
    }
    if (!isPortraitSheet && overridePrompt == null) {
      await widget.scheduler.saveScenePromptDraft(
        sessionId: widget.sessionId,
        messageKey: widget.messageKey,
        prompt: promptText,
      );
    }
    await widget.scheduler.updateSessionStyle(
      sessionId: widget.sessionId,
      stylePrompt: _stylePrompt.text.trim(),
      defaultAspectRatioId: _aspectRatio.id,
    );
    widget.scheduler.enqueue(
      sessionId: widget.sessionId,
      prompt: promptText,
      aspectRatio: isPortraitSheet ? ImageAspectRatio.portrait34 : _aspectRatio,
      messageKey: isPortraitSheet ? null : widget.messageKey,
      castMemberIds: overrideCastIds ?? _selectedCastIds.toList(),
      isPortraitSheet: isPortraitSheet,
      bindToMemberId: bindToMemberId,
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          NyxStrings.tr(
            context,
            '已加入后台并行生图队列，可继续正常聊天',
            'Queued for background generation; you can keep chatting',
          ),
        ),
      ),
    );
    _tabs.animateTo(2);
  }

  Future<void> _editMember([VisualCastMember? existing]) async {
    final result = await showDialog<_CastMemberDraft>(
      context: context,
      builder: (context) => _CastMemberDialog(existing: existing),
    );
    if (result == null || !mounted) return;
    await widget.scheduler.upsertCastMember(
      sessionId: widget.sessionId,
      existing: existing,
      name: result.name,
      aliases: result.aliases,
      role: result.role,
      appearancePrompt: result.appearancePrompt,
    );
  }

  Future<void> _pickReferenceImage(VisualCastMember member) async {
    final group = XTypeGroup(
      label: NyxStrings.tr(context, '图片', 'Images'),
      extensions: const ['png', 'jpg', 'jpeg', 'webp'],
    );
    final file = await openFile(acceptedTypeGroups: [group]);
    if (file == null) return;
    final bytes = await file.readAsBytes();
    if (bytes.isEmpty) return;
    await widget.scheduler.attachReferenceBytes(
      sessionId: widget.sessionId,
      memberId: member.id,
      bytes: bytes,
    );
  }

  @override
  void dispose() {
    _tabs.dispose();
    _prompt.dispose();
    _stylePrompt.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final nyx = context.nyx;
    final s = NyxStrings.of(context);
    return ListenableBuilder(
      listenable: widget.scheduler,
      builder: (context, _) {
        final state = widget.scheduler.stateOf(widget.sessionId);
        final activeTasks = widget.scheduler.activeTasksForSession(
          widget.sessionId,
        );
        return Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 12, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          s.text('会话图像', 'Session Images'),
                          style: theme.textTheme.titleMedium,
                        ),
                        if (activeTasks.isNotEmpty)
                          Text(
                            s.text(
                              '${activeTasks.length} 个生图任务正在后台并行运行',
                              '${activeTasks.length} image task(s) running in background',
                            ),
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: nyx.accent,
                            ),
                          ),
                      ],
                    ),
                  ),
                  TextButton.icon(
                    onPressed: () {
                      Navigator.pop(context);
                      widget.onOpenImageSettings();
                    },
                    icon: const Icon(Icons.tune_rounded, size: 17),
                    label: Text(s.text('生图设置', 'Image Settings')),
                  ),
                ],
              ),
            ),
            if (!_configured)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: theme.colorScheme.errorContainer.withValues(
                      alpha: 0.45,
                    ),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            s.text(
                              '尚未配置生图后端，请先点击右上角「生图设置」添加接口。',
                              'No image backend configured. Tap "Image Settings" above to add one.',
                            ),
                            style: theme.textTheme.bodySmall,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            TabBar(
              controller: _tabs,
              tabs: [
                Tab(text: s.text('生成画面', 'Generate')),
                Tab(
                  text: s.text(
                    '角色形象 (${state.members.length})',
                    'Cast (${state.members.length})',
                  ),
                ),
                Tab(
                  text: s.text(
                    '会话画廊 (${state.gallery.length}${activeTasks.isEmpty ? '' : '+${activeTasks.length}'})',
                    'Gallery (${state.gallery.length}${activeTasks.isEmpty ? '' : '+${activeTasks.length}'})',
                  ),
                ),
              ],
            ),
            Expanded(
              child: TabBarView(
                controller: _tabs,
                children: [
                  _buildGenerateTab(context, state),
                  _buildCastTab(context, state),
                  _buildGalleryTab(context, state),
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildGenerateTab(BuildContext context, SessionVisualState state) {
    final theme = Theme.of(context);
    final nyx = context.nyx;
    final s = NyxStrings.of(context);
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 24),
      children: [
        Row(
          children: [
            Text(
              s.text('画面描述', 'Scene prompt'),
              style: theme.textTheme.labelLarge,
            ),
            const Spacer(),
            if (widget.scheduler.extractor != null &&
                (widget.initialSceneText?.trim().isNotEmpty == true ||
                    _prompt.text.trim().isNotEmpty))
              TextButton.icon(
                onPressed: _extractingPrompt ? null : _aiExtractScenePrompt,
                icon: _extractingPrompt
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.auto_awesome_rounded, size: 16),
                label: Text(
                  _extractingPrompt
                      ? s.text('提炼中…', 'Extracting…')
                      : s.text('提炼剧情', 'Extract scene'),
                ),
              ),
          ],
        ),
        const SizedBox(height: 6),
        TextField(
          controller: _prompt,
          minLines: 3,
          maxLines: 6,
          onChanged: (value) {
            _syncPresentCastFromText(state, value);
            setState(() {});
          },
          decoration: InputDecoration(
            hintText: s.text(
              '描述这一幕的镜头、人物动作、神态、环境与光影；无需先绑定角色也能直接文生图',
              'Describe camera angle, action, expression, setting, and lighting; works without binding cast members',
            ),
            border: const OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 14),
        Row(
          children: [
            Text(
              s.text('出场角色', 'Cast in scene'),
              style: theme.textTheme.labelLarge,
            ),
            const Spacer(),
            if (state.members.isNotEmpty)
              TextButton.icon(
                onPressed: () => _openPresentCastPicker(state),
                icon: const Icon(Icons.add_rounded, size: 16),
                label: Text(s.text('选择角色', 'Select cast')),
              ),
          ],
        ),
        if (state.members.isEmpty)
          Text(
            s.text('暂无角色形象', 'No cast profiles yet'),
            style: theme.textTheme.bodySmall?.copyWith(color: nyx.muted),
          )
        else ...[
          () {
            final selectedMembers = [
              for (final m in state.members)
                if (_selectedCastIds.contains(m.id)) m,
            ];
            if (selectedMembers.isEmpty) {
              return Text(
                s.text(
                  '未锁定出场角色，可点击“提炼剧情”自动匹配或手动“选择角色”。',
                  'No cast selected. Tap "Extract scene" to auto-match or "Select cast" manually.',
                ),
                style: theme.textTheme.bodySmall?.copyWith(color: nyx.muted),
              );
            }
            final totalPages =
                (selectedMembers.length + _presentCastPageSize - 1) ~/
                _presentCastPageSize;
            final page = _presentCastPage.clamp(0, totalPages - 1);
            final start = page * _presentCastPageSize;
            final pageMembers = selectedMembers.sublist(
              start,
              (start + _presentCastPageSize).clamp(0, selectedMembers.length),
            );
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    for (final member in pageMembers)
                      InputChip(
                        avatar: member.hasReferenceImage
                            ? const Icon(Icons.verified_user_outlined, size: 15)
                            : const Icon(
                                Icons.person_outline_rounded,
                                size: 15,
                              ),
                        label: Text(
                          member.hasReferenceImage
                              ? s.text(
                                  '${member.name} · 已锁图',
                                  '${member.name} · Locked',
                                )
                              : member.name,
                        ),
                        onDeleted: () => setState(() {
                          _selectedCastIds.remove(member.id);
                        }),
                      ),
                  ],
                ),
                if (totalPages > 1) ...[
                  const SizedBox(height: 8),
                  _PagerBar(
                    page: page,
                    totalPages: totalPages,
                    onChanged: (p) => setState(() => _presentCastPage = p),
                  ),
                ],
              ],
            );
          }(),
        ],
        const SizedBox(height: 14),
        Text(
          s.text('画面比例', 'Aspect ratio'),
          style: theme.textTheme.labelMedium?.copyWith(color: nyx.muted),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final r in ImageAspectRatio.values)
              ChoiceChip(
                label: Text(r.id),
                selected: _aspectRatio == r,
                showCheckmark: false,
                visualDensity: VisualDensity.compact,
                onSelected: (selected) {
                  if (!selected || _aspectRatio == r) return;
                  setState(() => _aspectRatio = r);
                  widget.scheduler.updateSessionStyle(
                    sessionId: widget.sessionId,
                    defaultAspectRatioId: r.id,
                  );
                },
              ),
          ],
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _stylePrompt,
          decoration: InputDecoration(
            labelText: s.text('固定画风', 'Fixed style'),
            hintText: s.text(
              '例如：anime illustration, clean lineart, soft lighting, high detail',
              'e.g. anime illustration, clean lineart, soft lighting, high detail',
            ),
          ),
        ),
        const SizedBox(height: 18),
        FilledButton.icon(
          onPressed: _submitGenerate,
          icon: const Icon(Icons.brush_rounded, size: 18),
          label: Text(s.text('开始生成', 'Generate')),
        ),
      ],
    );
  }

  Widget _buildCastTab(BuildContext context, SessionVisualState state) {
    final theme = Theme.of(context);
    final nyx = context.nyx;
    final s = NyxStrings.of(context);
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 24),
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            FilledButton.tonalIcon(
              onPressed: _extractingCast ? null : _aiExtractCast,
              icon: _extractingCast
                  ? const SizedBox(
                      width: 15,
                      height: 15,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.auto_fix_high_rounded, size: 17),
              label: Text(
                _extractingCast
                    ? s.text('提炼中…', 'Extracting…')
                    : s.text('提炼角色', 'Extract cast'),
              ),
            ),
            FilledButton.tonalIcon(
              onPressed: () => _editMember(),
              icon: const Icon(Icons.person_add_outlined, size: 17),
              label: Text(s.text('添加角色', 'Add character')),
            ),
          ],
        ),
        const SizedBox(height: 10),
        if (state.members.isNotEmpty) ...[
          TextField(
            onChanged: (v) => setState(() {
              _castSearchQuery = v;
              _castTabPage = 0;
            }),
            decoration: InputDecoration(
              prefixIcon: const Icon(Icons.search_rounded, size: 19),
              hintText: s.text('搜索角色名称或别名', 'Search character name or alias'),
              isDense: true,
            ),
          ),
          const SizedBox(height: 12),
        ],
        if (state.members.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 28),
            child: Text(
              s.text('暂无角色档案', 'No character profiles yet'),
              style: theme.textTheme.bodySmall?.copyWith(color: nyx.muted),
            ),
          )
        else ...() {
          final q = _castSearchQuery.trim().toLowerCase();
          final filtered = q.isEmpty
              ? state.members
              : [
                  for (final m in state.members)
                    if (m.name.toLowerCase().contains(q) ||
                        m.aliases.any((a) => a.toLowerCase().contains(q)) ||
                        m.appearancePrompt.toLowerCase().contains(q))
                      m,
                ];
          if (filtered.isEmpty) {
            return [
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 24),
                child: Text(
                  s.text('没有匹配的角色', 'No matching characters'),
                  style: theme.textTheme.bodySmall?.copyWith(color: nyx.muted),
                ),
              ),
            ];
          }
          final totalPages =
              (filtered.length + _castTabPageSize - 1) ~/ _castTabPageSize;
          final page = _castTabPage.clamp(0, totalPages - 1);
          final start = page * _castTabPageSize;
          final pageMembers = filtered.sublist(
            start,
            (start + _castTabPageSize).clamp(0, filtered.length),
          );
          return [
            for (final member in pageMembers) ...[
              _CastMemberCard(
                member: member,
                previewBytes: member.referenceImagePaths.isEmpty
                    ? null
                    : widget.scheduler.cachedImageBytes(
                        member.referenceImagePaths.first,
                      ),
                onEdit: () => _editMember(member),
                onGeneratePortrait: () => _openPortraitActionSheet(member),
                onUseAsPersona: widget.onUseCastAsSessionPersona == null
                    ? null
                    : () async {
                        final ok = await widget.onUseCastAsSessionPersona!(
                          member,
                        );
                        if (!context.mounted) return;
                        showNyxNotice(
                          context,
                          ok
                              ? s.text(
                                  '已将「${member.name}」设为当前会话人设',
                                  'Set "${member.name}" as current session persona',
                                )
                              : s.text(
                                  '设置会话人设失败，请稍后重试',
                                  'Failed to set session persona. Try again.',
                                ),
                          isError: !ok,
                        );
                      },
                onDelete: () => widget.scheduler.removeCastMember(
                  widget.sessionId,
                  member.id,
                ),
              ),
              const SizedBox(height: 10),
            ],
            if (totalPages > 1)
              _PagerBar(
                page: page,
                totalPages: totalPages,
                onChanged: (p) => setState(() => _castTabPage = p),
              ),
          ];
        }(),
      ],
    );
  }

  Widget _buildGalleryTab(BuildContext context, SessionVisualState state) {
    final theme = Theme.of(context);
    final nyx = context.nyx;
    final s = NyxStrings.of(context);
    final tasks = widget.scheduler
        .tasksForSession(widget.sessionId)
        .where((t) => t.status != ImageGenerationTaskStatus.completed)
        .toList();
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 24),
      children: [
        if (state.stageBackgroundPath != null || state.stageSpritePath != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: OutlinedButton.icon(
              onPressed: () => widget.scheduler.setStageOverride(
                sessionId: widget.sessionId,
                clearBackground: true,
                clearSprite: true,
              ),
              icon: const Icon(Icons.restore_rounded, size: 17),
              label: Text(
                s.text('恢复默认视觉小说舞台', 'Reset visual novel stage'),
              ),
            ),
          ),
        for (final task in tasks) ...[
          _TaskStatusCard(
            task: task,
            onDismiss: () => widget.scheduler.dismissTask(task.id),
          ),
          const SizedBox(height: 10),
        ],
        if (state.gallery.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Row(
              children: [
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: nyx.surfaceAlt,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: nyx.border.withValues(alpha: 0.7),
                      width: 0.8,
                    ),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(2),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _GalleryToolbarButton(
                          icon: Icons.grid_view_rounded,
                          selected: _galleryGridMode,
                          tooltip: s.text('网格', 'Grid'),
                          onTap: () => setState(() => _galleryGridMode = true),
                        ),
                        _GalleryToolbarButton(
                          icon: Icons.view_agenda_outlined,
                          selected: !_galleryGridMode,
                          tooltip: s.text('列表', 'List'),
                          onTap: () => setState(() => _galleryGridMode = false),
                        ),
                      ],
                    ),
                  ),
                ),
                const Spacer(),
                if (_galleryGridMode)
                  DecoratedBox(
                    decoration: BoxDecoration(
                      color: nyx.surfaceAlt,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: nyx.border.withValues(alpha: 0.7),
                        width: 0.8,
                      ),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 4,
                        vertical: 2,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          _GalleryToolbarButton(
                            icon: Icons.remove_rounded,
                            tooltip: s.text('缩小', 'Zoom out'),
                            onTap: _galleryGridColumns < 6
                                ? () => setState(() => _galleryGridColumns++)
                                : null,
                          ),
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 6),
                            child: Text(
                              '$_galleryGridColumns',
                              style: theme.textTheme.labelMedium?.copyWith(
                                color: nyx.text,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          _GalleryToolbarButton(
                            icon: Icons.add_rounded,
                            tooltip: s.text('放大', 'Zoom in'),
                            onTap: _galleryGridColumns > 1
                                ? () => setState(() => _galleryGridColumns--)
                                : null,
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
        if (state.gallery.isEmpty && tasks.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 32),
            child: Center(
              child: Text(
                s.text('本会话还没有生成图片', 'No images generated in this session'),
                style: theme.textTheme.bodySmall?.copyWith(color: nyx.muted),
              ),
            ),
          )
        else if (_galleryGridMode && state.gallery.isNotEmpty) ...() {
          final totalPages =
              (state.gallery.length + _galleryPageSize - 1) ~/ _galleryPageSize;
          final page = _galleryPage.clamp(0, totalPages - 1);
          final start = page * _galleryPageSize;
          final pageItems = state.gallery.sublist(
            start,
            (start + _galleryPageSize).clamp(0, state.gallery.length),
          );
          return [
            GridView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: _galleryGridColumns,
                crossAxisSpacing: _galleryGridColumns >= 4 ? 6 : 10,
                mainAxisSpacing: _galleryGridColumns >= 4 ? 6 : 10,
                childAspectRatio: _galleryGridColumns == 1 ? 1.05 : 0.76,
              ),
              itemCount: pageItems.length,
              itemBuilder: (context, index) {
                final item = pageItems[index];
                final bytes = widget.scheduler.cachedImageBytes(item.imagePath);
                return _GalleryGridTile(
                  item: item,
                  bytes: bytes,
                  compact: _galleryGridColumns >= 4,
                  isStageBg: state.stageBackgroundPath == item.imagePath,
                  isStageSprite: state.stageSpritePath == item.imagePath,
                  onTap: () => _openGalleryItemSheet(context, state, item),
                );
              },
            ),
            if (totalPages > 1) ...[
              const SizedBox(height: 12),
              _PagerBar(
                page: page,
                totalPages: totalPages,
                onChanged: (p) => setState(() => _galleryPage = p),
              ),
            ],
          ];
        }()
        else if (state.gallery.isNotEmpty) ...() {
          final totalPages =
              (state.gallery.length + _galleryPageSize - 1) ~/ _galleryPageSize;
          final page = _galleryPage.clamp(0, totalPages - 1);
          final start = page * _galleryPageSize;
          final pageItems = state.gallery.sublist(
            start,
            (start + _galleryPageSize).clamp(0, state.gallery.length),
          );
          return [
            for (final item in pageItems) ...[
              _GalleryImageCard(
                item: item,
                bytes: widget.scheduler.cachedImageBytes(item.imagePath),
                members: state.members,
                isStageBg: state.stageBackgroundPath == item.imagePath,
                isStageSprite: state.stageSpritePath == item.imagePath,
                onSetStageBg: () => widget.scheduler.setStageOverride(
                  sessionId: widget.sessionId,
                  backgroundPath: item.imagePath,
                ),
                onSetStageSprite: () => widget.scheduler.setStageOverride(
                  sessionId: widget.sessionId,
                  spritePath: item.imagePath,
                ),
                onBindToMember: (memberId) async {
                  await widget.scheduler.bindImagePathToMember(
                    sessionId: widget.sessionId,
                    memberId: memberId,
                    imagePath: item.imagePath,
                  );
                  if (!context.mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(
                        NyxStrings.tr(
                          context,
                          '已锁定为该角色的固定形象参考图',
                          "Locked as this character's reference image",
                        ),
                      ),
                    ),
                  );
                },
                onBindAsNewMember: () async {
                  final draft = await showDialog<_CastMemberDraft>(
                    context: context,
                    builder: (context) => const _CastMemberDialog(),
                  );
                  if (draft == null) return;
                  await widget.scheduler.upsertCastMember(
                    sessionId: widget.sessionId,
                    name: draft.name,
                    aliases: draft.aliases,
                    role: draft.role,
                    appearancePrompt: draft.appearancePrompt,
                    referenceImagePaths: [item.imagePath],
                  );
                  if (!context.mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(
                        NyxStrings.tr(
                          context,
                          '已新建角色「${draft.name}」并绑定此定妆照',
                          'Created character "${draft.name}" and bound this portrait',
                        ),
                      ),
                    ),
                  );
                },
                onDelete: () => widget.scheduler.deleteGeneratedImage(
                  widget.sessionId,
                  item.id,
                ),
              ),
              const SizedBox(height: 12),
            ],
            if (totalPages > 1)
              _PagerBar(
                page: page,
                totalPages: totalPages,
                onChanged: (p) => setState(() => _galleryPage = p),
              ),
          ];
        }(),
      ],
    );
  }

  Future<void> _openPresentCastPicker(SessionVisualState state) async {
    String query = '';
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (sheetContext) => StatefulBuilder(
        builder: (context, setSheetState) {
          final q = query.trim().toLowerCase();
          final filtered = q.isEmpty
              ? state.members
              : [
                  for (final m in state.members)
                    if (m.name.toLowerCase().contains(q) ||
                        m.aliases.any((a) => a.toLowerCase().contains(q)))
                      m,
                ];
          return SizedBox(
            height: MediaQuery.sizeOf(context).height * 0.62,
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                  child: TextField(
                    onChanged: (v) => setSheetState(() => query = v),
                    decoration: InputDecoration(
                      prefixIcon: const Icon(Icons.search_rounded, size: 19),
                      hintText: NyxStrings.tr(
                        context,
                        '搜索角色',
                        'Search characters',
                      ),
                      isDense: true,
                    ),
                  ),
                ),
                Expanded(
                  child: ListView.builder(
                    itemCount: filtered.length,
                    itemBuilder: (context, index) {
                      final m = filtered[index];
                      final selected = _selectedCastIds.contains(m.id);
                      return CheckboxListTile(
                        dense: true,
                        value: selected,
                        title: Text(
                          m.hasReferenceImage
                              ? NyxStrings.tr(
                                  context,
                                  '${m.name} · 已锁图',
                                  '${m.name} · Locked',
                                )
                              : m.name,
                        ),
                        subtitle: m.appearancePrompt.isEmpty
                            ? null
                            : Text(
                                m.appearancePrompt,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                        onChanged: (checked) {
                          setState(() {
                            if (checked == true) {
                              _selectedCastIds.add(m.id);
                            } else {
                              _selectedCastIds.remove(m.id);
                            }
                          });
                          setSheetState(() {});
                        },
                      );
                    },
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Future<void> _openPortraitActionSheet(VisualCastMember member) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (sheetContext) => _PortraitActionSheet(
        scheduler: widget.scheduler,
        sessionId: widget.sessionId,
        member: member,
        onPickReferenceImage: _pickReferenceImage,
        onStartGenerate: (latest, promptText) {
          _submitGenerate(
            isPortraitSheet: true,
            bindToMemberId: latest.id,
            overridePrompt: promptText.isEmpty ? latest.name : promptText,
            overrideCastIds: [latest.id],
          );
        },
      ),
    );
  }

  Future<void> _openGalleryItemSheet(
    BuildContext context,
    SessionVisualState state,
    SessionGeneratedImage item,
  ) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (sheetContext) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
        child: SingleChildScrollView(
          child: _GalleryImageCard(
            item: item,
            bytes: widget.scheduler.cachedImageBytes(item.imagePath),
            members: state.members,
            isStageBg: state.stageBackgroundPath == item.imagePath,
            isStageSprite: state.stageSpritePath == item.imagePath,
            onSetStageBg: () {
              widget.scheduler.setStageOverride(
                sessionId: widget.sessionId,
                backgroundPath: item.imagePath,
              );
              Navigator.pop(sheetContext);
            },
            onSetStageSprite: () {
              widget.scheduler.setStageOverride(
                sessionId: widget.sessionId,
                spritePath: item.imagePath,
              );
              Navigator.pop(sheetContext);
            },
            onBindToMember: (memberId) async {
              await widget.scheduler.bindImagePathToMember(
                sessionId: widget.sessionId,
                memberId: memberId,
                imagePath: item.imagePath,
              );
              if (!sheetContext.mounted) return;
              Navigator.pop(sheetContext);
              if (!context.mounted) return;
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text(
                    NyxStrings.tr(
                      context,
                      '已锁定为该角色的固定形象参考图',
                      "Locked as this character's reference image",
                    ),
                  ),
                ),
              );
            },
            onBindAsNewMember: () async {
              final draft = await showDialog<_CastMemberDraft>(
                context: sheetContext,
                builder: (context) => const _CastMemberDialog(),
              );
              if (draft == null) return;
              await widget.scheduler.upsertCastMember(
                sessionId: widget.sessionId,
                name: draft.name,
                aliases: draft.aliases,
                role: draft.role,
                appearancePrompt: draft.appearancePrompt,
                referenceImagePaths: [item.imagePath],
              );
              if (!sheetContext.mounted) return;
              Navigator.pop(sheetContext);
              if (!context.mounted) return;
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text(
                    NyxStrings.tr(
                      context,
                      '已新建角色「${draft.name}」并绑定此定妆照',
                      'Created character "${draft.name}" and bound this portrait',
                    ),
                  ),
                ),
              );
            },
            onDelete: () {
              widget.scheduler.deleteGeneratedImage(widget.sessionId, item.id);
              Navigator.pop(sheetContext);
            },
          ),
        ),
      ),
    );
  }
}

class _PortraitActionSheet extends StatefulWidget {
  const _PortraitActionSheet({
    required this.scheduler,
    required this.sessionId,
    required this.member,
    required this.onPickReferenceImage,
    required this.onStartGenerate,
  });

  final ImageGenerationScheduler scheduler;
  final String sessionId;
  final VisualCastMember member;
  final Future<void> Function(VisualCastMember member) onPickReferenceImage;
  final void Function(VisualCastMember member, String promptText)
  onStartGenerate;

  @override
  State<_PortraitActionSheet> createState() => _PortraitActionSheetState();
}

class _PortraitActionSheetState extends State<_PortraitActionSheet> {
  late final TextEditingController _promptController;

  @override
  void initState() {
    super.initState();
    final m = widget.member;
    _promptController = TextEditingController(
      text: m.appearancePrompt.trim().isNotEmpty
          ? '${m.name}，${m.appearancePrompt.trim()}'
          : '角色 ${m.name} 的全身立绘定妆照',
    );
  }

  @override
  void dispose() {
    _promptController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final nyx = context.nyx;
    final s = NyxStrings.of(context);
    final bottom = MediaQuery.viewInsetsOf(context).bottom;
    return ListenableBuilder(
      listenable: widget.scheduler,
      builder: (context, _) {
        final latest =
            widget.scheduler
                .stateOf(widget.sessionId)
                .memberById(widget.member.id) ??
            widget.member;
        final refBytes = latest.referenceImagePaths.isEmpty
            ? null
            : widget.scheduler.cachedImageBytes(
                latest.referenceImagePaths.first,
              );
        return Padding(
          padding: EdgeInsets.fromLTRB(20, 4, 20, bottom + 20),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(latest.name, style: theme.textTheme.titleMedium),
                const SizedBox(height: 12),
                Row(
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: Container(
                        width: 76,
                        height: 96,
                        color: nyx.surfaceAlt,
                        child: refBytes != null
                            ? Image.memory(
                                refBytes,
                                fit: BoxFit.cover,
                                alignment: Alignment.topCenter,
                                cacheWidth: 220,
                                gaplessPlayback: true,
                              )
                            : Icon(
                                Icons.person_outline_rounded,
                                color: nyx.muted,
                                size: 28,
                              ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          FilledButton.tonalIcon(
                            onPressed: () =>
                                widget.onPickReferenceImage(latest),
                            icon: const Icon(
                              Icons.photo_library_outlined,
                              size: 16,
                            ),
                            label: Text(
                              latest.hasReferenceImage
                                  ? s.text('更换参考图', 'Replace reference')
                                  : s.text('上传参考图', 'Upload reference'),
                            ),
                          ),
                          if (latest.hasReferenceImage) ...[
                            const SizedBox(height: 6),
                            TextButton.icon(
                              onPressed: () => widget.scheduler
                                  .clearMemberReferenceImages(
                                    sessionId: widget.sessionId,
                                    memberId: latest.id,
                                  ),
                              icon: const Icon(
                                Icons.delete_outline_rounded,
                                size: 16,
                              ),
                              label: Text(s.text('清除参考图', 'Clear reference')),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _promptController,
                  minLines: 2,
                  maxLines: 5,
                  decoration: InputDecoration(
                    labelText: s.text('形象描述', 'Appearance description'),
                    alignLabelWithHint: true,
                  ),
                ),
                const SizedBox(height: 14),
                FilledButton.icon(
                  onPressed: () {
                    final text = _promptController.text.trim();
                    Navigator.pop(context);
                    widget.onStartGenerate(latest, text);
                  },
                  icon: const Icon(Icons.auto_awesome_outlined, size: 16),
                  label: Text(s.text('开始生成', 'Generate')),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _PagerBar extends StatelessWidget {
  const _PagerBar({
    required this.page,
    required this.totalPages,
    required this.onChanged,
  });

  final int page;
  final int totalPages;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final nyx = context.nyx;
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        _GalleryToolbarButton(
          icon: Icons.chevron_left_rounded,
          tooltip: NyxStrings.tr(context, '上一页', 'Previous page'),
          onTap: page > 0 ? () => onChanged(page - 1) : null,
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10),
          child: Text(
            '${page + 1} / $totalPages',
            style: theme.textTheme.labelMedium?.copyWith(color: nyx.muted),
          ),
        ),
        _GalleryToolbarButton(
          icon: Icons.chevron_right_rounded,
          tooltip: NyxStrings.tr(context, '下一页', 'Next page'),
          onTap: page < totalPages - 1 ? () => onChanged(page + 1) : null,
        ),
      ],
    );
  }
}

class _GalleryToolbarButton extends StatelessWidget {
  const _GalleryToolbarButton({
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.selected = false,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onTap;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final nyx = context.nyx;
    final enabled = onTap != null;
    return Tooltip(
      message: tooltip,
      child: Material(
        color: selected ? nyx.surface : Colors.transparent,
        borderRadius: BorderRadius.circular(8),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: SizedBox(
            width: 30,
            height: 28,
            child: Icon(
              icon,
              size: 16,
              color: !enabled
                  ? nyx.muted.withValues(alpha: 0.35)
                  : (selected ? nyx.accent : nyx.text),
            ),
          ),
        ),
      ),
    );
  }
}

class _GalleryGridTile extends StatelessWidget {
  const _GalleryGridTile({
    required this.item,
    required this.bytes,
    required this.isStageBg,
    required this.isStageSprite,
    required this.onTap,
    this.compact = false,
  });

  final SessionGeneratedImage item;
  final Uint8List? bytes;
  final bool isStageBg;
  final bool isStageSprite;
  final VoidCallback onTap;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final nyx = context.nyx;
    return Material(
      color: nyx.surfaceAlt,
      borderRadius: BorderRadius.circular(compact ? 8 : 14),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (bytes != null)
              Image.memory(
                bytes!,
                fit: BoxFit.cover,
                alignment: Alignment.topCenter,
                cacheWidth: compact ? 240 : 420,
                gaplessPlayback: true,
              )
            else
              const Center(child: CircularProgressIndicator(strokeWidth: 2)),
            if (isStageBg || isStageSprite)
              Positioned(
                top: compact ? 4 : 6,
                right: compact ? 4 : 6,
                child: Container(
                  padding: EdgeInsets.symmetric(
                    horizontal: compact ? 4 : 6,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: nyx.accent,
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    isStageSprite
                        ? NyxStrings.tr(context, '立绘', 'Sprite')
                        : NyxStrings.tr(context, '背景', 'BG'),
                    style: theme.textTheme.labelSmall?.copyWith(
                      fontSize: compact ? 10 : null,
                      color: theme.colorScheme.onPrimary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            if (!compact)
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: Container(
                  padding: const EdgeInsets.fromLTRB(8, 14, 8, 6),
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Colors.transparent,
                        Colors.black.withValues(alpha: 0.65),
                      ],
                    ),
                  ),
                  child: Text(
                    item.castMemberNames.isNotEmpty
                        ? item.castMemberNames.join(' · ')
                        : item.prompt,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: Colors.white,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _CastMemberCard extends StatelessWidget {
  const _CastMemberCard({
    required this.member,
    required this.previewBytes,
    required this.onEdit,
    required this.onGeneratePortrait,
    this.onUseAsPersona,
    required this.onDelete,
  });

  final VisualCastMember member;
  final Uint8List? previewBytes;
  final VoidCallback onEdit;
  final VoidCallback onGeneratePortrait;
  final VoidCallback? onUseAsPersona;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final nyx = context.nyx;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: nyx.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: nyx.border.withValues(alpha: 0.7)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: SizedBox(
                    width: 60,
                    height: 76,
                    child: previewBytes != null
                        ? Image.memory(
                            previewBytes!,
                            fit: BoxFit.cover,
                            alignment: Alignment.topCenter,
                            cacheWidth: 180,
                            gaplessPlayback: true,
                          )
                        : ColoredBox(
                            color: nyx.surfaceAlt,
                            child: Icon(
                              Icons.person_outline_rounded,
                              color: nyx.muted,
                            ),
                          ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              member.name,
                              style: theme.textTheme.titleSmall,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          const SizedBox(width: 6),
                          Text(
                            member.role.label,
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: nyx.accent,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        member.appearancePrompt.isEmpty
                            ? NyxStrings.tr(
                                context,
                                '尚未填写固定外貌特征',
                                'No appearance traits yet',
                              )
                            : member.appearancePrompt,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: nyx.muted,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: NyxStrings.tr(context, '编辑', 'Edit'),
                  onPressed: onEdit,
                  icon: const Icon(Icons.edit_outlined, size: 18),
                ),
                IconButton(
                  tooltip: NyxStrings.of(context).delete,
                  onPressed: onDelete,
                  icon: const Icon(Icons.delete_outline_rounded, size: 18),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: FilledButton.tonalIcon(
                    onPressed: onGeneratePortrait,
                    icon: const Icon(Icons.auto_awesome_outlined, size: 16),
                    label: Text(
                      NyxStrings.tr(context, '生成形象', 'Generate portrait'),
                    ),
                  ),
                ),
                if (onUseAsPersona != null) ...[
                  const SizedBox(width: 8),
                  Expanded(
                    child: FilledButton.tonalIcon(
                      onPressed: onUseAsPersona,
                      icon: const Icon(
                        Icons.person_add_alt_1_outlined,
                        size: 16,
                      ),
                      label: Text(
                        NyxStrings.tr(context, '设为人设', 'Use as persona'),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _TaskStatusCard extends StatelessWidget {
  const _TaskStatusCard({required this.task, required this.onDismiss});
  final ImageGenerationTask task;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final nyx = context.nyx;
    final failed = task.status == ImageGenerationTaskStatus.failed;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: failed
            ? theme.colorScheme.errorContainer.withValues(alpha: 0.4)
            : nyx.surfaceAlt,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          children: [
            if (failed)
              Icon(Icons.error_outline_rounded, color: theme.colorScheme.error)
            else
              const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    failed
                        ? (task.errorMessage ??
                              NyxStrings.tr(context, '生成失败', 'Generation failed'))
                        : (task.status == ImageGenerationTaskStatus.queued
                              ? NyxStrings.tr(
                                  context,
                                  '排队等待生图…',
                                  'Queued for generation…',
                                )
                              : NyxStrings.tr(
                                  context,
                                  '正在后台并行生图…',
                                  'Generating in background…',
                                )),
                    style: theme.textTheme.bodySmall,
                  ),
                  Text(
                    task.prompt,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: nyx.muted,
                    ),
                  ),
                ],
              ),
            ),
            if (failed)
              IconButton(
                onPressed: onDismiss,
                icon: const Icon(Icons.close_rounded, size: 18),
              ),
          ],
        ),
      ),
    );
  }
}

class _GalleryImageCard extends StatelessWidget {
  const _GalleryImageCard({
    required this.item,
    required this.bytes,
    required this.members,
    required this.isStageBg,
    required this.isStageSprite,
    required this.onSetStageBg,
    required this.onSetStageSprite,
    required this.onBindToMember,
    required this.onBindAsNewMember,
    required this.onDelete,
  });

  final SessionGeneratedImage item;
  final Uint8List? bytes;
  final List<VisualCastMember> members;
  final bool isStageBg;
  final bool isStageSprite;
  final VoidCallback onSetStageBg;
  final VoidCallback onSetStageSprite;
  final ValueChanged<String> onBindToMember;
  final VoidCallback onBindAsNewMember;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final nyx = context.nyx;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: nyx.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: nyx.border.withValues(alpha: 0.7)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ClipRRect(
            borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
            child: SizedBox(
              height: 240,
              child: bytes != null
                  ? Image.memory(
                      bytes!,
                      fit: BoxFit.cover,
                      alignment: Alignment.topCenter,
                      cacheWidth: 720,
                      gaplessPlayback: true,
                    )
                  : ColoredBox(
                      color: nyx.surfaceAlt,
                      child: const Center(
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  item.prompt,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall,
                ),
                if (item.castMemberNames.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    NyxStrings.tr(
                      context,
                      '入画角色：${item.castMemberNames.join('、')}',
                      'Cast: ${item.castMemberNames.join(', ')}',
                    ),
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: nyx.muted,
                    ),
                  ),
                ],
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    ActionChip(
                      label: Text(
                        isStageSprite
                            ? NyxStrings.tr(context, '当前立绘', 'Current sprite')
                            : NyxStrings.tr(context, '设为立绘', 'Set as sprite'),
                      ),
                      visualDensity: VisualDensity.compact,
                      onPressed: onSetStageSprite,
                    ),
                    ActionChip(
                      label: Text(
                        isStageBg
                            ? NyxStrings.tr(context, '当前背景', 'Current BG')
                            : NyxStrings.tr(context, '设为背景', 'Set as BG'),
                      ),
                      visualDensity: VisualDensity.compact,
                      onPressed: onSetStageBg,
                    ),
                    PopupMenuButton<String>(
                      tooltip: NyxStrings.tr(
                        context,
                        '锁定为角色固定形象',
                        'Lock as character reference',
                      ),
                      onSelected: (value) {
                        if (value == '__new__') {
                          onBindAsNewMember();
                        } else {
                          onBindToMember(value);
                        }
                      },
                      itemBuilder: (context) => [
                        for (final m in members)
                          PopupMenuItem(
                            value: m.id,
                            child: Text(
                              NyxStrings.tr(
                                context,
                                '锁为「${m.name}」的参考图',
                                'Lock as "${m.name}" reference',
                              ),
                            ),
                          ),
                        PopupMenuItem(
                          value: '__new__',
                          child: Text(
                            NyxStrings.tr(
                              context,
                              '新建角色并绑定此定妆照…',
                              'Create character & bind portrait…',
                            ),
                          ),
                        ),
                      ],
                      child: Chip(
                        label: Text(
                          NyxStrings.tr(context, '锁为角色形象', 'Lock to cast'),
                        ),
                        visualDensity: VisualDensity.compact,
                      ),
                    ),
                    IconButton(
                      tooltip: NyxStrings.tr(context, '删除图片', 'Delete image'),
                      visualDensity: VisualDensity.compact,
                      onPressed: onDelete,
                      icon: const Icon(Icons.delete_outline_rounded, size: 18),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

final class _CastMemberDraft {
  const _CastMemberDraft({
    required this.name,
    required this.aliases,
    required this.role,
    required this.appearancePrompt,
  });
  final String name;
  final List<String> aliases;
  final VisualCastRole role;
  final String appearancePrompt;
}

class _CastMemberDialog extends StatefulWidget {
  const _CastMemberDialog({this.existing});
  final VisualCastMember? existing;

  @override
  State<_CastMemberDialog> createState() => _CastMemberDialogState();
}

class _CastMemberDialogState extends State<_CastMemberDialog> {
  late final TextEditingController _name;
  late final TextEditingController _aliases;
  late final TextEditingController _appearance;
  late VisualCastRole _role;

  @override
  void initState() {
    super.initState();
    _name = TextEditingController(text: widget.existing?.name ?? '');
    _aliases = TextEditingController(
      text: widget.existing?.aliases.join('、') ?? '',
    );
    _appearance = TextEditingController(
      text: widget.existing?.appearancePrompt ?? '',
    );
    _role = widget.existing?.role ?? VisualCastRole.npc;
  }

  @override
  void dispose() {
    _name.dispose();
    _aliases.dispose();
    _appearance.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = NyxStrings.of(context);
    return AlertDialog(
      title: Text(
        widget.existing == null
            ? s.text('添加角色形象', 'Add Character Profile')
            : s.text('编辑角色形象', 'Edit Character Profile'),
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _name,
              decoration: InputDecoration(
                labelText: s.text('角色名称', 'Character name'),
              ),
            ),
            const SizedBox(height: 10),
            DropdownButtonFormField<VisualCastRole>(
              initialValue: _role,
              decoration: InputDecoration(labelText: s.text('身份', 'Role')),
              items: [
                for (final r in VisualCastRole.values)
                  DropdownMenuItem(value: r, child: Text(r.label)),
              ],
              onChanged: (v) {
                if (v != null) setState(() => _role = v);
              },
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _aliases,
              decoration: InputDecoration(
                labelText: s.text('别名', 'Aliases'),
                hintText: s.text('例如：阿璃、搭档', 'e.g. Ali, Partner'),
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _appearance,
              minLines: 2,
              maxLines: 4,
              decoration: InputDecoration(
                labelText: s.text('固定外貌特征', 'Fixed appearance'),
                hintText: s.text(
                  '发色发型、瞳色、衣着、配饰、气质',
                  'Hair, eyes, outfit, accessories, vibe',
                ),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(s.cancel),
        ),
        FilledButton(
          onPressed: () {
            final name = _name.text.trim();
            if (name.isEmpty) return;
            final aliases = _aliases.text
                .split(RegExp(r'[、,，\s]+'))
                .map((s) => s.trim())
                .where((s) => s.isNotEmpty)
                .toList();
            Navigator.pop(
              context,
              _CastMemberDraft(
                name: name,
                aliases: aliases,
                role: _role,
                appearancePrompt: _appearance.text.trim(),
              ),
            );
          },
          child: Text(s.save),
        ),
      ],
    );
  }
}
