// 组装三种聊天排版与有界消息兼容面，保留独立输入区、原生滚动和正文操作。
import 'dart:async' show unawaited;
import 'dart:typed_data' show Uint8List;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/core/widgets/nyx_motion.dart';
import 'package:nyx/core/platform/local_image_provider.dart';
import '../../domain/models/chat_group.dart';

import '../../domain/services/chat_tts_service.dart';
import '../view_models/chat_input_state.dart';
import 'chat_composer.dart';
import 'chat_image_strip.dart';
import 'chat_preferences_scope.dart';

import 'package:nyx/features/appearance/presentation/widgets/appearance_backdrop.dart';
import 'package:nyx/features/library/presentation/widgets/character_portrait.dart';
import 'package:nyx/features/personas/presentation/widgets/persona_avatar.dart';
import 'package:nyx/features/plugins/domain/models/plugin_abi_v2.dart';
import 'package:nyx/features/plugins/domain/services/nyx_plugin_sdk.dart';
import 'package:nyx/features/plugins/presentation/widgets/plugin_extension_views.dart';
import 'package:nyx/features/plugins/presentation/widgets/plugin_slot_host.dart';
import 'package:nyx/features/image_generation/presentation/widgets/image_generation_scope.dart';

import '../../data/services/chat_readable_preview.dart';
import '../../domain/models/chat_bookmark.dart';
import '../../domain/models/stage_action.dart';
import '../../domain/services/stage_action_parser.dart';
import '../view_models/chat_search_view_model.dart';
import 'chat_dialogue_message.dart';
import 'chat_draft_field.dart';
import 'chat_markdown_body.dart';
import 'chat_expanded_draft_editor.dart';
import 'chat_speech_scope.dart';
import 'chat_transcript.dart';
import 'galgame_backlog.dart';
import 'in_chat_search_bar.dart';
import 'nyx_galgame_stage.dart';

/// Keeps the draft and selected replies when the conversation changes layout.
class ChatConversation extends StatefulWidget {
  const ChatConversation({
    super.key,
    required this.header,
    required this.messages,
    required this.emptyState,
    required this.onOpenActions,
    this.searchOpen = false,
    this.bookmarkTarget,
    this.bookmarkRequest = 0,
    this.onCloseBookmark,
    this.onCloseSearch,
    this.onSearchQueryChanged,
    this.draftController,
    this.draftFocusNode,
    this.inputState,
    this.displayState,
    this.stageBackground,
    this.stageSprite,
    this.onSend,
    this.onSubmit,
    this.onStop,
    this.status,
    this.pluginPanel,
    this.floatingPanel,
    this.bottomOverlay,
    this.wrapTranscript,
    this.transcriptLoading = false,
    this.inputEnabled = true,
    this.allowExpand = false,
  });

  final Widget header;
  final bool searchOpen;
  final ChatBookmark? bookmarkTarget;
  final int bookmarkRequest;
  final VoidCallback? onCloseBookmark;
  final VoidCallback? onCloseSearch;
  final ValueChanged<String>? onSearchQueryChanged;
  final List<Widget> messages;
  final Widget emptyState;
  final VoidCallback onOpenActions;
  final TextEditingController? draftController;
  final FocusNode? draftFocusNode;
  final ValueListenable<ChatInputState>? inputState;
  final ValueListenable<ChatDisplayState>? displayState;
  final ImageProvider? stageBackground;
  final ImageProvider? stageSprite;
  final ValueChanged<String>? onSend;
  final bool Function(String)? onSubmit;
  final VoidCallback? onStop;
  final Widget? status;
  final Widget? pluginPanel;
  final Widget? floatingPanel;
  final Widget? bottomOverlay;

  /// Wraps only the bounded transcript in the bubble and novel layouts.
  final Widget Function(Widget transcript, {required bool active})?
  wrapTranscript;
  final bool transcriptLoading;
  final bool inputEnabled;
  final bool allowExpand;

  @override
  State<ChatConversation> createState() => _ChatConversationState();
}

