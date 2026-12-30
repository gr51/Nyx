// 提示词注入、消息增删改与候选切换，以及原始文本/结构化生成流转。
part of 'chat_native_plugin_host.dart';

extension ChatNativePluginMessages on ChatNativePluginHost {
  Future<void> _hostInjectPrompt(
    NyxPluginAccess access,
    NyxPromptInjection injection,
  ) async {
    _require(access, 'prompt.write');
    promptInjectionLedger.inject(access, injection);
    _observePromptLease(access);
    model.invalidateNativePluginInputs();
  }

  Future<void> _hostUninjectPrompt(NyxPluginAccess access, String key) async {
    _require(access, 'prompt.write');
    if (promptInjectionLedger.uninject(access, key)) {
      model.invalidateNativePluginInputs();
    }
  }

  List<NyxPromptInjection> _hostActivePromptInjections({
    bool includeEphemeral = true,
  }) => isCurrent
      ? promptInjectionLedger.activeInjections(
          includeEphemeral: includeEphemeral,
        )
      : const [];

  void _observePromptLease(NyxPluginAccess access) {
    if (!_promptLeases.add(access)) return;
    unawaited(
      access.revoked.then((_) {
        if (promptInjectionLedger.revoke(access) && isCurrent) {
          model.invalidateNativePluginInputs();
        }
      }),
    );
  }

  Future<NyxPluginMessage> _hostInsertMessage(
    NyxPluginAccess access,
    NyxPluginMessage message, {
    int? beforeIndex,
  }) async {
    _require(access, 'chat.write');
    final result = await model.insertNativeMessage(
      sessionId,
      message,
      beforeIndex: beforeIndex,
      isCurrent: () {
        _check(access);
        return isCurrent;
      },
    );
    _check(access);
    return result;
  }

  Future<NyxPluginMessage> _hostUpdateMessage(
    NyxPluginAccess access,
    String messageId,
    NyxPluginMessage message,
  ) async {
    _require(access, 'chat.write');
    final result = await model.updateNativeMessage(
      sessionId,
      messageId,
      message,
      isCurrent: () {
        _check(access);
        return isCurrent;
      },
    );
    _check(access);
    return result;
  }

  Future<void> _hostDeleteMessage(
    NyxPluginAccess access,
    String messageId,
  ) async {
    _require(access, 'chat.write');
    await model.deleteNativeMessage(
      sessionId,
      messageId,
      isCurrent: () {
        _check(access);
        return isCurrent;
      },
    );
    _check(access);
  }

  Future<void> _hostSetMessageHidden(
    NyxPluginAccess access,
    String messageId,
    bool hidden,
  ) async {
    _require(access, 'chat.write');
    await model.setNativeMessageHidden(
      sessionId,
      messageId,
      hidden,
      isCurrent: () {
        _check(access);
        return isCurrent;
      },
    );
    _check(access);
  }

  Future<void> _hostSelectSwipe(
    NyxPluginAccess access,
    String messageId,
    int swipeIndex,
  ) async {
    _require(access, 'chat.write');
    await model.selectNativeSwipe(
      sessionId,
      messageId,
      swipeIndex,
      isCurrent: () {
        _check(access);
        return isCurrent;
      },
    );
    _check(access);
  }

  Future<void> _hostAddSwipe(
    NyxPluginAccess access,
    String messageId,
    String text,
  ) async {
    _require(access, 'chat.write');
    await model.addNativeSwipe(
      sessionId,
      messageId,
      text,
      isCurrent: () {
        _check(access);
        return isCurrent;
      },
    );
    _check(access);
  }

  Future<String?> _hostRequestRaw(
    NyxPluginAccess access,
    NyxRawGenerationRequest request,
  ) async {
    _require(access, 'chat.generate');
    final result = await streamRaw(access, request).join();
    _check(access);
    return result;
  }

