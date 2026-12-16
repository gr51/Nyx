// 实现确定性原生规则引擎：安全求值规则、事件幂等、变量钳制及提示词贡献。
import 'dart:convert';

import '../models/rule_definition.dart';
import '../models/rule_prompt_contribution.dart';
import '../models/variable_schema.dart';

/// 规则执行时的输入上下文。
final class RuleExecutionContext {
  const RuleExecutionContext({
    this.variables = const {},
    this.messageText = '',
    this.swipeIndex = 0,
    this.eventPayload = const {},
    this.totalPromptBudget,
    this.emittedOnceIds = const {},
    this.messageId,
    this.eventId,
    this.processedEventKeys = const {},
  });

  final Map<String, Object?> variables;
  final String messageText;
  final int swipeIndex;
  final Map<String, Object?> eventPayload;
  final int? totalPromptBudget;
  final Set<String> emittedOnceIds;
  final String? messageId;
  final String? eventId;
  final Set<String> processedEventKeys;
}

/// 规则动作的拒绝原因，适合展示、日志和工作流验收。
final class RuleDiagnostic {
  const RuleDiagnostic({
    required this.code,
    required this.ruleId,
    required this.target,
    required this.message,
  });

  final String code;
  final String ruleId;
  final String? target;
  final String message;
}

/// 规则触发的生成意图，由调用方决定是否和如何发出实际请求。
final class RuleGenerationRequest {
  const RuleGenerationRequest({
    required this.ruleId,
    required this.prompt,
    required this.mode,
    this.stream = false,
    this.output = RuleGenerationOutput.text,
    this.jsonSchema,
  });

  final String ruleId;
  final String prompt;
  final RuleGenerationMode mode;
  final bool stream;
  final RuleGenerationOutput output;
  final Map<String, Object?>? jsonSchema;
}

/// 规则触发的输出文本改写（字面量替换或整段替换，线性时间无正则回溯）。
final class RuleOutputRewrite {
  const RuleOutputRewrite({
    required this.ruleId,
    this.find,
    required this.replacement,
  });

  final String ruleId;
  final String? find;
  final String replacement;
}

/// 规则触发的追加消息（仅允许 system/assistant/user 角色，受单次求值条数上限约束）。
final class RuleInsertedMessage {
  const RuleInsertedMessage({
    required this.ruleId,
    required this.role,
    required this.content,
  });

  final String ruleId;
  final String role;
  final String content;
}

/// 规则引擎单次执行的确定性结果。
final class RuleExecutionResult {
  const RuleExecutionResult({
    required this.variables,
    required this.promptContributions,
    required this.notices,
    required this.generationRequests,
    required this.matchedRuleIds,
    required this.newlyEmittedOnceIds,
    this.diagnostics = const [],
    this.eventKey,
    this.duplicateEvent = false,
    this.processedEventKeys = const {},
    this.blockedSendReason,
    this.outputRewrites = const [],
    this.insertedMessages = const [],
  });

  final Map<String, Object?> variables;
  final List<RulePromptContribution> promptContributions;
  final List<String> notices;
  final List<RuleGenerationRequest> generationRequests;
  final List<String> matchedRuleIds;
  final Set<String> newlyEmittedOnceIds;
  final List<RuleDiagnostic> diagnostics;
  final String? eventKey;
  final bool duplicateEvent;
  final Set<String> processedEventKeys;
  final String? blockedSendReason;
  final List<RuleOutputRewrite> outputRewrites;
  final List<RuleInsertedMessage> insertedMessages;
}

/// 确定性原生规则求值器。
final class RuleEngine {
  const RuleEngine();

  static const int maxInsertedMessagesPerEvaluation = 4;
  static const int maxGenerationRequestsPerEvaluation = 3;
  static const int maxRewrittenOutputLength = 65536;

  /// 按声明顺序应用确定性输出改写（字面量替换或整段替换），结果按上限截断。
  static String applyOutputRewrites(
    String original,
    List<RuleOutputRewrite> rewrites,
  ) {
    var text = original;
    for (final rewrite in rewrites) {
      final find = rewrite.find;
      if (find == null || find.isEmpty) {
        text = rewrite.replacement;
      } else {
        text = text.replaceAll(find, rewrite.replacement);
      }
      if (text.length > maxRewrittenOutputLength) {
        text = text.substring(0, maxRewrittenOutputLength);
      }
    }
    return text;
  }

