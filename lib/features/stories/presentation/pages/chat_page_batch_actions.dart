// 聊天页批量选择、草稿快捷包装与提示词预览辅助方法。
part of 'chat_page.dart';

extension _ChatPageBatchActions on _ChatPageState {
  String _batchKey(ChatMessagePart part, String? turnId) =>
      '${part.name}:${turnId ?? ''}';

  void _clearBatchSelection() {
    if (!_batchSelecting && _batchSelectedKeys.isEmpty) return;
    _setState(() {
      _batchSelecting = false;
      _batchSessionId = null;
      _batchSelectedKeys.clear();
    });
  }

  List<(ChatMessagePart, String?)> _orderedBatchItems(ChatSession session) {
    final items = <(ChatMessagePart, String?)>[];
    if (session.openingText.trim().isNotEmpty &&
        session.openingVisibility != ChatMessageVisibility.deleted) {
      items.add((ChatMessagePart.opening, null));
    }
    for (final turn in session.turns) {
      if (turn.userVisibility != ChatMessageVisibility.deleted) {
        items.add((ChatMessagePart.user, turn.id));
      }
      if (turn.assistantVisibility != ChatMessageVisibility.deleted) {
        items.add((ChatMessagePart.assistant, turn.id));
      }
    }
    return items;
  }

  void _selectBatchToHere(ChatMessagePart part, String? turnId) {
    final model = _model;
    final session = model?.currentSession;
    if (model == null || session == null || !model.canChangeModel) return;
    final items = _orderedBatchItems(session);
    if (items.isEmpty) return;
    _setState(() {
      _batchSelecting = true;
      _batchSessionId = session.id;
      _batchSelectedKeys
        ..clear()
        ..addAll(items.map((item) => _batchKey(item.$1, item.$2)));
    });
  }

  Future<void> _copyMessageText(String text) async {
    try {
      final cleaned = ChatDialogueMessage.cleanAssistantDisplay(text);
      await Clipboard.setData(ClipboardData(text: cleaned));
      if (mounted) {
        showNyxNotice(context, NyxStrings.tr(context, '已复制内容', 'Copied'));
      }
    } on Exception {
      if (mounted) {
        showNyxNotice(
          context,
          NyxStrings.tr(context, '复制失败，请重试', 'Copy failed. Please try again.'),
          isError: true,
        );
      }
    }
  }

  void _toggleBatchKey(ChatMessagePart part, String? turnId) {
    if (!_batchSelecting) return;
    final key = _batchKey(part, turnId);
    _setState(() {
      if (!_batchSelectedKeys.remove(key)) {
        _batchSelectedKeys.add(key);
      }
      if (_batchSelectedKeys.isEmpty) {
        _batchSelecting = false;
        _batchSessionId = null;
      }
    });
  }

  Future<void> _applyBatchVisibility(ChatMessageVisibility visibility) async {
    final model = _model;
    final session = model?.currentSession;
    if (model == null ||
        session == null ||
        _batchBusy ||
        _batchSelectedKeys.isEmpty) {
      return;
    }
    final openingKey = _batchKey(ChatMessagePart.opening, null);
    final selectedKeys = visibility == ChatMessageVisibility.deleted
        ? _batchSelectedKeys.where((key) => key != openingKey).toSet()
        : _batchSelectedKeys;
    if (selectedKeys.isEmpty) {
      showNyxNotice(
        context,
        NyxStrings.tr(
          context,
          '默认开场白不能删除',
          'Default greeting cannot be deleted',
        ),
      );
      _clearBatchSelection();
      return;
    }
    if (visibility == ChatMessageVisibility.deleted &&
        ChatPreferencesScope.confirmationsOf(context).confirmBeforeDelete) {
      final confirmed = await ChatPageActions.confirmBatchDelete(
        context,
        selectedKeys.length,
      );
      if (!confirmed || !mounted) return;
    }
    final targets = <ChatMessageTarget>[];
    for (final item in _orderedBatchItems(session)) {
      if (!selectedKeys.contains(_batchKey(item.$1, item.$2))) continue;
      final target = model.captureMessage(item.$1, item.$2);
      if (target != null) targets.add(target);
    }
    if (targets.isEmpty) {
      _clearBatchSelection();
      return;
    }
    _setState(() => _batchBusy = true);
    try {
      final ok = await model.applyBatchVisibility(targets, visibility);
      if (!mounted) return;
      if (!ok) {
        showNyxNotice(
          context,
          NyxStrings.tr(
            context,
            '消息已变化，批量操作未执行，请重试。',
            'Messages changed. Batch action was not applied. Please try again.',
          ),
          isError: true,
        );
      }
      _clearBatchSelection();
    } finally {
      if (mounted) _setState(() => _batchBusy = false);
    }
  }

  void _focusDraftWithCursor(int cursor) {
    if (!mounted) return;
    final clamped = cursor.clamp(0, _draft.text.length);
    _draftFocus.requestFocus();
    _draft.value = _draft.value.copyWith(
      selection: TextSelection.collapsed(offset: clamped),
      composing: TextRange.empty,
    );
    SystemChannels.textInput.invokeMethod<void>('TextInput.show');
  }

  int _insertDraftWrapper(String open, String close) {
    final value = _draft.value;
    final selection = value.selection;
    final text = value.text;
    final start = selection.isValid ? selection.start : text.length;
    final end = selection.isValid ? selection.end : text.length;
    final selected = text.substring(start, end);
    final updated =
        '${text.substring(0, start)}$open$selected$close${text.substring(end)}';
    final cursor = selected.isEmpty
        ? start + open.length
        : start + open.length + selected.length + close.length;
    _draft.value = TextEditingValue(
      text: updated,
      selection: TextSelection.collapsed(offset: cursor),
    );
    return cursor;
  }

  Future<void> _openPromptPreview() async {
    final model = _model;
    if (model == null || _promptPreviewOpen) return;
    final request = model.capturePromptPreview();
    if (request == null) return;
    _promptPreviewOpen = true;
    try {
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        sheetAnimationStyle: NyxMotion.reduced(context)
            ? AnimationStyle.noAnimation
            : null,
        builder: (_) => ChatPromptPreviewSheet(model: model, request: request),
      );
    } finally {
      _promptPreviewOpen = false;
    }
  }
}