  Future<NyxGenerationResult?> _hostRequestRawDetailed(
    NyxPluginAccess access,
    NyxRawGenerationRequest request,
  ) async {
    _require(access, 'chat.generate');
    final lease = _openGeneration(access, raw: request);
    lease.cancelOperation = request.cancellationToken?.cancel;
    try {
      final authorization = await _authorizeGeneration(
        access,
        token: lease.token,
        revision: lease.revision,
        requestCurrent: () => lease.isCurrent,
        confirm: () => _confirmRawGeneration(access, request, lease),
      );
      lease.authorization = authorization;
      lease.requireCurrent();
      lease.started = true;
      final text = StringBuffer();
      final reasoning = StringBuffer();
      Future<void> observe(
        FutureOr<void> Function(String)? callback,
        String delta,
      ) async {
        if (callback == null) return;
        await Future.any<void>([
          Future<void>.sync(() => callback(delta)),
          lease.cancelled,
        ]);
        lease.requireCurrent();
      }

      ChatCompleted? completed;
      await for (final event in model.streamNativeRawDetailed(
        sessionId,
        request,
        authorization: authorization,
        token: lease.token,
        isCurrent: () => lease.isCurrent,
        revoked: access.revoked,
      )) {
        lease.requireCurrent();
        switch (event) {
          case ChatTextDelta(text: final chunk):
            text.write(chunk);
            await observe(request.onTextDelta, chunk);
          case ChatReasoningDelta(text: final thought):
            reasoning.write(thought);
            await observe(request.onReasoningDelta, thought);
          case ChatCompleted():
            completed = event;
        }
      }
      lease.requireCurrent();
      final finish = completed;
      if (finish == null) throw StateError('原始生成未完成');
      final content = text.toString();
      Object? decoded;
      if (request.options.jsonSchema != null &&
          finish.reason == ChatFinishReason.stop &&
          finish.toolCalls.isEmpty) {
        try {
          decoded = jsonDecode(content);
        } on FormatException {
          throw const ChatFailure(ChatFailureKind.invalidResponse);
        }
      }
      return NyxGenerationResult(
        text: content,
        reasoning: reasoning.toString(),
        toolCalls: finish.toolCalls,
        providerParts: finish.providerParts,
        finishReason: switch (finish.reason) {
          ChatFinishReason.stop => finish.providerFinishReason ?? 'stop',
          ChatFinishReason.length => 'length',
          ChatFinishReason.contentFilter => 'content_filter',
        },
        json: decoded,
      );
    } on PluginGenerationPolicyException catch (error) {
      if (error.issue == PluginGenerationPolicyIssue.declined) return null;
      rethrow;
    } finally {
      lease.dispose();
    }
  }

