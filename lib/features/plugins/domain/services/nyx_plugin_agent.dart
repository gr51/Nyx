// 在公开生成与 RPC 所有者之上执行有界工具循环，固定工具快照并保留供应商历史。
part of 'nyx_plugin_sdk.dart';

final class NyxAgentLimits {
  NyxAgentLimits({
    this.maxRounds = 8,
    this.maxToolCalls = 32,
    this.parallelism = 4,
    this.timeout = const Duration(minutes: 2),
    this.toolTimeout = const Duration(seconds: 30),
  }) {
    if (maxRounds < 1 ||
        maxRounds > 16 ||
        maxToolCalls < 1 ||
        maxToolCalls > 64 ||
        parallelism < 1 ||
        parallelism > 8 ||
        timeout <= Duration.zero ||
        timeout > const Duration(minutes: 5)) {
      throw ArgumentError('工具循环限额无效');
    }
    _peerTimeout(toolTimeout);
  }
  final int maxRounds;
  final int maxToolCalls;
  final int parallelism;
  final Duration timeout;
  final Duration toolTimeout;
}

enum NyxAgentStopReason { complete, roundLimit, toolLimit, declined }

final class NyxAgentResult {
  NyxAgentResult._({
    required this.result,
    required this.stopReason,
    required this.rounds,
    required this.toolCalls,
    required List<NyxPluginMessage> messages,
  }) : messages = List.unmodifiable(messages);
  final NyxGenerationResult result;
  final NyxAgentStopReason stopReason;
  final int rounds;
  final int toolCalls;

  /// 运行的完整回填历史，不会自动追加到用户聊天或共享资源。
  final List<NyxPluginMessage> messages;
}

final class _AgentToolCall {
  _AgentToolCall(this.id, this.tool, this.arguments);
  final String id;
  final NyxPluginToolInfo tool;
  final Map<String, Object?> arguments;
}