class _ChatConversationState extends State<ChatConversation> {
  final _ownedDraft = TextEditingController();
  final _selectedReplies = <Object, int>{};
  final _editorKey = GlobalKey();
  final _ownedDraftFocus = FocusNode();
  final _search = ChatSearchViewModel();
  final _searchQuery = TextEditingController();
  final _searchFocus = FocusNode(debugLabel: '会话搜索');
  final Map<Object?, ({String raw, String searchable})> _searchTextCache = {};
  List<String> _searchableTexts = const [];
  ChatSearchMatch? _lastAutoScrolledMatch;
  LocalHistoryEntry? _editorHistory;
  bool _expanded = false;
  bool _immersiveReading = false;
  bool _immersiveModeEnabled = false;
  bool _immersiveHeaderVisible = false;
  bool _galgameChromeHidden = false;
  Uint8List? _cachedStageSpriteBytes;
  ImageProvider? _cachedStageSpriteProvider;
  Uint8List? _cachedStageBgBytes;
  ImageProvider? _cachedStageBgProvider;
  String? _cachedStageSourceKey;
  StageSnapshot? _cachedStageSnapshot;

  ImageProvider? _stageMemoryImage(
    BuildContext context,
    Uint8List? bytes, {
    required bool isBackground,
  }) {
    if (bytes == null || bytes.isEmpty) {
      if (isBackground) {
        _cachedStageBgBytes = null;
        _cachedStageBgProvider = null;
      } else {
        _cachedStageSpriteBytes = null;
        _cachedStageSpriteProvider = null;
      }
      return null;
    }
    final cachedBytes = isBackground
        ? _cachedStageBgBytes
        : _cachedStageSpriteBytes;
    final cachedProvider = isBackground
        ? _cachedStageBgProvider
        : _cachedStageSpriteProvider;
    if (identical(cachedBytes, bytes) && cachedProvider != null) {
      return cachedProvider;
    }
    final screenSize = MediaQuery.sizeOf(context);
    final dpr = MediaQuery.devicePixelRatioOf(context).clamp(1.0, 3.0);
    final targetWidth = (screenSize.width * dpr).round().clamp(360, 1440);
    final provider = ResizeImage.resizeIfNeeded(
      targetWidth,
      null,
      MemoryImage(bytes),
    );
    if (isBackground) {
      _cachedStageBgBytes = bytes;
      _cachedStageBgProvider = provider;
    } else {
      _cachedStageSpriteBytes = bytes;
      _cachedStageSpriteProvider = provider;
    }
    return provider;
  }
  bool _confirmingSend = false;
  int _latestRequest = 0;
  int? _scrollToIndex;
  int? _highlightedIndex;
  int _scrollToRequest = 0;

  TextEditingController get _draft => widget.draftController ?? _ownedDraft;
  FocusNode get _draftFocus => widget.draftFocusNode ?? _ownedDraftFocus;