  /// 按规则包版本顺序执行声明式变量迁移（重命名、补默认值、移除旧键）并按当前模式钳制。
  ({Map<String, Object?> variables, int version}) migrateVariables(
    RulePack pack,
    Map<String, Object?> variables, {
    required int fromVersion,
  }) {
    final working = Map<String, Object?>.from(variables);
    var currentVersion = fromVersion;
    if (currentVersion < pack.version && pack.migrations.isNotEmpty) {
      final steps = pack.migrations.toList()
        ..sort((a, b) {
          final byFrom = a.fromVersion.compareTo(b.fromVersion);
          return byFrom != 0 ? byFrom : a.toVersion.compareTo(b.toVersion);
        });
      for (final step in steps) {
        if (step.fromVersion < currentVersion ||
            step.toVersion <= step.fromVersion ||
            step.toVersion > pack.version) {
          continue;
        }
        for (final entry in step.renameKeys.entries) {
          if (working.containsKey(entry.key)) {
            final value = working.remove(entry.key);
            if (!working.containsKey(entry.value)) {
              working[entry.value] = value;
            }
          }
        }
        for (final entry in step.addDefaults.entries) {
          working.putIfAbsent(entry.key, () => entry.value);
        }
        for (final key in step.removeKeys) {
          working.remove(key);
        }
        currentVersion = step.toVersion;
      }
    }
    return (
      variables: pack.variableSchema.applyDefaultsAndClamp(working),
      version: currentVersion < pack.version ? pack.version : currentVersion,
    );
  }