extension NyxPluginToolGeneration on NyxPluginGeneration {
  Future<NyxAgentResult?> runTools(
    NyxRawGenerationRequest request, {
    Iterable<NyxPluginToolInfo>? tools,
    NyxAgentLimits? limits,
  }) async {
    _require();
    if (request.options.tools.isNotEmpty) {
      throw ArgumentError('runTools 从已注册工具生成定义，不接受无执行器的 tools');
    }
    final budget = limits ?? NyxAgentLimits();
    final snapshot = List<NyxPluginToolInfo>.unmodifiable(
      tools ?? _host.tools.list(),
    );
    if (snapshot.length > 32) throw ArgumentError('一次工具循环最多 32 个工具');
    final bindings = <String, NyxPluginToolInfo>{};
    for (final tool in snapshot) {
      _host.tools.resolve(tool.pluginId, tool.serviceId, tool.registrationId);
      if (bindings.containsKey(tool.modelName)) throw ArgumentError('工具选择重复');
      bindings[tool.modelName] = tool;
    }
    // 私有对象仅用于宿主弱引用连接锚点，不接受脚本伪造的连接配置。
    final conversation = Object();
    final operation = _RawGenerationOperation(_access, request, stream: false);
    final timer = Timer(budget.timeout, operation.token.cancel);
    final watch = Stopwatch()..start();
    final messages = <NyxPluginMessage>[...request.messages];
    final ids = <String>{for (final m in messages) m.id};
    final callIds = <String>{
      for (final m in messages) ...[
        if (m.toolCallId != null) m.toolCallId!,
        for (final call in m.toolCalls)
          if (call['id'] is String) call['id'] as String,
      ],
    };
    var sequence = 0;
    var calls = 0;
    NyxGenerationResult? previous;
    String messageId() {
      var id = 'agent-${++sequence}';
      while (!ids.add(id)) {
        id = 'agent-${++sequence}';
      }
      return id;
    }

    void check() {
      operation.check();
      if (operation.token.isCancelled) {
        throw NyxPluginRpcException(
          watch.elapsed >= budget.timeout ? 'agent_timeout' : 'cancelled',
        );
      }
      for (final tool in snapshot) {
        _host.tools.resolve(tool.pluginId, tool.serviceId, tool.registrationId);
      }
    }

    NyxRawGenerationRequest nextRequest() => NyxRawGenerationRequest(
      systemPrompt: request.systemPrompt,
      messages: messages,
      maxTokens: request.maxTokens,
      jsonSchema: request.options.jsonSchema,
      tools: [for (final t in snapshot) t._modelTool],
      toolChoice: request.options.toolChoice,
      cancellationToken: operation.token,
      conversationIdentity: conversation,
      onTextDelta: request.onTextDelta,
      onReasoningDelta: request.onReasoningDelta,
    );
    NyxAgentResult finish(
      NyxGenerationResult result,
      NyxAgentStopReason reason,
      int rounds,
    ) => NyxAgentResult._(
      result: result,
      stopReason: reason,
      rounds: rounds,
      toolCalls: calls,
      messages: messages,
    );
    try {
      check();
      for (var round = 1; round <= budget.maxRounds; round++) {
        check();
        final result = await requestRawDetailed(nextRequest());
        check();
        if (result == null) {
          return previous == null
              ? null
              : finish(previous, NyxAgentStopReason.declined, round - 1);
        }
        previous = result;
        messages.add(
          NyxPluginMessage(
            id: messageId(),
            role: 'assistant',
            text: result.text,
            toolCalls: result.toolCalls,
            providerParts: result.providerParts,
          ),
        );
        NyxPluginChat._validateMessage(messages.last);
        if (messages.fold<int>(
              0,
              (size, m) =>
                  size +
                  jsonEncode(m.toolCalls).length +
                  jsonEncode(m.providerParts).length,
            ) >
            1048576) {
          throw const NyxPluginRpcException('agent_history_limit');
        }
        // 校验本轮历史本身，再执行模型提出的动作。
        nextRequest();
        if (result.toolCalls.isEmpty) {
          return finish(result, NyxAgentStopReason.complete, round);
        }
        if (round == budget.maxRounds) {
          return finish(result, NyxAgentStopReason.roundLimit, round);
        }
        if (calls + result.toolCalls.length > budget.maxToolCalls) {
          return finish(result, NyxAgentStopReason.toolLimit, round);
        }
        // 先校验整批调用再执行任何一个，避免无效后半批导致前半批已产生副作用。
        final batch = <_AgentToolCall>[];
        for (final raw in result.toolCalls) {
          final id = raw['id'];
          final function = raw['function'];
          if (raw['type'] != 'function' ||
              id is! String ||
              id.isEmpty ||
              id.length > 256 ||
              !callIds.add(id) ||
              function is! Map<String, Object?> ||
              function['arguments'] is! String) {
            throw const NyxPluginRpcException('invalid_tool_call');
          }
          final tool = bindings[function['name']];
          if (tool == null) {
            throw const NyxPluginRpcException('tool_unavailable');
          }
          final encoded = function['arguments']! as String;
          if (encoded.length > 16384) {
            throw const NyxPluginRpcException('invalid_tool_call');
          }
          final parsed = _peerJson(jsonDecode(encoded));
          tool.definition.schema.validate(parsed);
          batch.add(_AgentToolCall(id, tool, parsed! as Map<String, Object?>));
        }
        // 留出所有工具结果消息位置；历史太大时不先执行有副作用的动作。
        if (messages.length + batch.length > 1024) {
          throw const NyxPluginRpcException('agent_history_limit');
        }
        final used = messages.fold<int>(
          request.systemPrompt?.length ?? 0,
          (n, m) => n + m.text.length,
        );
        if (used + batch.length * 32768 > 262144) {
          throw const NyxPluginRpcException('agent_history_limit');
        }
        final outputs = List<String?>.filled(batch.length, null);
        Future<void> invoke(int i) async {
          check();
          final call = batch[i];
          final remaining = budget.timeout - watch.elapsed;
          final value = await _host.tools.invoke(
            call.tool,
            call.arguments,
            cancellationToken: operation.token,
            timeout: remaining < budget.toolTimeout
                ? remaining
                : budget.toolTimeout,
          );
          check();
          final encoded = jsonEncode(value);
          if (encoded.length > 32768) {
            throw const NyxPluginRpcException('response_too_large');
          }
          outputs[i] = encoded;
        }

        // 只读段并发、有副作用动作串行，结果仍按模型原始调用顺序回填。
        var offset = 0;
        while (offset < batch.length) {
          check();
          if (!batch[offset].tool.definition.readOnly) {
            await invoke(offset++);
          } else {
            final indices = <int>[];
            while (offset < batch.length &&
                batch[offset].tool.definition.readOnly &&
                indices.length < budget.parallelism) {
              indices.add(offset++);
            }
            await Future.wait(indices.map(invoke), eagerError: true);
          }
        }
        for (var i = 0; i < batch.length; i++) {
          final call = batch[i];
          messages.add(
            NyxPluginMessage(
              id: messageId(),
              role: 'user',
              text: outputs[i]!,
              toolCallId: call.id,
              toolName: call.tool.modelName,
            ),
          );
        }
        calls += batch.length;
      }
      throw StateError('工具循环未返回终态');
    } on Object {
      _access._check();
      if (operation.token.isCancelled) {
        throw NyxPluginRpcException(
          watch.elapsed >= budget.timeout ? 'agent_timeout' : 'cancelled',
        );
      }
      rethrow;
    } finally {
      timer.cancel();
      watch.stop();
      operation.dispose(cancel: true);
    }
  }
}
