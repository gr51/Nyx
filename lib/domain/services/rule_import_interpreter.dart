// 定义规则导入解释器契约、登记表与 JSON 规则值冻结工具，供插件与规则导入共用。

const ruleImportMaxInputLength = 1024 * 1024;

/// 分离并冻结规则使用的 JSON 值，防止调用方修改已返回的快照。
Object? freezeRuleValue(Object? value, [int depth = 0]) {
  if (depth > 64) throw const FormatException('规则值嵌套过深');
  return switch (value) {
    null || String() || bool() => value,
    num value when value.isFinite => value,
    List items => List<Object?>.unmodifiable(
      items.map((item) => freezeRuleValue(item, depth + 1)),
    ),
    Map items => Map<String, Object?>.unmodifiable(
      items.map((key, item) {
        if (key is! String) {
          throw const FormatException('规则对象的键必须是字符串');
        }
        return MapEntry(key, freezeRuleValue(item, depth + 1));
      }),
    ),
    _ => throw const FormatException('规则值必须是有限的 JSON 值'),
  };
}

Map<String, Object?> freezeRuleValues(Map<String, Object?> values) =>
    freezeRuleValue(values) as Map<String, Object?>;

num? parseRuleNumber(Object? value) {
  final number = switch (value) {
    num n => n,
    String s => num.tryParse(s.trim()),
    _ => null,
  };
  return number != null && number.isFinite ? number : null;
}

/// 插件识别出的单条变量：初始值、增量或带旧值条件的赋值由核心统一登记。
final class RuleImportDeclaration {
  const RuleImportDeclaration({
    required this.key,
    required this.value,
    this.increment = false,
    this.defaultValue = false,
    this.oldValue,
    this.checksOldValue = false,
  });

  final String key;
  final Object? value;
  final bool increment;

  /// 作为变量初值登记，而不是生成赋值规则。
  final bool defaultValue;

  /// 仅当变量等于该旧值时才赋值。
  final Object? oldValue;
  final bool checksOldValue;
}

/// 插件解释外部更新块的结果：剥离后的剩余文本、变量声明、特性与提示。
final class RuleImportBlockResult {
  const RuleImportBlockResult({
    this.remaining,
    this.declarations = const [],
    this.features = const [],
    this.warnings = const [],
  });

  /// 插件已剥离自己识别的块；为 null 表示原文不变，核心继续扫描。
  final String? remaining;
  final List<RuleImportDeclaration> declarations;
  final List<String> features;
  final List<String> warnings;
}

/// 结构化节点的解释结果；[handled] 为 true 时核心不再按通用世界书条目处理。
final class RuleImportNodeResult {
  const RuleImportNodeResult({
    this.handled = false,
    this.declarations = const [],
    this.features = const [],
    this.warnings = const [],
  });

  final bool handled;
  final List<RuleImportDeclaration> declarations;
  final List<String> features;
  final List<String> warnings;
}

/// 外部导入解释器：核心不识别具体标签，只合并插件给出的变量声明与元数据提示。
abstract interface class RuleImportBlockInterpreter {
  String get id;

  /// 插件声明的脚本列表容器键（静态识别为脚本元数据，不执行）。
  Set<String> get scriptKeys;

  /// 插件声明的助手扩展容器键（列表/字符串视为脚本，对象进入 helper 节点）。
  Set<String> get helperKeys;

  /// 插件声明的动态运行期全局标识符（出现时标记为不可自动迁移的动态脚本）。
  Set<String> get dynamicIdentifiers;

  /// [text] 是否包含本插件负责的指令，供核心跳过通用世界书条目草稿。
  bool ownsText(String text);

  /// 剥离 [text] 中本插件负责的块，并给出其中的变量声明。
  RuleImportBlockResult interpret(String text);

  /// 解释结构化元数据节点，例如插件自己的初始变量包装与条目。
  RuleImportNodeResult interpretNode(
    Map node, {
    String? kind,
    String? label,
    String? content,
  });
}

/// 进程级解释器登记表：内置插件在启动与组合点安装，租约撤销时移除。
final class RuleImportInterpreters {
  RuleImportInterpreters._();

  static final instance = RuleImportInterpreters._();

  final _items = <String, RuleImportBlockInterpreter>{};

  List<RuleImportBlockInterpreter> get interpreters =>
      List.unmodifiable(_items.values);

  void register(String owner, RuleImportBlockInterpreter interpreter) =>
      _items[owner] = interpreter;

  void unregister(String owner) => _items.remove(owner);

  void clear() => _items.clear();
}
