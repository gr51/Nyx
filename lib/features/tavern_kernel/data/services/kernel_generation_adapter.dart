// 在公开 TH 形状与严格内部 DTO 之间转换提示词，并隔离宿主注入身份。
import 'dart:math';

import 'package:nyx/features/stories/domain/models/chat_failure.dart';
import 'package:nyx/features/stories/domain/models/chat_generation_request.dart';
import 'package:nyx/features/stories/domain/models/chat_message.dart';
import 'package:nyx/features/stories/domain/services/chat_generation_prompt_planner.dart';

import 'kernel_generation_dispatcher.dart';

final class KernelGenerationAdapter {
  KernelGenerationAdapter({required this.dispatcher});

  final KernelGenerationDispatcher dispatcher;
  final Random _random = Random.secure();
  final Map<String, String> _publicInjectionIds = {};

  /// Owned transport only: one adapter/dispatcher for each immutable frame grant.
  /// start/startRaw return a host ID; result returns String?; mutation calls
  /// acknowledge with bool. Public injectPrompts itself is synchronous in JS.
  /// Wire methods and exact parameter maps:
  /// - tavern.generation.start / startRaw: {config: publicConfig}
  /// - tavern.generation.result / stop: {generationId: hostGeneratedId}
  /// - tavern.generation.injectPrompts: {prompts: publicPrompts, once: bool}
  /// - tavern.generation.uninjectPrompts: {id: publicPromptId}
  /// Only start methods use onEvent. These are internal ordered packets;
  /// send them to this frame's JS callback, never the public event bus directly.
  Future<Object?> invoke(String method, Map<String, Object?> params, {
    void Function(Map<String, Object?> event)? onEvent,
  }) async {
    try {
      switch (method) {
        case 'tavern.generation.start':
          return dispatcher.start(_config(params), onEvent: onEvent);
        case 'tavern.generation.startRaw':
          return dispatcher.startRaw(_config(params), onEvent: onEvent);
        case 'tavern.generation.result':
          return await dispatcher.result(_string(_object(params, const {'generationId'})['generationId']));
        case 'tavern.generation.stop':
          return dispatcher.stop(_string(_object(params, const {'generationId'})['generationId']));
        case 'tavern.generation.injectPrompts':
          return _inject(_object(params, const {'prompts', 'once'}));
        case 'tavern.generation.uninjectPrompts':
          final id = _publicId(_object(params, const {'id'})['id']);
          _pruneInjectionIds();
          final ownedId = _publicInjectionIds[id];
          if (ownedId == null) {
            // A consumed one-shot prompt is already absent from the registry.
            // Public uninject is idempotent, so report successful no-op.
            return true;
          }
          final removed = dispatcher.uninject(dispatcher.targetTurnId, ownedId);
          _publicInjectionIds.remove(id);
          return removed || !dispatcher.registeredInjectionIds.contains(ownedId);
        default:
          throw const ChatFailure(ChatFailureKind.request);
      }
    } on ChatFailure {
      rethrow;
    } catch (_) {
      throw const ChatFailure(ChatFailureKind.request);
    }
  }

  void dispose() {
    _publicInjectionIds.clear();
    dispatcher.dispose();
  }

  void _pruneInjectionIds() {
    final liveIds = dispatcher.registeredInjectionIds;
    _publicInjectionIds.removeWhere((_, owned) => !liveIds.contains(owned));
  }

  bool _inject(Map<String, Object?> input) {
    final rawPrompts = _list(input['prompts']);
    final once = input['once'];
    if (once is! bool) {
      throw const ChatFailure(ChatFailureKind.request);
    }
    _pruneInjectionIds();
    final pendingIds = <String, String>{};
    final prompts = <ChatPromptInjection>[];
    for (final raw in rawPrompts) {
      if (raw is! Map<String, Object?>) {
        throw const ChatFailure(ChatFailureKind.request);
      }
      final publicId = _publicId(raw['id']);
      if (pendingIds.containsKey(publicId)) {
        throw const ChatFailure(ChatFailureKind.request);
      }
      // Stable owned IDs allow atomic replacement without orphaning old prompts.
      final ownedId = _publicInjectionIds[publicId] ?? _newPromptId();
      final adapted = _adaptInjection(raw, id: ownedId, registered: true);
      final injection = ChatPromptInjection(
        id: ownedId,
        role: switch (adapted['role']) {
          'system' => ChatMessageRole.system,
          'user' => ChatMessageRole.user,
          'assistant' => ChatMessageRole.assistant,
          _ => throw const ChatFailure(ChatFailureKind.request),
        },
        content: _string(adapted['content']),
        depth: adapted['depth'] as int,
        once: once,
      );
      ChatGenerationPromptPlanner.validateInjection(injection);
      prompts.add(injection);
      pendingIds[publicId] = ownedId;
    }
    if ({..._publicInjectionIds.keys, ...pendingIds.keys}.length > ChatGenerationRequest.maxItems) {
      throw const ChatFailure(ChatFailureKind.requestTooLarge);
    }
    dispatcher.injectPrompts(dispatcher.targetTurnId, prompts);
    _publicInjectionIds.addAll(pendingIds);
    return true;
  }

