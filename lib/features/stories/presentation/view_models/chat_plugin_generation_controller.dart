// 协调会话插件的逐次模型授权，确认面只提供前台准入与操作反馈，不拥有脚本执行。
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:nyx/core/platform/plugin_generation_request.dart';
import 'package:nyx/features/plugins/domain/repositories/plugin_session_state_repository.dart';
import 'package:nyx/features/plugins/domain/services/plugin_session_policy_evaluator.dart';

import '../../domain/models/chat_failure.dart';
import '../../domain/models/chat_message.dart';
import '../../domain/models/chat_plugin_grant.dart';
import '../../domain/services/chat_session_read_source.dart';
import '../../domain/use_cases/chat_plugin_generation_operation.dart';
import 'chat_session_settings_token.dart';
import 'chat_view_model.dart';

final class ChatPluginGenerationSurface {
  const ChatPluginGenerationSurface({
    required this.isCurrent,
    required this.onFailure,
  });

  final bool Function() isCurrent;
  final void Function(String) onFailure;
}

final class ChatPluginGenerationConsent {
  ChatPluginGenerationConsent(this.name, this.request, this.isCurrent);

  final String name;
  final PluginGenerationRequest request;
  final bool Function() isCurrent;
  final decision = Completer<bool>();
  bool cancelled = false;

  void resolve(bool approve) {
    if (!decision.isCompleted) decision.complete(approve);
  }

  void cancel() {
    cancelled = true;
    resolve(false);
  }
}

final class ChatPluginGenerationController extends ChangeNotifier {
  ChatPluginGenerationController({
    required this.model,
    required this.readSessionLease,
  });

  final ChatViewModel model;
  final ChatSessionReadLease? Function() readSessionLease;
  ChatPluginGenerationSurface? _surface;
  ChatPluginGenerationConsent? _consent;
  ChatPluginGenerationConsent? get consent => _consent;
  bool Function()? _activeGenerationCurrent;
  VoidCallback? _cancelActiveGeneration;
  bool _disposed = false;

  void attachSurface(ChatPluginGenerationSurface surface) {
    if (_disposed || identical(_surface, surface)) return;
    cancel();
    _surface = surface;
  }

  void detachSurface(ChatPluginGenerationSurface surface) {
    if (!identical(_surface, surface)) return;
    _surface = null;
    cancel();
  }

  void cancel() {
    _consent?.cancel();
    _cancelActiveGeneration?.call();
    _cancelActiveGeneration = null;
    _activeGenerationCurrent = null;
    if (_consent != null) {
      _consent = null;
      if (!_disposed) notifyListeners();
    }
  }

  void checkCurrent() {
    if (_activeGenerationCurrent?.call() == false ||
        (_consent != null && model.busy)) {
      cancel();
    }
  }

  Future<String> generate(
    PluginGenerationRequest request, {
    required ChatSessionSettingsToken token,
    required ChatPluginGrant grant,
    required String name,
  }) async {
    final revision = model.currentSession?.revision;
    final readLease = readSessionLease();
    final policy = model.pluginGenerationPolicy;
    final surface = _surface;
    var finished = false;
    bool readLeaseCurrent() {
      try {
        return readLease != null &&
            identical(readSessionLease()?.activation, readLease.activation) &&
            readLease.isCurrent;
      } catch (_) {
        return false;
      }
    }

    bool current() =>
        !finished &&
        policy != null &&
        model.pluginGenerationPolicy?.sameSnapshot(policy) == true &&
        !_disposed &&
        readLeaseCurrent() &&
        surface != null &&
        identical(_surface, surface) &&
        surface.isCurrent() &&
        request.isCurrent() &&
        model.currentSession?.revision == revision &&
        model.isPluginGrantActive(token, grant);
    if (revision == null ||
        !current() ||
        _consent != null ||
        _activeGenerationCurrent?.call() == true ||
        !model.canStartPluginGeneration(token, grant)) {
      throw PlatformException(code: 'generation_unavailable');
    }
    final consent = ChatPluginGenerationConsent(name, request, current);
    _activeGenerationCurrent = current;
    ChatPluginGenerationOperation? operation;
    PluginGenerationAuthorization? authorization;
    _cancelActiveGeneration = () {
      consent.cancel();
      authorization?.close();
      operation?.cancel();
    };
    unawaited(
      request.cancelled.then((_) {
        if (finished) return;
        finished = true;
        consent.cancel();
        if (!_disposed && identical(_consent, consent)) {
          _consent = null;
          notifyListeners();
        }
        authorization?.close();
        operation?.cancel();
      }),
    );
    try {
      try {
        authorization = await const PluginSessionPolicyEvaluator()
            .authorizeGeneration(
              scope: PluginStateScope(
                sessionId: token.sessionId,
                pluginId: grant.id,
                digest: grant.digest,
              ),
              readPolicy: () => model.pluginGenerationPolicy,
              isCurrent: current,
              confirm: () {
                _consent = consent;
                notifyListeners();
                return consent.decision.future;
              },
            );
      } on PluginGenerationPolicyException catch (failure) {
        final code =
            consent.cancelled ||
                failure.issue == PluginGenerationPolicyIssue.stale
            ? 'generation_cancelled'
            : switch (failure.issue) {
                PluginGenerationPolicyIssue.declined ||
                PluginGenerationPolicyIssue.disabled => 'generation_denied',
                PluginGenerationPolicyIssue.unavailable =>
                  'generation_unavailable',
                PluginGenerationPolicyIssue.stale => 'generation_cancelled',
              };
        throw PlatformException(code: code);
      } finally {
        if (!_disposed && identical(_consent, consent)) {
          _consent = null;
          notifyListeners();
        }
      }

      if (!current()) throw PlatformException(code: 'generation_cancelled');
      final raw = request.spec.rawPrompts;
      operation = model.startPluginGeneration(
        authorization: authorization,
        token: token,
        grant: grant,
        expectedRevision: revision,
        input: request.spec.userInput,
        rawMessages: raw
            ?.map(
              (prompt) => ChatMessage(
                role: ChatMessageRole.values.byName(prompt.role),
                content: prompt.content,
              ),
            )
            .toList(growable: false),
        isRendererCurrent: current,
        onDelta: request.spec.stream ? request.publishDelta : null,
      );
      final running = operation;
      if (running == null) {
        throw PlatformException(code: 'generation_unavailable');
      }
      final text = await running.result;
      if (!current()) throw PlatformException(code: 'generation_cancelled');
      return text;
    } on ChatFailure catch (failure) {
      if (failure.kind == ChatFailureKind.interrupted || !current()) {
        throw PlatformException(code: 'generation_cancelled');
      }
      final text = switch (failure.kind) {
        ChatFailureKind.notConfigured => '请先为当前会话选择模型。',
        ChatFailureKind.requestTooLarge => '提示词超过模型上下文限制，请缩短后重试。',
        ChatFailureKind.resourcesUnavailable ||
        ChatFailureKind.resourcesChanged ||
        ChatFailureKind.resourceProcessing => '无法使用会话资源，请检查右栏设置后重试。',
        _ => '插件生成失败，请检查模型连接后重试。',
      };
      surface?.onFailure(text);
      throw PlatformException(code: failure.kind.name);
    } finally {
      finished = true;
      operation = null;
      authorization?.close();
      if (identical(_activeGenerationCurrent, current)) {
        _activeGenerationCurrent = null;
        _cancelActiveGeneration = null;
      }
    }
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    cancel();
    _surface = null;
    super.dispose();
  }
}
