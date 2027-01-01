// 会话级角色形象与生图工作室面板：支持零配置文生图、AI 提炼出场角色与画面词、绑定参考图/定妆照、并行排队与画廊管理。
import 'dart:async';
import 'dart:typed_data';

import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/core/widgets/nyx_action_sheet.dart';
import 'package:nyx/core/widgets/nyx_notice.dart';
import 'package:nyx/core/widgets/nyx_select_field.dart';

import '../../domain/models/image_generation_protocol.dart';
import '../../domain/models/session_visual_cast.dart';
import '../../domain/services/image_generation_scheduler.dart';

part 'session_visual_studio_widgets.dart';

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
    builder: (context) => Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SizedBox(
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
  VisualAssetKind _assetKind = VisualAssetKind.finalImage;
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
      showNyxNotice(
        context,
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
      showNyxNotice(
        context,
        NyxStrings.tr(
          context,
          '请先输入或提炼画面描述',
          'Enter or extract a scene description first',
        ),
        isError: true,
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
      assetKind: isPortraitSheet ? VisualAssetKind.identity : _assetKind,
      autoAdopt: false,
      bindToMemberId: bindToMemberId,
    );
    if (!mounted) return;
    _tabs.animateTo(2);
  }

  Future<bool> _confirmVisualDelete({
    required BuildContext dialogContext,
    required String title,
    required String content,
  }) async {
    final s = NyxStrings.of(dialogContext);
    final confirmed = await showDialog<bool>(
      context: dialogContext,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Text(content),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(s.cancel),
          ),
          TextButton(
            style: TextButton.styleFrom(
              foregroundColor: Theme.of(context).colorScheme.error,
            ),
            onPressed: () => Navigator.pop(context, true),
            child: Text(s.delete),
          ),
        ],
      ),
    );
    return confirmed == true;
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
    final canExtractScene =
        widget.scheduler.extractor != null &&
        (widget.initialSceneText?.trim().isNotEmpty == true ||
            _prompt.text.trim().isNotEmpty);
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
            if (canExtractScene)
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
                canExtractScene
                    ? s.text(
                        '未锁定出场角色，可点击“提炼剧情”自动匹配或手动“选择角色”。',
                        'No cast selected. Tap "Extract scene" to auto-match or "Select cast" manually.',
                      )
                    : s.text(
                        '未锁定出场角色，可先输入画面描述或手动“选择角色”。',
                        'No cast selected. Enter a scene prompt or tap "Select cast" manually.',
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
        Text(
          s.text('资产类型', 'Asset kind'),
          style: theme.textTheme.labelMedium?.copyWith(color: nyx.muted),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final kind in VisualAssetKind.values)
              ChoiceChip(
                label: Text(kind.label),
                selected: _assetKind == kind,
                showCheckmark: false,
                visualDensity: VisualDensity.compact,
                onSelected: (selected) {
                  if (!selected || _assetKind == kind) return;
                  setState(() => _assetKind = kind);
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
                onDelete: () async {
                  final ok = await _confirmVisualDelete(
                    dialogContext: context,
                    title: s.text('删除角色档案？', 'Delete character profile?'),
                    content: s.text(
                      '将移除「${member.name}」的视觉外貌档案，不影响聊天记录。',
                      'Removes the visual profile for "${member.name}". Chat history is unaffected.',
                    ),
                  );
                  if (!ok || !mounted) return;
                  await widget.scheduler.removeCastMember(
                    widget.sessionId,
                    member.id,
                  );
                },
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
    final readyCandidates = state.readyCandidates;
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 24),
      children: [
        if (readyCandidates.isNotEmpty) ...[
          Text(
            s.text(
              '待采用候选（${readyCandidates.length}）',
              'Pending candidates (${readyCandidates.length})',
            ),
            style: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 8),
          for (final candidate in readyCandidates) ...[
            _CandidateReviewCard(
              candidate: candidate,
              scheduler: widget.scheduler,
              onAdopt: () => widget.scheduler.adoptCandidate(
                widget.sessionId,
                candidate.id,
              ),
              onDiscard: () => widget.scheduler.discardCandidate(
                widget.sessionId,
                candidate.id,
              ),
            ),
            const SizedBox(height: 10),
          ],
        ],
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
                final loadFailed =
                    bytes == null &&
                    widget.scheduler.isImageLoadFailed(item.imagePath);
                return _GalleryGridTile(
                  item: item,
                  bytes: bytes,
                  loadFailed: loadFailed,
                  compact: _galleryGridColumns >= 4,
                  isStageBg: state.stageBackgroundPath == item.imagePath,
                  isStageSprite: state.stageSpritePath == item.imagePath,
                  onTap: loadFailed
                      ? () => widget.scheduler.retryLoadImageBytes(
                          item.imagePath,
                        )
                      : () => _openGalleryItemSheet(context, state, item),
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
                loadFailed: widget.scheduler.isImageLoadFailed(item.imagePath),
                onRetryLoad: () =>
                    widget.scheduler.retryLoadImageBytes(item.imagePath),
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
                  showNyxNotice(
                    context,
                    NyxStrings.tr(
                      context,
                      '已锁定为该角色的固定形象参考图',
                      "Locked as this character's reference image",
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
                  showNyxNotice(
                    context,
                    NyxStrings.tr(
                      context,
                      '已新建角色「${draft.name}」并绑定此定妆照',
                      'Created character "${draft.name}" and bound this portrait',
                    ),
                  );
                },
                onDelete: () async {
                  final ok = await _confirmVisualDelete(
                    dialogContext: context,
                    title: NyxStrings.tr(context, '删除这张图片？', 'Delete this image?'),
                    content: NyxStrings.tr(
                      context,
                      '删除后将从画廊与本地缓存移除，无法恢复。',
                      'Removes this image from the gallery and local cache. This cannot be undone.',
                    ),
                  );
                  if (!ok || !mounted) return;
                  await widget.scheduler.deleteGeneratedImage(
                    widget.sessionId,
                    item.id,
                  );
                },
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
            loadFailed: widget.scheduler.isImageLoadFailed(item.imagePath),
            onRetryLoad: () =>
                widget.scheduler.retryLoadImageBytes(item.imagePath),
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
              showNyxNotice(
                context,
                NyxStrings.tr(
                  context,
                  '已锁定为该角色的固定形象参考图',
                  "Locked as this character's reference image",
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
              showNyxNotice(
                context,
                NyxStrings.tr(
                  context,
                  '已新建角色「${draft.name}」并绑定此定妆照',
                  'Created character "${draft.name}" and bound this portrait',
                ),
              );
            },
            onDelete: () async {
              final ok = await _confirmVisualDelete(
                dialogContext: sheetContext,
                title: NyxStrings.tr(sheetContext, '删除这张图片？', 'Delete this image?'),
                content: NyxStrings.tr(
                  sheetContext,
                  '删除后将从画廊与本地缓存移除，无法恢复。',
                  'Removes this image from the gallery and local cache. This cannot be undone.',
                ),
              );
              if (!ok || !sheetContext.mounted) return;
              await widget.scheduler.deleteGeneratedImage(
                widget.sessionId,
                item.id,
              );
              if (sheetContext.mounted) Navigator.pop(sheetContext);
            },
          ),
        ),
      ),
    );
  }
}