  /// 每次只处理一个显式事件；写变量不会递归触发 variableChanged。
  RuleExecutionResult evaluate({
    required RulePack pack,
    required RuleTriggerEvent event,
    required RuleExecutionContext context,
  }) {
    final eventKey = _eventKey(event, context);
    final processed = Set<String>.from(context.processedEventKeys);
    final previouslyEmitted = context.emittedOnceIds.contains(eventKey);
    if (eventKey != null && (previouslyEmitted || !processed.add(eventKey))) {
      processed.add(eventKey);
      return RuleExecutionResult(
        variables: pack.variableSchema.applyDefaultsAndClamp(context.variables),
        promptContributions: const [],
        notices: const [],
        generationRequests: const [],
        matchedRuleIds: const [],
        newlyEmittedOnceIds: const {},
        eventKey: eventKey,
        duplicateEvent: true,
        processedEventKeys: Set.unmodifiable(processed),
      );
    }
    final workingVars = Map<String, Object?>.from(
      pack.variableSchema.applyDefaultsAndClamp(context.variables),
    );
    final rawContributions = <RulePromptContribution>[];
    final notices = <String>[];
    final generationRequests = <RuleGenerationRequest>[];
    final outputRewrites = <RuleOutputRewrite>[];
    final insertedMessages = <RuleInsertedMessage>[];
    String? blockedSendReason;
    final matchedRuleIds = <String>[];
    final diagnostics = <RuleDiagnostic>[];
    final seenOnceIds = Set<String>.from(context.emittedOnceIds);
    if (eventKey != null) seenOnceIds.add(eventKey);

    final candidates =
        pack.rules
            .where(
              (rule) =>
                  rule.enabled &&
                  rule.trigger == event &&
                  rule.schemaVersion == RuleDefinition.currentSchemaVersion,
            )
            .toList()
          ..sort((a, b) {
            final byPriority = a.priority.compareTo(b.priority);
            return byPriority != 0 ? byPriority : a.id.compareTo(b.id);
          });

    for (final rule in candidates) {
      if (!_matchesAll(rule.conditions, workingVars, context)) {
        continue;
      }
      matchedRuleIds.add(rule.id);
      final candidateVars = Map<String, Object?>.from(workingVars);
      final candidateContributions = <RulePromptContribution>[];
      final candidateNotices = <String>[];
      final candidateGenerationRequests = <RuleGenerationRequest>[];
      final candidateRewrites = <RuleOutputRewrite>[];
      final candidateInserts = <RuleInsertedMessage>[];
      String? candidateBlockReason;
      var variableActionsValid = true;

      // Stage every variable write before evaluating actions that create side
      // effects. An invalid write rejects this rule's complete candidate.
      for (final action in rule.actions) {
        if (!action.writesVariable) continue;
        final issue = _applyVariableAction(pack, candidateVars, action);
        if (issue == null) continue;
        variableActionsValid = false;
        diagnostics.add(
          RuleDiagnostic(
            code: issue.$1,
            ruleId: rule.id,
            target: action.target,
            message: issue.$2,
          ),
        );
      }

      if (variableActionsValid) {
        for (final action in rule.actions) {
          switch (action.type) {
            case RuleActionType.setVariable ||
                RuleActionType.incrementVariable ||
                RuleActionType.clampVariable:
              break;
            case RuleActionType.emitPromptContribution:
              final id = action.target ?? '${rule.id}_prompt';
              final content = action.value;
              if (content is! String || content.trim().isEmpty) break;
              candidateContributions.add(
                RulePromptContribution(
                  id: id,
                  content: content,
                  position: action.position ?? RulePromptPosition.afterSystem,
                  depth: (action.depth ?? 0) < 0 ? 0 : (action.depth ?? 0),
                  order: action.order ?? 100,
                  tokenBudget: action.tokenBudget,
                  once: action.once,
                ),
              );
            case RuleActionType.emitNotice:
              final message = action.value;
              if (message is String && message.trim().isNotEmpty) {
                candidateNotices.add(message);
              }
            case RuleActionType.requestGeneration:
              final prompt = action.value;
              if (prompt is String &&
                  prompt.trim().isNotEmpty &&
                  action.hasValidGenerationOutput) {
                final schema = action.generationSchema;
                candidateGenerationRequests.add(
                  RuleGenerationRequest(
                    ruleId: rule.id,
                    prompt: prompt,
                    mode: action.generationMode,
                    stream: action.stream,
                    output: action.generationOutput,
                    jsonSchema: schema == null ? null : freezeRuleValues(schema),
                  ),
                );
              }
            case RuleActionType.blockSend:
              if (event != RuleTriggerEvent.beforeSend) break;
              final reason = action.value;
              candidateBlockReason ??=
                  reason is String && reason.trim().isNotEmpty
                  ? reason.trim()
                  : '已被规则阻止发送';
            case RuleActionType.rewriteOutput:
              if (event != RuleTriggerEvent.afterReply) break;
              final replacement = action.value;
              if (replacement is String &&
                  replacement.length <= maxRewrittenOutputLength) {
                candidateRewrites.add(
                  RuleOutputRewrite(
                    ruleId: rule.id,
                    find: action.target,
                    replacement: replacement,
                  ),
                );
              }
            case RuleActionType.insertMessage:
              if (event == RuleTriggerEvent.beforeSend) break;
              final content = action.value;
              final role = action.target ?? 'system';
              if (content is String &&
                  content.trim().isNotEmpty &&
                  content.length <= 16384 &&
                  const {'system', 'assistant', 'user'}.contains(role)) {
                candidateInserts.add(
                  RuleInsertedMessage(
                    ruleId: rule.id,
                    role: role,
                    content: content,
                  ),
                );
              }
          }
        }
      }
      if (variableActionsValid) {
        workingVars
          ..clear()
          ..addAll(candidateVars);
        rawContributions.addAll(candidateContributions);
        notices.addAll(candidateNotices);
        final remainingGen =
            maxGenerationRequestsPerEvaluation - generationRequests.length;
        if (remainingGen > 0 && candidateGenerationRequests.isNotEmpty) {
          generationRequests.addAll(
            candidateGenerationRequests.take(remainingGen),
          );
        }
        outputRewrites.addAll(candidateRewrites);
        if (blockedSendReason == null && candidateBlockReason != null) {
          blockedSendReason = candidateBlockReason;
        }
        final remainingInserts =
            maxInsertedMessagesPerEvaluation - insertedMessages.length;
        if (remainingInserts > 0 && candidateInserts.isNotEmpty) {
          insertedMessages.addAll(candidateInserts.take(remainingInserts));
        }
      }
    }

    final orderedContributions = _orderAndApplyBudget(
      rawContributions,
      totalBudget: context.totalPromptBudget,
      seenOnceIds: seenOnceIds,
    );

    return RuleExecutionResult(
      variables: Map.unmodifiable(workingVars),
      promptContributions: orderedContributions,
      notices: List<String>.unmodifiable(notices),
      generationRequests: List<RuleGenerationRequest>.unmodifiable(
        generationRequests,
      ),
      matchedRuleIds: List<String>.unmodifiable(matchedRuleIds),
      newlyEmittedOnceIds: Set<String>.unmodifiable(
        seenOnceIds.difference(context.emittedOnceIds),
      ),
      diagnostics: List.unmodifiable(diagnostics),
      eventKey: eventKey,
      processedEventKeys: Set.unmodifiable(processed),
      blockedSendReason: blockedSendReason,
      outputRewrites: List.unmodifiable(outputRewrites),
      insertedMessages: List.unmodifiable(insertedMessages),
    );
  }