  Future<bool> _confirmRawGeneration(
    NyxPluginAccess access,
    NyxRawGenerationRequest request,
    _ChatNativeGenerationLease lease,
  ) async {
    final preview = [
      if (request.systemPrompt != null &&
          request.systemPrompt!.trim().isNotEmpty)
        '系统：\n${request.systemPrompt!.trim()}',
      for (final message in request.messages)
        '${message.role}：\n${message.text}',
      if (!request.options.isEmpty)
        '生成格式与工具：\n${jsonEncode(request.options.toRequestBody())}',
    ].join('\n\n');
    final approved = await _present<bool>(
      access,
      DialogRoute<bool>(
        context: _context(),
        builder: (context) => AlertDialog(
          title: const Text('允许本次原生生成？'),
          content: SingleChildScrollView(child: Text('仅发送以下内容：\n\n$preview')),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('生成'),
            ),
          ],
        ),
      ),
      cancelled: lease.cancelled,
    );
    _check(access);
    return approved == true;
  }

  Stream<String> _hostStreamRaw(
    NyxPluginAccess access,
    NyxRawGenerationRequest request,
  ) {
    _require(access, 'chat.generate');
    late final StreamController<String> controller;
    StreamSubscription<String>? subscription;
    _ChatNativeGenerationLease? lease;
    var stopped = false;

    Future<void> run() async {
      try {
        final activeLease = _openGeneration(access, raw: request);
        lease = activeLease;
        activeLease.cancelOperation = request.cancellationToken?.cancel;
        final authorization = await _authorizeGeneration(
          access,
          token: activeLease.token,
          revision: activeLease.revision,
          requestCurrent: () => activeLease.isCurrent,
          confirm: () => _confirmRawGeneration(access, request, activeLease),
        );
        activeLease.authorization = authorization;
        activeLease.requireCurrent();
        activeLease.started = true;
        final source = model.streamNativeRaw(
          sessionId,
          request,
          authorization: authorization,
          token: activeLease.token,
          isCurrent: () => activeLease.isCurrent,
          revoked: access.revoked,
        );
        subscription = source.listen(
          (chunk) {
            if (stopped) return;
            try {
              activeLease.requireCurrent();
              controller.add(chunk);
            } catch (error, stack) {
              stopped = true;
              controller.addError(error, stack);
              unawaited(controller.close());
              unawaited(subscription?.cancel());
              activeLease.dispose();
            }
          },
          onError: (Object error, StackTrace stack) {
            if (stopped) return;
            stopped = true;
            controller.addError(error, stack);
            unawaited(controller.close());
            activeLease.dispose();
          },
          onDone: () {
            if (stopped) return;
            try {
              activeLease.requireCurrent();
              stopped = true;
              unawaited(controller.close());
            } catch (error, stack) {
              stopped = true;
              controller.addError(error, stack);
              unawaited(controller.close());
            } finally {
              activeLease.dispose();
            }
          },
        );
        if (stopped) unawaited(subscription?.cancel());
        if (controller.isPaused) subscription?.pause();
      } on PluginGenerationPolicyException catch (error, stack) {
        if (!stopped) {
          stopped = true;
          if (error.issue != PluginGenerationPolicyIssue.declined) {
            controller.addError(error, stack);
          }
          unawaited(controller.close());
        }
        lease?.dispose();
      } catch (error, stack) {
        if (!stopped) {
          stopped = true;
          controller.addError(error, stack);
          unawaited(controller.close());
        }
        lease?.dispose();
      }
    }

    controller = StreamController<String>(
      onListen: () => unawaited(run()),
      onPause: () => subscription?.pause(),
      onResume: () => subscription?.resume(),
      sync: true,
      onCancel: () async {
        stopped = true;
        lease?.dispose(cancel: true);
        await subscription?.cancel();
      },
    );
    return controller.stream;
  }
}

mixin _ChatNativePluginMessagePortsMixin on _ChatNativePluginHostBase {
  ChatNativePluginHost get _h => this as ChatNativePluginHost;

  Future<void> injectPrompt(
    NyxPluginAccess access,
    NyxPromptInjection injection,
  ) => _h._hostInjectPrompt(access, injection);

  Future<void> uninjectPrompt(NyxPluginAccess access, String key) =>
      _h._hostUninjectPrompt(access, key);

  List<NyxPromptInjection> activePromptInjections({
    bool includeEphemeral = true,
  }) => _h._hostActivePromptInjections(includeEphemeral: includeEphemeral);

  Future<NyxPluginMessage> insertMessage(
    NyxPluginAccess access,
    NyxPluginMessage message, {
    int? beforeIndex,
  }) => _h._hostInsertMessage(access, message, beforeIndex: beforeIndex);

  Future<NyxPluginMessage> updateMessage(
    NyxPluginAccess access,
    String messageId,
    NyxPluginMessage message,
  ) => _h._hostUpdateMessage(access, messageId, message);

  Future<void> deleteMessage(NyxPluginAccess access, String messageId) =>
      _h._hostDeleteMessage(access, messageId);

  Future<void> setMessageHidden(
    NyxPluginAccess access,
    String messageId,
    bool hidden,
  ) => _h._hostSetMessageHidden(access, messageId, hidden);

  Future<void> selectSwipe(
    NyxPluginAccess access,
    String messageId,
    int swipeIndex,
  ) => _h._hostSelectSwipe(access, messageId, swipeIndex);

  Future<void> addSwipe(
    NyxPluginAccess access,
    String messageId,
    String text,
  ) => _h._hostAddSwipe(access, messageId, text);

  Future<String?> requestRaw(
    NyxPluginAccess access,
    NyxRawGenerationRequest request,
  ) => _h._hostRequestRaw(access, request);

  Future<NyxGenerationResult?> requestRawDetailed(
    NyxPluginAccess access,
    NyxRawGenerationRequest request,
  ) => _h._hostRequestRawDetailed(access, request);

  Stream<String> streamRaw(
    NyxPluginAccess access,
    NyxRawGenerationRequest request,
  ) => _h._hostStreamRaw(access, request);
}