  @override
  void initState() {
    super.initState();
    _draftFocus.addListener(_onDraftFocus);
    _search.addListener(_onSearchChanged);
    if (widget.searchOpen) {
      _syncSearchRows();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _searchFocus.requestFocus();
      });
    }
  }

  String _searchableText(ChatDialogueMessage message) {
    final key = message.key;
    final cached = key == null ? null : _searchTextCache[key];
    if (cached != null && cached.raw == message.body) {
      return cached.searchable;
    }
    final preview = readableCharacterCardPreview(message.body);
    final result = preview.hasCard ? preview.text : message.body;
    if (key != null) {
      _searchTextCache[key] = (raw: message.body, searchable: result);
    }
    return result;
  }

  void _syncSearchRows() {
    final texts = <String>[];
    final rows = <ChatSearchRow>[];
    for (final message in widget.messages) {
      final text =
          message is ChatDialogueMessage &&
              !message.isHidden &&
              !message.isFolded
          ? _searchableText(message)
          : '';
      texts.add(text);
      rows.add((id: message.key, text: text));
    }
    _searchableTexts = texts;
    _search.replaceRows(rows);
  }

  void _onSearchChanged() {
    if (!mounted || !widget.searchOpen) return;
    final match = _search.current;
    if (match != null && match != _lastAutoScrolledMatch) {
      _lastAutoScrolledMatch = match;
      setState(() {
        _scrollToIndex = match.message;
        _highlightedIndex = match.message;
        _scrollToRequest++;
      });
    }
  }

  String _searchSnippetFor(ChatSearchMatch m) {
    if (m.message < 0 || m.message >= _searchableTexts.length) return '';
    final raw = _searchableTexts[m.message];
    if (raw.isEmpty) return '';
    final start = (m.start - 18).clamp(0, raw.length);
    final end = (m.end + 36).clamp(0, raw.length);
    final slice = raw.substring(start, end).replaceAll(RegExp(r'\s+'), ' ');
    final prefix = start > 0 ? '…' : '';
    final suffix = end < raw.length ? '…' : '';
    return '$prefix$slice$suffix';
  }

  void _jumpToSearchMatch(int matchIndex, {bool closeAfter = false}) {
    if (matchIndex < 0 || matchIndex >= _search.matches.length) return;
    _searchFocus.unfocus();
    final m = _search.matches[matchIndex];
    final delta = matchIndex - _search.index;
    if (delta != 0) _search.step(delta);
    setState(() {
      _scrollToIndex = m.message;
      _highlightedIndex = m.message;
      _scrollToRequest++;
    });
    if (closeAfter) {
      widget.onCloseSearch?.call();
    }
  }

  int? _bookmarkMessageIndex(ChatBookmark target) {
    final idx = widget.messages.indexWhere(
      (message) =>
          message is ChatDialogueMessage &&
          message.bookmark == target &&
          !message.isHidden &&
          !message.isStreaming,
    );
    return idx < 0 ? null : idx;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final enabled = ChatPreferencesScope.immersiveModeOf(context);
    if (enabled != _immersiveModeEnabled) {
      _immersiveModeEnabled = enabled;
      _immersiveHeaderVisible = false;
    }
  }

  void _onDraftFocus() {
    if (_draftFocus.hasFocus && _immersiveReading && mounted) {
      setState(() => _immersiveReading = false);
    }
  }

  @override
  void didUpdateWidget(ChatConversation oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.searchOpen) {
      _syncSearchRows();
      if (!oldWidget.searchOpen) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _searchFocus.requestFocus();
        });
      }
    } else if (oldWidget.searchOpen) {
      _searchFocus.unfocus();
      _searchQuery.clear();
      _search.setQuery('');
      _lastAutoScrolledMatch = null;
    }
    if (widget.bookmarkTarget != null &&
        (widget.bookmarkTarget != oldWidget.bookmarkTarget ||
            widget.bookmarkRequest != oldWidget.bookmarkRequest)) {
      final idx = _bookmarkMessageIndex(widget.bookmarkTarget!);
      if (idx != null) {
        _scrollToIndex = idx;
        _highlightedIndex = idx;
        _scrollToRequest++;
      }
    } else if (widget.bookmarkTarget == null &&
        oldWidget.bookmarkTarget != null) {
      _highlightedIndex = null;
    }
    if (_selectedReplies.isEmpty) return;
    final turns = <Object, ChatDialogueMessage>{
      for (final turn in widget.messages.whereType<ChatDialogueMessage>())
        _turnId(turn): turn,
    };
    _selectedReplies.removeWhere(
      (id, index) => index >= (turns[id]?.replyCount ?? 0),
    );
  }

  @override
  void dispose() {
    final history = _editorHistory;
    _editorHistory = null;
    if (history != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => history.remove());
    }
    _search.removeListener(_onSearchChanged);
    _search.dispose();
    _searchQuery.dispose();
    _searchFocus.dispose();
    _draftFocus.removeListener(_onDraftFocus);
    _ownedDraftFocus.dispose();
    _ownedDraft.dispose();
    super.dispose();
  }

  bool get _inputEnabled =>
      widget.inputState?.value.inputEnabled ?? widget.inputEnabled;

  bool get _canStop =>
      widget.inputState?.value.canStop ?? (widget.onStop != null);

  bool get _canSend =>
      _inputEnabled && !_canStop && (widget.inputState?.value.canSend ?? true);

  bool _dispatchSubmit(String text) {
    if (widget.onSubmit != null) {
      final accepted = widget.onSubmit!.call(text);
      if (accepted && mounted) setState(() => _latestRequest++);
      return accepted;
    }
    if (widget.onSend != null) {
      widget.onSend!(text);
      _draft.clear();
      return true;
    }
    return false;
  }

  Future<void> _confirmAndDispatch(String text) async {
    if (_confirmingSend || !mounted) return;
    _confirmingSend = true;
    try {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) {
          final s = NyxStrings.of(context);
          return AlertDialog(
            title: Text(s.text('发送这条消息？', 'Send this message?')),
            content: Text(
              text.isEmpty ? s.text('发送所选图片', 'Send selected images') : text,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: Text(s.cancel),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: Text(s.text('发送', 'Send')),
              ),
            ],
          );
        },
      );
      if (confirmed == true && mounted && _canSend) {
        _dispatchSubmit(text);
      }
    } finally {
      _confirmingSend = false;
    }
  }

  bool _submit(String text) {
    if (!_canSend) return false;
    if (ChatPreferencesScope.confirmationsOf(context).confirmBeforeSend) {
      unawaited(_confirmAndDispatch(text));
      return false;
    }
    return _dispatchSubmit(text);
  }

  void _openEditor() {
    if (_expanded || !_inputEnabled) return;
    final history = LocalHistoryEntry(onRemove: _editorRemoved);
    _editorHistory = history;
    ModalRoute.of(context)?.addLocalHistoryEntry(history);
    setState(() => _expanded = true);
    if (!_draftFocus.hasFocus) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _expanded && _inputEnabled) {
          _draftFocus.requestFocus();
        }
      });
    }
  }

  void _editorRemoved() {
    if (_editorHistory == null || !mounted) return;
    _editorHistory = null;
    setState(() => _expanded = false);
  }

  void _closeEditor() {
    final history = _editorHistory;
    _editorHistory = null;
    history?.remove();
    setState(() => _expanded = false);
  }

  void _stop() {
    if (_canStop) widget.onStop?.call();
  }

  void _sendExpanded() {
    if (!_canSend) return;
    final text = _draft.text.trim();
    if (text.isEmpty && !ChatImageDraftScope.hasImages(context)) return;
    if (ChatPreferencesScope.confirmationsOf(context).confirmBeforeSend) {
      unawaited(_confirmAndDispatch(text));
      return;
    }
    if (widget.onSubmit != null) {
      _submit(text);
    } else if (widget.onSend != null) {
      widget.onSend!(text);
      _draft.clear();
    }
  }

  Object _turnId(ChatDialogueMessage turn) => turn.key ?? turn;

  int _replyIndex(ChatDialogueMessage turn) =>
      turn.replyControls?.index ??
      (_selectedReplies[_turnId(turn)] ?? 0).clamp(0, turn.replyCount - 1);

  VoidCallback? _replyStep(ChatDialogueMessage turn, int step) {
    if (turn.replyControls case final controls?) {
      return step < 0 ? controls.previous : controls.next;
    }
    final next = _replyIndex(turn) + step;
    return next < 0 || next >= turn.replyCount
        ? null
        : () => _stepFixtureReply(turn, next);
  }

  void _stepFixtureReply(ChatDialogueMessage turn, int next) {
    setState(() {
      final id = _turnId(turn);
      if (next == 0) {
        _selectedReplies.remove(id);
      } else {
        _selectedReplies[id] = next;
      }
    });
  }

  ChatDialogueMessage? _latestDialogue() {
    for (final message in widget.messages.reversed) {
      if (message is ChatDialogueMessage) return message;
    }
    return null;
  }

  void _openBacklog() {
    final s = NyxStrings.of(context);
    showGalgameBacklog(
      context,
      [
        for (final turn in widget.messages.whereType<ChatDialogueMessage>())
          (speaker: turn.speakerLabelFor(s),
           text: turn.textAt(_replyIndex(turn), s)),
      ],
      onEdit: [
        for (final turn in widget.messages.whereType<ChatDialogueMessage>())
          turn.onEdit,
      ],
      onMessageActions: [
        for (final turn in widget.messages.whereType<ChatDialogueMessage>())
          () => turn.showContextSheet(_menuContext),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final editor = ChatInputStateBuilder(
      inputState: widget.inputState,
      builder: (context, controls) => ChatDraftField(
        key: _editorKey,
        controller: _draft,
        focusNode: _draftFocus,
        enabled: controls?.inputEnabled ?? widget.inputEnabled,
        expanded: _expanded,
        autoScrollToEnd: widget.inputState?.value.impersonating == true,
        onSend: widget.onSubmit != null || widget.onSend != null
            ? _sendExpanded
            : null,
      ),
    );
    return ChatSpeechHost(
      conversation: _speechItems,
      macros: () =>
          ChatMessageSourceScope.read(context)?.readSession()?.macros,
      child: Builder(
        builder: (inner) {
          _speechContext = inner;
          return _buildStack(editor);
        },
      ),
    );
  }

  /// 位于朗读作用域之下的上下文；舞台和回看列表从这里打开消息菜单。
  BuildContext? _speechContext;
  BuildContext get _menuContext => _speechContext ?? context;

  // 整段朗读按显示顺序取每条消息当前所选版本。
  List<ChatSpeechItem> _speechItems() {
    final s = NyxStrings.of(context);
    final macros = ChatMessageSourceScope.read(context)?.readSession()?.macros;
    return [
      for (final message in widget.messages.whereType<ChatDialogueMessage>())
        ?(message.replyControls == null
                ? message.withReply(_replyIndex(message), s) as ChatDialogueMessage
                : message)
            .speechItem(macros),
    ];
  }

  Widget _buildStack(Widget editor) {
    final hideFloating =
        _expanded ||
        widget.bottomOverlay != null ||
        (context.nyx.layoutMode == NyxLayoutMode.galgame &&
            _galgameChromeHidden);
    return Stack(
      fit: StackFit.expand,
      children: [
        Offstage(
          offstage: _expanded,
          child: TickerMode(
            enabled: !_expanded,
            child: FocusTraversalGroup(
              descendantsAreTraversable: !_expanded,
              child: _buildConversation(
                _expanded ? const SizedBox.shrink() : editor,
              ),
            ),
          ),
        ),
        if (widget.floatingPanel case final floating?)
          Positioned.fill(
            child: Offstage(
              offstage: hideFloating,
              child: TickerMode(
                enabled: !hideFloating,
                child: floating,
              ),
            ),
          ),
        if (_expanded)
          ChatInputStateBuilder(
            inputState: widget.inputState,
            builder: (context, _) => ChatExpandedDraftEditor(
              editor: editor,
              controller: _draft,
              onClose: _closeEditor,
              onSend:
                  _canSend && (widget.onSubmit != null || widget.onSend != null)
                  ? _sendExpanded
                  : null,
              onStop: _canStop && widget.onStop != null ? _stop : null,
              status: widget.status,
            ),
          ),
      ],
    );
  }

  Widget _buildTranscript(List<Widget> messages) {
    final displayState = widget.displayState;
    if (displayState != null) {
      return ValueListenableBuilder<ChatDisplayState>(
        valueListenable: displayState,
        builder: (context, state, _) =>
            _buildTranscriptContent(messages, state),
      );
    }
    return _buildTranscriptContent(messages, null);
  }

  Widget _buildTranscriptContent(
    List<Widget> messages,
    ChatDisplayState? state,
  ) {
    final immersive = ChatPreferencesScope.immersiveModeOf(context);
    final Widget header;
    if (widget.searchOpen || widget.bookmarkTarget != null) {
      header = widget.header;
    } else if (immersive) {
      header = AnimatedCrossFade(
        firstChild: widget.header,
        secondChild: SizedBox(height: MediaQuery.paddingOf(context).top),
        crossFadeState: _immersiveHeaderVisible
            ? CrossFadeState.showFirst
            : CrossFadeState.showSecond,
        duration: NyxMotion.duration(context, NyxMotion.short),
        sizeCurve: Curves.easeOutCubic,
      );
    } else {
      header = AnimatedOpacity(
        opacity: _immersiveReading ? 0.35 : 1,
        duration: NyxMotion.duration(context, NyxMotion.short),
        curve: Curves.easeOutCubic,
        child: widget.header,
      );
    }
    final transcript = ChatTranscript(
      header: const SizedBox.shrink(),
      emptyState: widget.emptyState,
      status: widget.status,
      latestRequest: _latestRequest,
      scrollToIndex: _scrollToIndex,
      scrollToRequest: _scrollToRequest,
      highlightedIndex: _highlightedIndex,
      messages: messages,
      onImmersiveChanged: (value) {
        if (!mounted || _draftFocus.hasFocus || _canStop) return;
        if (_immersiveReading != value) {
          setState(() => _immersiveReading = value);
        }
      },
      onTapBackground: immersive
          ? () {
              if (mounted) {
                setState(
                  () => _immersiveHeaderVisible = !_immersiveHeaderVisible,
                );
              }
            }
          : null,
      onRevealHeader: immersive
          ? () {
              if (mounted && !_immersiveHeaderVisible) {
                setState(() => _immersiveHeaderVisible = true);
              }
            }
          : null,
    );
    return Column(
      children: [
        header,
        if (widget.searchOpen)
          ListenableBuilder(
            listenable: _search,
            builder: (context, _) {
              final match = _search.current;
              final hasMatches = _search.matches.isNotEmpty;
              return Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  InChatSearchBar(
                    controller: _searchQuery,
                    focusNode: _searchFocus,
                    onQueryChanged: (value) {
                      _search.setQuery(value);
                      widget.onSearchQueryChanged?.call(value);
                    },
                    onClose: () {
                      setState(() => _highlightedIndex = null);
                      widget.onCloseSearch?.call();
                    },
                    matchCount: _search.query.trim().isEmpty
                        ? null
                        : _search.matches.length,
                    currentMatch: match == null ? null : _search.index + 1,
                    searching: _search.searching,
                    limited: _search.limited,
                    onPrevious: () => _jumpToSearchMatch(_search.index - 1),
                    onNext: () => _jumpToSearchMatch(_search.index + 1),
                    onJumpToMatch: hasMatches
                        ? () => _jumpToSearchMatch(
                            _search.index,
                            closeAfter: true,
                          )
                        : null,
                  ),
                  if (hasMatches)
                    SizedBox(
                      height: (_search.matches.length * 56.0).clamp(
                        56.0,
                        168.0,
                      ),
                      child: Material(
                        color: Theme.of(
                          context,
                        ).colorScheme.surfaceContainerLowest,
                        child: ListView.separated(
                          itemCount: _search.matches.length,
                          separatorBuilder: (_, _) => const Divider(height: 1),
                          itemBuilder: (context, idx) {
                            final m = _search.matches[idx];
                            final active = idx == _search.index;
                            final msg = messages[m.message];
                            final speaker = msg is ChatDialogueMessage
                                ? (msg.isUser
                                      ? NyxStrings.tr(context, '你', 'You')
                                      : (msg.speaker ?? ''))
                                : '';
                            return ListTile(
                              dense: true,
                              selected: active,
                              visualDensity: VisualDensity.compact,
                              leading: Text(
                                '${idx + 1}',
                                style: Theme.of(context).textTheme.labelSmall,
                              ),
                              title: Text(
                                _searchSnippetFor(m),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              subtitle: speaker.isEmpty
                                  ? null
                                  : Text(
                                      speaker,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: Theme.of(
                                        context,
                                      ).textTheme.labelSmall,
                                    ),
                              trailing: const Icon(
                                Icons.chevron_right_rounded,
                                size: 18,
                              ),
                              onTap: () =>
                                  _jumpToSearchMatch(idx, closeAfter: true),
                            );
                          },
                        ),
                      ),
                    ),
                ],
              );
            },
          )
        else if (widget.bookmarkTarget != null)
          Align(
            alignment: AlignmentDirectional.centerEnd,
            child: TextButton.icon(
              onPressed: () {
                setState(() => _highlightedIndex = null);
                widget.onCloseBookmark?.call();
              },
              icon: const Icon(Icons.close, size: 18),
              label: Text(NyxStrings.tr(context, '清除定位', 'Clear highlight')),
            ),
          ),
        Expanded(
          child: Stack(
            fit: StackFit.passthrough,
            children: [
              transcript,
              Positioned.fill(
                child: IgnorePointer(
                  ignoring: !widget.transcriptLoading,
                  child: AnimatedOpacity(
                    opacity: widget.transcriptLoading ? 1 : 0,
                    duration: const Duration(milliseconds: 160),
                    curve: Curves.easeOutCubic,
                    child: widget.transcriptLoading
                        ? ColoredBox(
                            color: Theme.of(context).scaffoldBackgroundColor,
                            child: const Center(
                              child: SizedBox(
                                width: 20,
                                height: 20,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              ),
                            ),
                          )
                        : const SizedBox.shrink(),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  ImageProvider? _defaultStageSprite(
    BuildContext context,
    ChatDialogueMessage shown,
  ) {
    if (widget.stageSprite != null) return widget.stageSprite;
    var speakerTurn = shown;
    if (shown.isUser) {
      for (final message in widget.messages.reversed) {
        if (message is ChatDialogueMessage &&
            !message.isUser &&
            !message.isHidden &&
            !message.isFolded) {
          speakerTurn = message;
          break;
        }
      }
    }
    final source = ChatMessageSourceScope.maybeOf(context);
    final session = source?.readSession();
    final stream = session?.messageStream;
    final recordId = speakerTurn.sourceRecordId;
    final record = stream == null || recordId == null
        ? null
        : stream.messageAt(stream.indexOfId(recordId));
    final group = session?.group;
    final character = group == null
        ? session?.character
        : group
            .member(record == null ? null : ChatGroupSpeaker.of(record))
            ?.character;
    final portrait = character?.portraitPath;
    return portrait == null
        ? speakerTurn.portrait
        : localImageProvider(portrait);
  }

  StageSnapshot _deriveStageSnapshot(ChatDialogueMessage latestTurn) {
    final recentAssistant = widget.messages
        .whereType<ChatDialogueMessage>()
        .where((message) => !message.isUser && !message.isHidden)
        .toList(growable: false);
    final sourceKey = StringBuffer(latestTurn.body.length);
    for (final message in recentAssistant) {
      sourceKey
        ..write(message.body.length)
        ..write(':')
        ..write(message.body.hashCode)
        ..write(';');
    }
    final key = sourceKey.toString();
    final cached = _cachedStageSnapshot;
    if (cached != null && _cachedStageSourceKey == key) {
      return cached;
    }
    var snapshot = const StageSnapshot.initial();
    final start = recentAssistant.length > 6 ? recentAssistant.length - 6 : 0;
    for (var i = start; i < recentAssistant.length; i++) {
      snapshot = StageActionParser.applyFromText(
        recentAssistant[i].body,
        base: snapshot,
      );
    }
    if (!latestTurn.isUser) {
      snapshot = StageActionParser.applyFromText(
        latestTurn.body,
        base: snapshot,
      );
    }
    _cachedStageSourceKey = key;
    _cachedStageSnapshot = snapshot;
    return snapshot;
  }

  Widget _buildConversation(Widget editor) {
    final turn =
        !widget.searchOpen &&
            widget.bookmarkTarget == null &&
            context.nyx.layoutMode == NyxLayoutMode.galgame
        ? _latestDialogue()
        : null;
    final wrap = widget.wrapTranscript;
    final hud = widget.searchOpen || widget.bookmarkTarget != null
        ? null
        : ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 120),
            child: SingleChildScrollView(
              primary: false,
              child: PluginSlotHost(slot: PluginSlotId.chatStatusHud),
            ),
          );
    final confirmSend = ChatPreferencesScope.confirmationsOf(
      context,
    ).confirmBeforeSend;
    final immersive = ChatPreferencesScope.immersiveModeOf(context);
    Widget content;
    if (turn != null) {
      final index = _replyIndex(turn);
      final pluginRegistry = PluginSlotScope.maybeOf(context)?.registry;
      final imageScope = ImageGenerationScope.maybeOf(context);
      Widget buildGalgame(
        BuildContext context,
        ImageProvider? defaultSprite,
        NyxPluginStageScene? stageOverride,
      ) {
        final s = NyxStrings.of(context);
        final sessionId = imageScope?.sessionId;
        final visualState = (imageScope != null && sessionId != null)
            ? imageScope.scheduler.stateOf(sessionId)
            : null;
        final userSpriteBytes = visualState?.stageSpritePath == null
            ? null
            : imageScope!.scheduler.cachedImageBytes(
                visualState!.stageSpritePath,
              );
        final userBgBytes = visualState?.stageBackgroundPath == null
            ? null
            : imageScope!.scheduler.cachedImageBytes(
                visualState!.stageBackgroundPath,
              );
        // 优先级：用户手动设为当前舞台的图 > 插件/卡片脚本 stage.set > 默认立绘/头像
        final spriteSourceBytes = userSpriteBytes ?? stageOverride?.spriteBytes;
        final effectiveSprite =
            _stageMemoryImage(context, spriteSourceBytes, isBackground: false) ??
            defaultSprite;
        final bgSourceBytes = userBgBytes ?? stageOverride?.backgroundBytes;
        final effectiveBackground =
            _stageMemoryImage(context, bgSourceBytes, isBackground: true) ??
            widget.stageBackground;
        final stageSnapshot = _deriveStageSnapshot(turn);
        return ChatInputStateBuilder(
          inputState: widget.inputState,
          builder: (context, _) => NyxGalgameStage(
            header: widget.header,
            immersive: immersive,
            headerVisible: !immersive || _immersiveHeaderVisible,
            onToggleHeader: immersive
                ? () => setState(
                    () => _immersiveHeaderVisible = !_immersiveHeaderVisible,
                  )
                : null,
            onChromeHiddenChanged: (hidden) {
              if (mounted && _galgameChromeHidden != hidden) {
                setState(() => _galgameChromeHidden = hidden);
              }
            },
            speaker: turn.speakerLabelFor(s),
            speakerAvatar: turn.isUser
                ? PersonaAvatar(
                    name: turn.speakerLabelFor(s),
                    size: 22,
                    avatarId: ChatMessageSourceScope.personaAvatarIdOf(context),
                  )
                : CharacterPortrait(
                    name: turn.speakerLabelFor(s),
                    image: turn.portrait,
                    width: 22,
                    height: 22,
                    radius: 11,
                    canOpen: false,
                    showZoomIcon: false,
                  ),
            text: turn.textAt(index, s),
            compatibilityMessageKey: turn.compatibilityMessageKey,
            pluginContext: turn.buildPluginContext(context),
            isUser: turn.isUser,
            isHidden: turn.isHidden,
            isFolded: turn.isFolded,
            isStreaming: turn.isStreaming,
            nonStreaming: turn.nonStreaming,
            reasoning:
                turn.isUser || !turn.isStreaming || turn.isHidden || turn.isFolded
                ? null
                : turn.reasoning,
            replyIndex: index,
            replyCount: turn.replyCount,
            onPreviousReply: _replyStep(turn, -1),
            onNextReply: _replyStep(turn, 1),
            greetingControls: turn.greetingControls,
            onOpenBacklog: _openBacklog,
            onEdit: turn.onEdit,
            onContinue: turn.onContinue,
            onCopy: turn.onCopy,
            onMessageActions: () => turn.showContextSheet(_menuContext),
            onReveal: turn.onReveal,
            background: effectiveBackground,
            sprite: effectiveSprite,
            stageSnapshot: stageSnapshot,
            draft: _draft,
            draftEditor: editor,
            draftFocus: _draftFocus,
            keepReplyOpen: _expanded || _draftFocus.hasFocus,
            onExpandDraft: widget.allowExpand ? _openEditor : null,
            onOpenActions: widget.onOpenActions,
            onSend: _canSend && !confirmSend ? widget.onSend : null,
            onSubmit:
                _canSend &&
                    (widget.onSubmit != null ||
                        (confirmSend && widget.onSend != null))
                ? _submit
                : null,
            onStop: _canStop && widget.onStop != null ? _stop : null,
            inputEnabled: _inputEnabled,
            messageId: _turnId(turn),
            status: widget.status,
            statusLabel: turn.statusLabel,
            pluginPanel: hud == null
                ? widget.pluginPanel
                : Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [hud, ?widget.pluginPanel],
                  ),
            bottomOverlay: widget.bottomOverlay,
          ),
        );
      }

      final defaultSprite = _defaultStageSprite(context, turn);
      Widget withPlugin(BuildContext context) => pluginRegistry == null
          ? buildGalgame(context, defaultSprite, null)
          : StreamBuilder<int>(
              stream: pluginRegistry.changes,
              initialData: pluginRegistry.revision,
              builder: (context, _) =>
                  buildGalgame(context, defaultSprite, pluginRegistry.stage),
            );
      content = imageScope == null
          ? withPlugin(context)
          : ListenableBuilder(
              listenable: imageScope.scheduler,
              builder: (context, _) => withPlugin(context),
            );
    } else {
      final s = NyxStrings.of(context);
      final messages = [
        for (final message in widget.messages)
          if (message is ChatDialogueMessage && message.replyControls == null)
            message.withReply(_replyIndex(message), s)
          else
            message,
      ];
      content = Stack(
        fit: StackFit.expand,
        children: [
          const AppearanceBackdrop(),
          Column(
            children: [
              Expanded(child: _buildTranscript(messages)),
              ?hud,
              if (widget.pluginPanel case final panel?)
                Flexible(
                  flex: 0,
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      maxHeight: MediaQuery.sizeOf(context).height * 0.78,
                    ),
                    child: panel,
                  ),
                ),
              widget.bottomOverlay ??
                  ChatComposer(
                    controller: _draft,
                    editor: editor,
                    inputState: widget.inputState,
                    onExpand: widget.allowExpand ? _openEditor : null,
                    onOpenActions: widget.onOpenActions,
                    onSend: confirmSend ? null : widget.onSend,
                    onSubmit:
                        widget.onSubmit != null ||
                            (confirmSend && widget.onSend != null)
                        ? _submit
                        : null,
                    onStop: widget.onStop,
                    inputEnabled: widget.inputEnabled,
                  ),
            ],
          ),
          // 页头右上角已有会话侧栏入口；插件会话层与浮层共用同一纵向列，避免相互遮挡。
          PositionedDirectional(
            top: MediaQuery.paddingOf(context).top + kToolbarHeight + 8,
            end: 8,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              mainAxisSize: MainAxisSize.min,
              children: [
                PluginSessionLayers(
                  markdown: (context, text) => ChatMarkdownBody(text),
                ),
                const PluginSlotHost(slot: PluginSlotId.chatOverlay),
              ],
            ),
          ),
        ],
      );
    }
    return wrap == null ? content : wrap(content, active: !_expanded);
  }
}