  String? _eventKey(RuleTriggerEvent event, RuleExecutionContext context) {
    final payloadMessageId = context.eventPayload['turnId'];
    final messageId =
        context.messageId ??
        (payloadMessageId is String ? payloadMessageId : null);
    final eventId = context.eventId ?? event.name;
    if (messageId == null || messageId.isEmpty || eventId.isEmpty) {
      return null;
    }
    return jsonEncode([messageId, context.swipeIndex, eventId]);
  }

  (String, String)? _applyVariableAction(
    RulePack pack,
    Map<String, Object?> workingVars,
    RuleAction action,
  ) {
    final key = action.target;
    if (key == null || key.trim().isEmpty) {
      return ('invalid_target', '变量目标为空');
    }
    final exact = pack.variableSchema.fieldByKey(key);
    final parts = key.split('.');
    final root = parts.first;
    final nested =
        exact == null &&
        !workingVars.containsKey(key) &&
        parts.length > 1 &&
        (workingVars[root] is Map ||
            pack.variableSchema.fieldByKey(root)?.type ==
                VariableValueType.object);
    if (nested) {
      final rootField = pack.variableSchema.fieldByKey(root);
      if (rootField?.readOnly == true || rootField?.isDerived == true) {
        return ('read_only', '不能修改只读或派生变量：$root');
      }
      final updated = _nestedWrite(workingVars[root], parts, 1, action);
      if (updated == null) return ('invalid_nested_write', '嵌套变量值无效：$key');
      _writeVariable(pack, workingVars, root, updated);
      return null;
    }
    final field = exact;
    if (field != null && (field.readOnly || field.isDerived)) {
      return ('read_only', '不能修改只读或派生变量：$key');
    }
    final old = workingVars[key];
    final (valid, value) = _actionValue(action, old, field);
    if (!valid) return ('invalid_value', '变量值与声明的类型或动作约束不符：$key');
    _writeVariable(pack, workingVars, key, value);
    return null;
  }

  Map<String, Object?>? _nestedWrite(
    Object? previous,
    List<String> parts,
    int index,
    RuleAction action,
  ) {
    if (index > 64 || (previous != null && previous is! Map<String, Object?>)) {
      return null;
    }
    final part = parts[index];
    if (part.isEmpty) return null;
    final map = previous as Map<String, Object?>? ?? const {};
    if (index == parts.length - 1) {
      final (valid, value) = _actionValue(action, map[part], null);
      return valid ? {...map, part: value} : null;
    }
    final next = _nestedWrite(map[part], parts, index + 1, action);
    return next == null ? null : {...map, part: next};
  }

  (bool, Object?) _actionValue(
    RuleAction action,
    Object? old,
    VariableFieldSchema? field,
  ) {
    final Object? value;
    if (action.type == RuleActionType.setVariable) {
      value = action.value;
      if (field != null && !field.acceptsValue(value)) return (false, null);
    } else {
      if (field != null && field.type != VariableValueType.number) {
        return (false, null);
      }
      final current = parseRuleNumber(old);
      if (action.type == RuleActionType.incrementVariable) {
        final delta = action.value == null ? 1 : parseRuleNumber(action.value);
        if (delta == null || (old != null && current == null)) {
          return (false, null);
        }
        final result = (current ?? 0) + delta;
        if (!result.isFinite) return (false, null);
        value = result;
      } else {
        final min = action.minValue;
        final max = action.maxValue;
        if (current == null ||
            (min != null && !min.isFinite) ||
            (max != null && !max.isFinite) ||
            (min != null && max != null && min > max)) {
          return (false, null);
        }
        value = min != null && current < min
            ? min
            : max != null && current > max
            ? max
            : current;
      }
    }
    return (true, value);
  }

  void _writeVariable(
    RulePack pack,
    Map<String, Object?> workingVars,
    String key,
    Object? value,
  ) {
    final normalized = pack.variableSchema.applyDefaultsAndClamp({
      ...workingVars,
      key: value,
    });
    workingVars
      ..clear()
      ..addAll(normalized);
  }

  bool _matchesAll(
    List<RuleCondition> conditions,
    Map<String, Object?> variables,
    RuleExecutionContext context,
  ) {
    for (final condition in conditions) {
      if (!_matches(condition, variables, context)) {
        return false;
      }
    }
    return true;
  }

