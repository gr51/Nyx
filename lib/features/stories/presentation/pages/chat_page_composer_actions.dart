// 聊天页规则入口、图片附件选择与输入区快捷动作菜单。
part of 'chat_page.dart';

extension _ChatPageComposerActions on _ChatPageState {
  void _openSessionRules() {
    final sessionId = _model?.sessionId;
    final repo = widget.ruleRepository;
    if (sessionId == null || repo == null) return;
    Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => RulesPage(sessionId: sessionId, repository: repo),
      ),
    );
  }

  Future<void> _pickChatImage() async {
    final model = _model;
    final sessionId = model?.sessionId;
    if (_pickingImage || model == null || sessionId == null || !model.canSend) {
      return;
    }
    if (model.draftImages.length >= ChatImageAttachment.maxPerMessage) {
      showNyxNotice(
        context,
        NyxStrings.tr(context, '最多添加 4 张图片', 'Up to 4 images can be attached'),
        isError: true,
      );
      return;
    }
    final token = model.captureSettings();
    _pickingImage = true;
    try {
      final pick =
          widget.pickImageFile ?? const AndroidLocalDocumentAdapter().pickFile;
      final file = await pick(
        extensions: const ['jpg', 'jpeg', 'png', 'webp'],
        maxBytes: ChatImageAttachment.maxSourceBytes,
      );
      if (file == null ||
          !mounted ||
          token == null ||
          !model.isSettingsCurrent(token)) {
        return;
      }
      final image = await widget.imageRepository.prepare(file.bytes);
      if (!mounted || !model.isSettingsCurrent(token)) return;
      if (!model.addDraftImage(image, expectedSessionId: sessionId)) {
        showNyxNotice(
          context,
          NyxStrings.tr(
            context,
            '暂时无法添加图片，请稍后重试',
            'Could not attach image. Please try again.',
          ),
          isError: true,
        );
      }
    } on LocalDocumentTooLarge {
      if (mounted && model.sessionId == sessionId) {
        showNyxNotice(
          context,
          NyxStrings.tr(context, '图片过大', 'Image is too large'),
          isError: true,
        );
      }
    } on ChatFailure catch (failure) {
      if (mounted && model.sessionId == sessionId) {
        showNyxNotice(
          context,
          failure.kind == ChatFailureKind.imageTooLarge
              ? NyxStrings.tr(context, '图片过大', 'Image is too large')
              : NyxStrings.tr(context, '图片无法读取', 'Could not read image'),
          isError: true,
        );
      }
    } catch (_) {
      if (mounted && model.sessionId == sessionId) {
        showNyxNotice(
          context,
          NyxStrings.tr(
            context,
            '图片无法读取，请重新选择',
            'Could not read image. Please choose another.',
          ),
          isError: true,
        );
      }
    } finally {
      _pickingImage = false;
    }
  }

  Future<void> _openComposerActions(BuildContext context) async {
    final model = _model;
    if (model == null) {
      widget.onOpenComposerActions?.call();
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        showDragHandle: true,
        builder: (_) => const ChatActionSheet(),
      );
      return;
    }
    final token = model.captureSettings();
    if (token == null) return;
    final defaults = _appearanceDefaults;
    final initialAppearance = model.currentSession!.appearanceOverrides;
    int? pendingFocusCursor;
    void scheduleDraftFocus(int cursor) {
      pendingFocusCursor = cursor;
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _focusDraftWithCursor(cursor),
      );
    }

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => ListenableBuilder(
        listenable: model,
        builder: (context, _) {
          final current = model.isSettingsCurrent(token);
          return ChatAppearanceScope(
            overrides: current
                ? model.currentSession!.appearanceOverrides
                : initialAppearance,
            defaults: defaults,
            child: current
                ? ChatActionSheet(
                    repository: model.resources,
                    enabledQuickPhraseIds:
                        model.currentSession!.resources.quickPhraseIds,
                    onInsertQuickPhrase: (id) async {
                      final inserted = await ChatQuickPhraseDraftActions.insert(
                        model: model,
                        token: token,
                        controller: _draft,
                        phraseId: id,
                      );
                      if (inserted) {
                        final cursor = _draft.selection.isValid
                            ? _draft.selection.baseOffset
                            : _draft.text.length;
                        scheduleDraftFocus(cursor);
                      }
                      return inserted;
                    },
                    onOpenQuickPhrases: () => _openSessionResource(
                      ResourceKind.quickPhrase,
                      NyxStrings.tr(context, '快捷短语', 'Quick phrases'),
                      widget.onOpenQuickPhrases,
                    ),
                    onAttachImage: model.canSend ? _pickChatImage : null,
                    onInsertAction: _ready && !model.isCurrentSessionDeleting
                        ? () =>
                              scheduleDraftFocus(_insertDraftWrapper('*', '*'))
                        : null,
                    onInsertDialogue: _ready && !model.isCurrentSessionDeleting
                        ? () =>
                              scheduleDraftFocus(_insertDraftWrapper('「', '」'))
                        : null,
                    onContinue: model.canContinueLast
                        ? model.continueLast
                        : null,
                    onImpersonate: model.canImpersonate
                        ? model.impersonate
                        : null,
                  )
                : Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      NyxStrings.tr(context, '会话已切换', 'Session switched'),
                    ),
                  ),
          );
        },
      ),
    );
    final cursor = pendingFocusCursor;
    if (cursor != null) {
      _focusDraftWithCursor(cursor);
    }
  }
}