  Map<String, Object?> _config(Map<String, Object?> params) {
    final value = _object(params, const {'config'})['config'];
    if (value is! Map<String, Object?> || !const {
      'user_input', 'should_stream', 'should_silence', 'ordered_prompts',
      'overrides', 'injects', 'custom_api',
    }.containsAll(value.keys)) {
      throw const ChatFailure(ChatFailureKind.request);
    }
    if (value.containsKey('user_input')) {
      ChatGenerationPromptPlanner.contentBytes(_string(value['user_input']));
    }
    // Public Overrides describes preset/world-book fields. The internal DTO's
    // ID-to-content map is a different contract and must not be exposed as TH.
    if (value.containsKey('overrides')) {
      final overrides = value['overrides'];
      if (overrides is! Map<String, Object?> || overrides.isNotEmpty) {
        throw const ChatFailure(ChatFailureKind.request);
      }
    }
    if (value.containsKey('custom_api')) {
      final api = value['custom_api'];
      if (api is! Map<String, Object?> || !const {
        'temperature', 'top_p', 'frequency_penalty', 'presence_penalty', 'max_tokens',
      }.containsAll(api.keys) || api.values.any((value) => value is! num || !value.isFinite)) {
        throw const ChatFailure(ChatFailureKind.request);
      }
    }
    final result = Map<String, Object?>.of(value);
    if (value.containsKey('ordered_prompts')) {
      final ordered = _list(value['ordered_prompts']);
      if (value.containsKey('user_input') && !ordered.contains('user_input')) {
        throw const ChatFailure(ChatFailureKind.request);
      }
      final prompts = <Map<String, Object?>>[];
      for (final prompt in ordered) {
        if (prompt == 'user_input') {
          final input = _string(value['user_input']);
          prompts.add({'id': _newPromptId(), 'role': 'user', 'content': input});
        } else if (prompt is Map<String, Object?> &&
            prompt.length == 2 && prompt.containsKey('role') && prompt.containsKey('content')) {
          prompts.add({'id': _newPromptId(), 'role': prompt['role'], 'content': prompt['content']});
        } else {
          // chat_history needs history separate from the host's assembled
          // preset. Keep raw's original no-history subset until that exists.
          throw const ChatFailure(ChatFailureKind.request);
        }
      }
      result['ordered_prompts'] = prompts;
      result.remove('user_input');
    }
    if (value.containsKey('injects')) {
      result['injects'] = [
        for (final injection in _list(value['injects']))
          _adaptInjection(injection, id: _newPromptId(), registered: false),
      ];
    }
    return result;
  }

  Map<String, Object?> _adaptInjection(Object? value, {
    required String id,
    required bool registered,
  }) {
    final required = {'role', 'content', 'position', if (registered) 'id'};
    if (value is! Map<String, Object?> || !value.keys.toSet().containsAll(required) ||
        !{...required, 'depth'}.containsAll(value.keys) || value['position'] != 'in_chat') {
      // filter, should_scan, none and private DTO fields fail explicitly.
      throw const ChatFailure(ChatFailureKind.request);
    }
    final depth = value.containsKey('depth') ? value['depth'] : 0;
    if (depth is! int || depth < 0 || depth > ChatGenerationPromptPlanner.maxDepth) {
      throw const ChatFailure(ChatFailureKind.request);
    }
    return {
      'id': id, 'role': value['role'], 'content': value['content'],
      'position': 'at_depth', 'depth': depth,
    };
  }

  String _newPromptId() => 'host:${List.generate(
    24, (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join()}';

  static List<Object?> _list(Object? value) {
    if (value is! List<Object?>) {
      throw const ChatFailure(ChatFailureKind.request);
    }
    if (value.length > ChatGenerationRequest.maxItems) {
      throw const ChatFailure(ChatFailureKind.requestTooLarge);
    }
    return value;
  }

  static Map<String, Object?> _object(Object? input, Set<String> keys) {
    if (input is! Map<String, Object?> || input.length != keys.length || !keys.containsAll(input.keys)) {
      throw const ChatFailure(ChatFailureKind.request);
    }
    return input;
  }

  static String _publicId(Object? value) {
    final id = _string(value);
    if (id.isEmpty || id.length > ChatGenerationPromptPlanner.maxIdLength) {
      throw const ChatFailure(ChatFailureKind.request);
    }
    return id;
  }

  static String _string(Object? input) {
    if (input is! String) {
      throw const ChatFailure(ChatFailureKind.request);
    }
    return input;
  }
}