  bool _matches(
    RuleCondition condition,
    Map<String, Object?> variables,
    RuleExecutionContext context,
  ) {
    final actual = _resolvePath(condition.path, variables, context);
    switch (condition.operator) {
      case RuleConditionOperator.exists:
        return actual != null;
      case RuleConditionOperator.eq:
        return _equals(actual, condition.value);
      case RuleConditionOperator.neq:
        return !_equals(actual, condition.value);
      case RuleConditionOperator.gt:
        final a = _asNum(actual);
        final b = _asNum(condition.value);
        return a != null && b != null && a > b;
      case RuleConditionOperator.gte:
        final a = _asNum(actual);
        final b = _asNum(condition.value);
        return a != null && b != null && a >= b;
      case RuleConditionOperator.lt:
        final a = _asNum(actual);
        final b = _asNum(condition.value);
        return a != null && b != null && a < b;
      case RuleConditionOperator.lte:
        final a = _asNum(actual);
        final b = _asNum(condition.value);
        return a != null && b != null && a <= b;
      case RuleConditionOperator.contains:
        final target = condition.value;
        if (actual is String && target != null) {
          return actual.contains(target.toString());
        }
        if (actual is Iterable) {
          return actual.any((item) => _equals(item, target));
        }
        if (actual is Map && target != null) {
          return actual.containsKey(target.toString());
        }
        return false;
    }
  }

  Object? _resolvePath(
    String path,
    Map<String, Object?> variables,
    RuleExecutionContext context,
  ) {
    if (path == 'messageText') return context.messageText;
    if (path == 'swipeIndex') return context.swipeIndex;
    if (path == 'payload') return context.eventPayload;
    if (path.startsWith('payload.')) {
      return _walkMap(context.eventPayload, path.substring('payload.'.length));
    }
    if (path == 'variables') return variables;
    if (path.startsWith('variables.')) {
      return _walkMap(variables, path.substring('variables.'.length));
    }
    return _walkMap(variables, path);
  }

  Object? _walkMap(Map<String, Object?> root, String path) {
    if (root.containsKey(path)) return root[path];
    final parts = path.split('.');
    Object? current = root;
    for (final part in parts) {
      if (current is Map && current.containsKey(part)) {
        current = current[part];
      } else if (current is List) {
        final index = int.tryParse(part);
        if (index == null || index < 0 || index >= current.length) return null;
        current = current[index];
      } else {
        return null;
      }
    }
    return current;
  }

  bool _equals(Object? a, Object? b) {
    if (identical(a, b)) return true;
    if (a is List && b is List) {
      if (a.length != b.length) return false;
      for (var i = 0; i < a.length; i++) {
        if (!_equals(a[i], b[i])) return false;
      }
      return true;
    }
    if (a is Map && b is Map) {
      return a.length == b.length &&
          a.keys.every((key) => b.containsKey(key) && _equals(a[key], b[key]));
    }
    return a == b;
  }

  num? _asNum(Object? value) => parseRuleNumber(value);

  List<RulePromptContribution> _orderAndApplyBudget(
    List<RulePromptContribution> contributions, {
    int? totalBudget,
    required Set<String> seenOnceIds,
  }) {
    final sorted = contributions.indexed.toList()
      ..sort((a, b) {
        final (indexA, itemA) = a;
        final (indexB, itemB) = b;
        final aPosition = itemA.position;
        final bPosition = itemB.position;
        final byPos = aPosition.index.compareTo(bPosition.index);
        if (byPos != 0) return byPos;
        if (aPosition == RulePromptPosition.atDepth) {
          final byDepth = itemA.depth.compareTo(itemB.depth);
          if (byDepth != 0) return byDepth;
        }
        final byOrder = itemA.order.compareTo(itemB.order);
        if (byOrder != 0) return byOrder;
        final byId = itemA.id.compareTo(itemB.id);
        return byId != 0 ? byId : indexA.compareTo(indexB);
      });

    var remainingBudget = totalBudget;
    final accepted = <RulePromptContribution>[];

    for (final (_, item) in sorted) {
      if (remainingBudget != null && remainingBudget <= 0) break;
      if (item.once && seenOnceIds.contains(item.id)) continue;
      var candidate = item;
      final itemBudget = candidate.tokenBudget;
      if (itemBudget != null) candidate = candidate.fitBudget(itemBudget);
      if (remainingBudget != null) {
        candidate = candidate.fitBudget(remainingBudget);
      }
      if (candidate.content.trim().isEmpty) continue;
      if (remainingBudget != null) remainingBudget -= candidate.estimatedTokens;
      if (candidate.once) seenOnceIds.add(candidate.id);
      accepted.add(candidate);
    }

    return List<RulePromptContribution>.unmodifiable(accepted);
  }
}
