// 映射当前会话的世界书扫描设置，并校验酒馆设置补丁可由宿主实际执行的部分。
import 'package:nyx/features/stories/domain/models/chat_worldbook_settings.dart';

import 'tavern_protocol.dart';

abstract final class TavernLorebookSettings {
  // 这些值表示未附加酒馆的全局选书、词元限额或扫描模式；Nyx 字符预算独立保留。
  // 角色书和会话选书仍由各自的绑定接口提供，不能把整个资源目录当作启用列表。
  static const fixedModes = <String, Object?>{
    'selected_global_lorebooks': <String>[],
    'context_percentage': 100,
    'budget_cap': 0,
    'max_recursion_steps': 0,
    'insertion_strategy': 'character_first',
    'use_group_scoring': false,
    'overflow_alert': false,
  };

  static Map<String, Object?> snapshot(ChatWorldbookSettings settings) {
    final effective = settings.effective;
    return {
      ...fixedModes,
      'scan_depth': effective.scanDepth,
      'include_names': effective.includeNames,
      'min_activations': effective.minimumActivations,
      'max_depth': effective.minimumDepthMax,
      'recursive': effective.recursive,
      'case_sensitive': effective.caseSensitive,
      'match_whole_words': effective.matchWholeWords,
      'nyx_scope': 'session',
      'nyx_character_budget': effective.budget,
    };
  }

  /// 扫描深度和说话人名称写入会话覆盖；其他键接受现行值，拒绝无法生效的模式变更。
  static ChatWorldbookSettings apply(
    ChatWorldbookSettings current,
    Map<String, Object?> patch,
  ) {
    final actual = snapshot(current);
    var depth = current.scanDepth;
    var includeNames = current.includeNames;
    for (final entry in patch.entries) {
      if (entry.key == 'scan_depth') {
        final value = entry.value;
        if (value is! int ||
            value < 0 ||
            value > ChatWorldbookSettings.maxScanDepth) {
          TavernProtocol.fail(TavernError.invalid);
        }
        depth = value;
      } else if (entry.key == 'include_names') {
        if (entry.value is! bool) TavernProtocol.fail(TavernError.invalid);
        includeNames = entry.value as bool;
      } else if (entry.key == 'selected_global_lorebooks') {
        if (entry.value is! List) TavernProtocol.fail(TavernError.invalid);
        if ((entry.value as List).isNotEmpty) {
          TavernProtocol.fail(TavernError.unavailable);
        }
      } else if (!actual.containsKey(entry.key) ||
          entry.key.startsWith('nyx_')) {
        TavernProtocol.fail(TavernError.invalid);
      } else if (entry.value != actual[entry.key]) {
        TavernProtocol.fail(TavernError.unavailable);
      }
    }
    if (depth == current.scanDepth && includeNames == current.includeNames) {
      return current;
    }
    return ChatWorldbookSettings(
      scanDepth: depth,
      characterBudget: current.characterBudget,
      includeNames: includeNames,
    );
  }
}
