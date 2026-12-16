// 提供独立版本化的 NyxCard 会话状态（会话变量 + 规则分支状态）JSON 导出与严格校验导入。
import 'dart:convert';

import 'package:nyx/core/storage/strict_json.dart';

import '../../domain/models/chat_message_stream.dart';
import '../../domain/models/chat_session.dart';
import '../../domain/models/variable_values.dart';
import '../../domain/services/chat_rule_evaluation.dart';

/// 独立于整条聊天记录的 NyxCard 状态快照编解码器。
abstract final class NyxCardStateTransferCodec {
  static const format = 'nyx_card_state';
  static const currentVersion = 1;
  static const maxJsonBytes = 512 * 1024;
  static const _rootKeys = {
    'format',
    'version',
    'exportedAt',
    'sessionId',
    'characterId',
    'characterName',
    'variables',
    'ruleState',
  };
  static const _ruleStateKeys = {'packVersion', 'variables', 'onceIds'};

  /// 导出当前会话的变量表与选中分支的 `nyx_rule_state_v1` 快照。
  static String exportJson(ChatSession session, {DateTime? now}) {
    final ruleState = ChatRuleEvaluation.exportRuleState(session);
    final payload = <String, Object?>{
      'format': format,
      'version': currentVersion,
      'exportedAt': (now ?? DateTime.now().toUtc()).toIso8601String(),
      'sessionId': session.id,
      'characterId': session.character.id,
      'characterName': session.character.name,
      'variables': session.messageStream.chatVariables,
      'ruleState': {
        'packVersion': ruleState.packVersion,
        'variables': ruleState.variables,
        'onceIds': ruleState.onceIds,
      },
    };
    return const JsonEncoder.withIndent('  ').convert(payload);
  }

  /// 严格校验状态快照并生成新的候选消息流，不原地修改 live session。
  static ChatMessageStream applyImportJson(
    ChatSession session,
    String jsonText,
  ) {
    final bytes = utf8.encode(jsonText);
    if (bytes.length > maxJsonBytes) {
      throw const FormatException('NyxCard 状态快照超过 512 KiB 上限');
    }
    final decoded = decodeStrictJsonText(jsonText, maxDepth: 16);
    if (decoded is! Map<String, Object?> ||
        decoded['format'] != format ||
        decoded['version'] != currentVersion ||
        decoded.keys.any((key) => !_rootKeys.contains(key))) {
      throw const FormatException('NyxCard 状态快照格式或版本不受支持');
    }
    final rawVariables = decoded['variables'];
    if (rawVariables is! Map<String, Object?>) {
      throw const FormatException('NyxCard 状态快照缺少有效变量对象');
    }
    final chatVariables = VariableValues(rawVariables).entries;
    final rawRuleState = decoded['ruleState'];
    if (rawRuleState != null &&
        (rawRuleState is! Map<String, Object?> ||
            rawRuleState.keys.any((key) => !_ruleStateKeys.contains(key)))) {
      throw const FormatException('NyxCard 规则状态结构无效');
    }
    final ruleMap = rawRuleState as Map<String, Object?>? ?? const {};
    final rawPackVersion = ruleMap['packVersion'];
    final packVersion = rawPackVersion == null
        ? 1
        : (rawPackVersion is int && rawPackVersion >= 1
              ? rawPackVersion
              : throw const FormatException('NyxCard 规则版本号无效'));
    final rawRuleVars = ruleMap['variables'];
    if (rawRuleVars != null && rawRuleVars is! Map<String, Object?>) {
      throw const FormatException('NyxCard 规则变量结构无效');
    }
    final ruleVariables = rawRuleVars == null
        ? const <String, Object?>{}
        : VariableValues(rawRuleVars as Map<String, Object?>).entries;
    final rawOnce = ruleMap['onceIds'];
    if (rawOnce != null &&
        (rawOnce is! List<Object?> ||
            rawOnce.length > 4096 ||
            rawOnce.any((item) => item is! String || item.isEmpty))) {
      throw const FormatException('NyxCard 规则去重状态无效');
    }
    final onceIds = rawOnce == null
        ? const <String>[]
        : (rawOnce as List<Object?>).cast<String>();
    return ChatRuleEvaluation.applyImportedState(
      session.messageStream,
      chatVariables: chatVariables,
      ruleVariables: ruleVariables,
      onceIds: onceIds,
      packVersion: packVersion,
    );
  }
}
