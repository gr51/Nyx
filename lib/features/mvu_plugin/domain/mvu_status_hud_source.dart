// 从酒馆状态栏的 MVU 变量宏里提取原生卡状态栏项，供智能导入登记为静态 HUD。
import 'package:nyx/features/library/domain/models/nyx_card_native_blueprint.dart';
import 'package:nyx/features/smart_import/domain/services/native_status_hud_source.dart';

/// 只识别 `{{get_message_variable::stat_data.x}}` 形式的字面量宏；动态模板返回 null。
final class MvuStatusHudSource implements NativeStatusHudSource {
  const MvuStatusHudSource();

  static final _macro = RegExp(
    r'([^\r\n:：]{1,80})\s*[:：]\s*\{\{get_message_variable::stat_data(?:\.|[.:：])([^{}]+)\}\}',
    caseSensitive: false,
  );

  @override
  String get id => 'mvu-stat-data';

  @override
  bool ownsReplacement(String text) =>
      RegExp(r'get_message_variable::stat_data(?:\.|[.:：])',
              caseSensitive: false)
          .hasMatch(text);

  @override
  List<NyxCardStatusHudItem>? parse(String source) {
    if (source.length > 8192) return null;
    final items = <NyxCardStatusHudItem>[];
    final seen = <String>{};
    for (final match in _macro.allMatches(source)) {
      final label = match[1]!.trim();
      final path = match[2]!.trim();
      final key = path.startsWith('stat_data.')
          ? path.substring('stat_data.'.length)
          : path;
      if (label.isEmpty ||
          !NyxCardStatusHudItem.isValidKey(key) ||
          !seen.add(key)) {
        continue;
      }
      items.add(NyxCardStatusHudItem(key: key, label: label));
      if (items.length >= NyxCardNativeBlueprint.maxStatusHudItems) break;
    }
    return items.isEmpty ? null : items;
  }
}
