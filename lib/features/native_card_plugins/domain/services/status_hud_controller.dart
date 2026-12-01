// 增强状态栏插件的会话状态：读取绑定变量快照，执行 ChoiceChips 与 ActionButton 的变量写回和事件发布。
import '../../../plugins/domain/services/nyx_plugin_sdk.dart';
import '../models/status_hud_config.dart';
import 'native_card_json.dart';
import 'native_card_plugin_runtime.dart';

final class StatusHudController extends NativeCardPluginRuntime<StatusHudConfig> {
  StatusHudController(super.nyx);

  static const showCompactSetting = 'showCompact';

  /// 会话设置关闭时顶栏不显示紧凑状态条，完整面板仍可打开。
  bool get showCompact => settings[showCompactSetting] != false;

  /// 最近读取的 chat 变量快照。
  Map<String, Object?> variables = const {};

  @override
  String get configAlias => 'nyx.status_hud';

  @override
  StatusHudConfig parseConfig(Object raw) => StatusHudConfig.parse(raw);

  @override
  Future<void> start() async {
    for (final topic in const [
      'chat.reply.completed',
      'chat.swipe.changed',
      'chat.message.accepted',
    ]) {
      listen(topic, refresh);
    }
    await super.start();
  }

  @override
  Future<void> onConfigLoaded() => _read();

  Future<void> _read() async {
    if (config == null) {
      variables = const {};
      return;
    }
    final scope = await nyx.variables.readScope(NyxVariableScope.chat);
    if (!disposed) variables = scope;
  }

  Future<void> refresh() async {
    await _read();
    if (disposed) return;
    render();
    notify();
  }

  Object? value(String key) => readVariablePath(variables, key);

  num? number(String? key) {
    if (key == null) return null;
    final raw = value(key);
    return raw is num && raw.isFinite ? raw : null;
  }

  num? upperBound(StatusHudNode node) => number(node.maxKey) ?? node.max;

  /// ChoiceChips 当前选中值：单选读标量，多选读列表。
  Set<Object> selectedChoices(StatusHudNode node) {
    final raw = value(node.key!);
    if (raw is List) return {for (final item in raw) ?item};
    return raw == null ? const {} : {raw};
  }

  Future<void> choose(StatusHudNode node, Set<Object> values) {
    final key = node.key!;
    final ordered = [
      for (final choice in node.choices)
        if (values.contains(choice.value)) choice.value,
    ];
    return commit(() async {
      await updateChatVariables((scope) {
        writeVariablePath(
          scope,
          key,
          node.multiple ? ordered : (ordered.isEmpty ? null : ordered.first),
        );
      });
      await _read();
    });
  }

  Future<void> runAction(StatusHudNode node) => commit(() async {
    if (node.set.isNotEmpty || node.add.isNotEmpty || node.toggle.isNotEmpty) {
      await updateChatVariables((scope) {
        for (final entry in node.set.entries) {
          writeVariablePath(scope, entry.key, jsonCopy(entry.value));
        }
        for (final entry in node.add.entries) {
          final current = readVariablePath(scope, entry.key);
          var next = (current is num && current.isFinite ? current : 0) + entry.value.by;
          if (entry.value.min case final min?) next = next < min ? min : next;
          if (entry.value.max case final max?) next = next > max ? max : next;
          writeVariablePath(scope, entry.key, next == next.roundToDouble() ? next.toInt() : next);
        }
        for (final key in node.toggle) {
          writeVariablePath(scope, key, readVariablePath(scope, key) != true);
        }
      });
    }
    if (node.event case final event?) {
      nyx.events.publish(event, {'label': node.label});
    }
    await _read();
  });

  /// 解析物品列表：接受字符串、`{name,count,description,icon}` 或 `{名称: 数量}`。
  List<({String name, int count, String? description, String? icon})> inventory(
    StatusHudNode node,
  ) {
    final raw = value(node.key!);
    final items = <({String name, int count, String? description, String? icon})>[];
    if (raw is Map) {
      for (final entry in raw.entries.take(200)) {
        final name = readText(entry.key, 40);
        final count = readInt(entry.value) ?? 0;
        if (name != null && count > 0) {
          items.add((name: name, count: count, description: null, icon: null));
        }
      }
    } else if (raw is List) {
      for (final item in raw.take(200)) {
        if (readText(item, 40) case final name?) {
          items.add((name: name, count: 1, description: null, icon: null));
          continue;
        }
        final map = readMap(item);
        final name = readText(map?['name'], 40);
        if (map == null || name == null) continue;
        final count = map.containsKey('count') ? readInt(map['count']) ?? 0 : 1;
        if (count <= 0) continue;
        items.add((
          name: name,
          count: count,
          description: readText(map['description'], 400),
          icon: readText(map['icon'], 24),
        ));
      }
    }
    return items;
  }

  /// 徽章行内容：绑定列表或标量，加上 items 中按条件出现的静态标签。
  List<String> badges(StatusHudNode node) {
    final result = <String>[];
    if (node.key case final key?) {
      final raw = value(key);
      if (raw is List) {
        for (final item in raw.take(24)) {
          if (item != null) result.add(displayValue(item));
        }
      } else if (raw != null && raw != false && raw != '') {
        result.add(displayValue(raw));
      }
    }
    for (final field in node.fields) {
      final bound = field.key;
      if (bound == null) {
        result.add(field.label);
        continue;
      }
      final raw = value(bound);
      if (raw == true) {
        result.add(field.label);
      } else if (raw != null && raw != false && raw != '') {
        result.add('${field.label} ${displayValue(raw)}');
      }
    }
    return result;
  }
}
