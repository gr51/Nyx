// 静态识别酒馆变量、声明式更新、正则与脚本元数据，不执行导入内容。
import 'dart:convert';

import '../models/rule_definition.dart';
import '../models/rule_prompt_contribution.dart';
import '../models/variable_schema.dart';

final class RuleImportDetectionResult {
  const RuleImportDetectionResult({
    required this.draftPack,
    required this.warnings,
    required this.detectedFeatures,
  });

  final RulePack draftPack;
  final List<String> warnings;
  final List<String> detectedFeatures;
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

/// 外部导入解释器：核心不识别具体标签，只合并插件给出的变量声明。
abstract interface class RuleImportBlockInterpreter {
  String get id;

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
}

final class RuleImportDetector {
  const RuleImportDetector();

  static const maxInputLength = 1024 * 1024;

  RuleImportDetectionResult detectFromText(
    String rawText, {
    String packId = 'imported_draft',
    String packName = '导入规则草稿',
  }) {
    final draft = _ImportDraft();
    if (rawText.length > maxInputLength) {
      draft.warn('内容超过静态导入上限，请拆分后重试。');
    } else if (rawText.trim().isEmpty) {
      draft.warn('输入内容为空。');
    } else {
      final text = rawText.trim();
      final decoded = _decode(text);
      if (decoded is Map || decoded is List) {
        draft.inspect(decoded);
      } else {
        draft.scan(decoded is String ? decoded : text);
      }
      if (draft.features.isEmpty && draft.warnings.isEmpty) {
        draft.warn('未识别到可导入的变量或规则。');
      }
    }
    return RuleImportDetectionResult(
      draftPack: RulePack(
        id: packId,
        name: packName,
        variableSchema: VariableSchemaSet(
          id: '${packId}_schema',
          fields: List.unmodifiable(draft.fields.values),
        ),
        rules: List.unmodifiable(draft.rules.values),
      ),
      warnings: List.unmodifiable(draft.warnings),
      detectedFeatures: List.unmodifiable(draft.features),
    );
  }
}

const _unsupported = Object();

Object? _decode(String text) {
  try {
    return jsonDecode(text);
  } on FormatException {
    return _unsupported;
  }
}

final class _ImportDraft {
  static final _dynamic = RegExp(
    r'\b(?:(eval|Function|fetch|setTimeout|setInterval|import|require)\s*\(|'
    r'(XMLHttpRequest|WebSocket|SillyTavern)\b|(window|document)\s*\.)',
  );
  static final _simplePath = RegExp(r'^[^\s.\[\]\x00]+(?:\.[^\s.\[\]\x00]+)*$');
  static const _regexKeys = {'regex', 'regexScripts', 'regex_scripts'};
  static const _scriptKeys = {
    'scripts',
    'tavern_helper_scripts',
    'TavernHelper_scripts',
  };
  static const _limit = 256;

  final fields = <String, VariableFieldSchema>{};
  final rules = <String, RuleDefinition>{};
  final warnings = <String>{};
  final features = <String>{};
  final _scanned = <String>{};

  void warn(String message) {
    if (warnings.length < 40) {
      warnings.add(message);
    } else {
      warnings.add('更多兼容性提示已省略。');
    }
  }

  void inspect(Object? node, {String? kind, int depth = 0}) {
    if (depth > 32) {
      warn('忽略嵌套过深的元数据。');
      return;
    }
    void inspectChild(Object? value, [String? childKind]) =>
        inspect(value, kind: childKind, depth: depth + 1);

    if (node is List) {
      for (final item in node) {
        inspectChild(item, kind);
      }
      return;
    }
    if (node is String) {
      if (kind == 'script') _scriptDraft('匿名脚本', node);
      scan(node);
      return;
    }
    if (node is! Map) return;

    final name = _label(node);
    final content = node['content'] ?? node['code'] ?? node['script'];
    if (kind == 'regex' || node.containsKey('findRegex')) {
      features.add('st_regex');
      if (!node.containsKey('findRegex') &&
          node.values.any((value) => value is Map || value is List)) {
        for (final value in node.values) {
          if (value is Map || value is List) inspectChild(value, 'regex');
        }
        return;
      }
      final pattern = node['findRegex'];
      if (pattern is String && pattern.isNotEmpty) {
        final label = name ?? '未命名正则';
        _addRule(
          kind: 'regex',
          identity: '$label\u0000$pattern\u0000${node['replaceString']}',
          name: '正则待迁移：$label',
          trigger: RuleTriggerEvent.beforeSend,
        );
      } else {
        warn('有正则条目缺少 findRegex，已跳过。');
      }
      warn('酒馆正则的替换、作用范围和 HTML 渲染无法转换为规则动作，请在正则功能中单独配置。');
      return;
    }
    if (kind == 'script' ||
        (content is String &&
            (node.containsKey('script') ||
                node.containsKey('code') ||
                node.containsKey('button') ||
                node['type'] == 'script'))) {
      if (content is String ||
          node.containsKey('url') ||
          (name != null &&
              !node.values.any((value) => value is Map || value is List))) {
        final body = content is String ? content : '';
        _scriptDraft(
          name ?? '匿名脚本',
          body.isEmpty ? node['url']?.toString() ?? '' : body,
        );
        scan(body);
        return;
      }
    }

    if (node['entries'] case final Object entries) {
      if (entries is List || entries is Map) {
        features.add('lorebook_entries');
        for (final entry in entries is Map ? entries.values : entries as List) {
          inspectChild(entry, 'entry');
        }
      }
    }
    // 插件负责的元数据（初始变量、包装键与条目）由解释器处理，核心不再生成通用草稿。
    var handledEntry = false;
    for (final interpreter in RuleImportInterpreters.instance.interpreters) {
      final RuleImportNodeResult result;
      try {
        result = interpreter.interpretNode(
          node,
          kind: kind,
          label: name,
          content: content is String ? content : null,
        );
      } on Object {
        continue;
      }
      if (!result.handled) continue;
      handledEntry = true;
      _acceptDeclarations(result.declarations);
      features.addAll(result.features);
      for (final message in result.warnings) {
        warn(message);
      }
    }
    if (!handledEntry && kind == 'entry' && content is String) {
      _loreDraft(node, name, content);
    }

    for (final entry in node.entries) {
      final key = entry.key;
      final value = entry.value;
      if (key == 'entries') continue;
      if (_regexKeys.contains(key) && (value is Map || value is List)) {
        features.add('st_regex');
        inspectChild(value, 'regex');
      } else if (_scriptKeys.contains(key)) {
        features.add('script_metadata');
        inspectChild(value, 'script');
      } else if (key == 'tavern_helper') {
        features.add('script_metadata');
        if (value is List || value is String) {
          inspectChild(value, 'script');
        } else {
          inspectChild(value, 'helper');
        }
      } else if (value is Map || value is List) {
        inspectChild(value, kind == 'script' ? kind : null);
      } else if (value is String &&
          (key == 'content' ||
              key == 'code' ||
              key == 'script' ||
              _ownsText(value))) {
        scan(value);
      }
    }
  }

  String? _label(Map node) {
    for (final key in [
      'comment',
      'scriptName',
      'name',
      'display_name',
      'title',
    ]) {
      final value = node[key];
      if (value is String && value.trim().isNotEmpty) return value.trim();
    }
    return null;
  }

  void _loreDraft(Map node, String? name, String content) {
    if (content.trim().isEmpty ||
        _ownsText(content) ||
        _dynamic.hasMatch(content) ||
        content.contains('<%') ||
        content.toLowerCase().contains('<script')) {
      return;
    }
    final keys = node['keys'] ?? node['key'];
    final keyword = keys is List && keys.length == 1 && keys.single is String
        ? (keys.single as String).trim()
        : '';
    if (keyword.isEmpty ||
        node['selective'] == true ||
        node['constant'] == true ||
        keyword.startsWith('/')) {
      warn('世界书的复杂关键词、常驻条目和原插入配置请在世界书功能中处理。');
      return;
    }
    final id = _id('lore', '$keyword\u0000$content');
    _addRule(
      kind: 'lore',
      identity: '$keyword\u0000$content',
      name: name ?? '世界书：$keyword',
      trigger: RuleTriggerEvent.beforeSend,
      conditions: [
        RuleCondition(
          path: 'messageText',
          operator: RuleConditionOperator.contains,
          value: keyword,
        ),
      ],
      actions: [
        RuleAction.emitPromptContribution(
          id: '${id}_prompt',
          content: content,
          position: RulePromptPosition.afterSystem,
          order: (node['insertion_order'] ?? node['order']) is int
              ? (node['insertion_order'] ?? node['order']) as int
              : 100,
        ),
      ],
    );
    warn('世界书单关键词草稿只匹配当前消息；请复核匹配范围和注入位置。');
  }

  void _scriptDraft(String name, String source) {
    features.add('script_metadata');
    _addRule(
      kind: 'script',
      identity: '$name\u0000$source',
      name: '脚本待迁移：$name',
      trigger: RuleTriggerEvent.afterReply,
    );
    warn('外部脚本、远程导入、事件监听和页面操作无法自动迁移；只提取可确认的静态数据。');
  }

  void scan(String text) {
    if (text.trim().isEmpty || !_scanned.add(text)) return;
    // 外部指令块由启用的插件解释，核心只合并声明并继续扫描剩余文本。
    var remaining = text;
    for (final interpreter in RuleImportInterpreters.instance.interpreters) {
      final RuleImportBlockResult result;
      try {
        result = interpreter.interpret(remaining);
      } on Object {
        continue;
      }
      remaining = result.remaining ?? remaining;
      _acceptDeclarations(result.declarations);
      features.addAll(result.features);
      for (final message in result.warnings) {
        warn(message);
      }
    }
    if (_dynamic.hasMatch(remaining)) {
      features.add('non_translatable_js');
      warn('检测到动态 JS、网络或页面 API，无法自动迁移。');
    }
  }

  void _acceptDeclarations(Iterable<RuleImportDeclaration> declarations) {
    for (final declaration in declarations) {
      if (declaration.defaultValue) {
        _register(declaration.key, _normalizeMacros(declaration.value));
        continue;
      }
      _addDeclaredUpdate(
        declaration.key,
        declaration.value,
        increment: declaration.increment,
        oldValue: declaration.checksOldValue
            ? declaration.oldValue
            : _unsupported,
      );
    }
  }

  static bool _ownsText(String text) {
    for (final interpreter in RuleImportInterpreters.instance.interpreters) {
      try {
        if (interpreter.ownsText(text)) return true;
      } on Object {
        continue;
      }
    }
    return false;
  }

  void _addDeclaredUpdate(
    String key,
    Object? value, {
    required bool increment,
    Object? oldValue = _unsupported,
  }) {
    // 插件已在声明阶段去掉自己的根包装，核心只校验路径。
    final safeKey = key;
    if (safeKey.isEmpty ||
        safeKey.length > 160 ||
        !_simplePath.hasMatch(safeKey)) {
      warn('声明式变量更新路径无效或过长，已跳过。');
      return;
    }
    Object? safeValue;
    try {
      safeValue = freezeRuleValue(_normalizeMacros(value));
    } on FormatException {
      warn('声明式变量更新值过深或不是有限 JSON 数据，已跳过。');
      return;
    }
    if (increment && _isValueWithDescription(_defaultAt(safeKey))) {
      warn('变量 `$safeKey` 是带说明的二元组，增量请在规则中手动改写第 0 项。');
      return;
    }
    if (!increment) safeValue = _keepDescription(safeKey, safeValue);
    if (increment && parseRuleNumber(safeValue) == null) {
      warn('变量 `$safeKey` 的增量必须是有限数字，已跳过。');
      return;
    }
    final field = fields[safeKey];
    if (field != null &&
        (field.readOnly ||
            field.isDerived ||
            (increment && field.type != VariableValueType.number) ||
            (!increment && !field.acceptsValue(safeValue)))) {
      warn('变量 `$safeKey` 的更新与已有模式不兼容，已跳过。');
      return;
    }
    Object? safeOldValue;
    if (!identical(oldValue, _unsupported)) {
      try {
        safeOldValue = freezeRuleValue(_normalizeMacros(oldValue));
      } on FormatException {
        warn('声明式变量更新的旧值过深或不是有限 JSON 数据，已跳过。');
        return;
      }
    }
    if (field == null) _register(safeKey, safeValue, isDefault: false);
    _addRule(
      kind: 'update',
      identity:
          '$safeKey\u0000${increment ? 'increment:${parseRuleNumber(safeValue)}' : jsonEncode(safeValue)}'
          '${identical(oldValue, _unsupported) ? '' : ' ${jsonEncode(safeOldValue)}'}',
      name: increment ? '变量增量：${_short(safeKey)}' : '更新变量：${_short(safeKey)}',
      trigger: RuleTriggerEvent.afterReply,
      conditions: [
        if (!identical(oldValue, _unsupported))
          RuleCondition(
            path: 'variables.$safeKey',
            operator: RuleConditionOperator.eq,
            value: safeOldValue,
          ),
      ],
      actions: [
        if (increment)
          RuleAction.incrementVariable(
            key: safeKey,
            delta: parseRuleNumber(safeValue)!,
          )
        else
          RuleAction.setVariable(key: safeKey, value: safeValue),
      ],
    );
  }

  static final _angleMacro = RegExp(r'<\s*(user|char|bot)\s*>', caseSensitive: false);

  /// 把字符串值里的 `<user>`/`<char>` 统一成 `{{user}}`/`{{char}}`，与宏展开器同一写法。
  static Object? _normalizeMacros(Object? node) {
    if (node is String) {
      return node.replaceAllMapped(
        _angleMacro,
        (match) => match[1]!.toLowerCase() == 'user' ? '{{user}}' : '{{char}}',
      );
    }
    if (node is Map) {
      return {
        for (final entry in node.entries)
          entry.key: _normalizeMacros(entry.value),
      };
    }
    if (node is List) return [for (final item in node) _normalizeMacros(item)];
    return node;
  }

  /// MVU 的 `[值, "说明"]` 二元组。
  static bool _isValueWithDescription(Object? value) =>
      value is List &&
      value.length == 2 &&
      value[1] is String &&
      value[0] is! List &&
      value[0] is! Map;

  /// 读取已登记字段在 [key] 处的初值，穿过对象字段的默认值。
  Object? _defaultAt(String key) {
    final exact = fields[key];
    if (exact != null) return exact.defaultValue;
    final parts = key.split('.');
    Object? node = fields[parts.first]?.defaultValue;
    for (final part in parts.skip(1)) {
      if (node is! Map) return null;
      node = node[part];
    }
    return node;
  }

  /// 旧值是二元组且新值是标量时，只替换第 0 项并保留说明文字。
  Object? _keepDescription(String key, Object? value) {
    final old = _defaultAt(key);
    if (_isValueWithDescription(old) && value is! List && value is! Map) {
      return List<Object?>.unmodifiable([value, (old as List)[1]]);
    }
    return value;
  }

  void _register(String key, Object? value, {bool isDefault = true}) {
    if (key.trim().isEmpty || key.length > 160) {
      warn('有变量键为空或过长，已跳过。');
      return;
    }
    if (fields.containsKey(key)) {
      if (isDefault) warn('有重复的初始变量，已保留先出现的定义。');
      return;
    }
    if (fields.length >= _limit) {
      warn('变量草稿数量超过上限，超出的字段已跳过。');
      return;
    }
    try {
      final safeValue = freezeRuleValue(value);
      // null 无法推断类型，保留在赋值动作中，不猜测字段类型。
      if (safeValue == null) {
        if (isDefault) warn('有变量初值为 null，无法推断类型，已跳过字段。');
        return;
      }
      fields[key] = VariableFieldSchema(
        key: key,
        label: key,
        type: switch (safeValue) {
          num() => VariableValueType.number,
          bool() => VariableValueType.boolean,
          List() => VariableValueType.list,
          Map() => VariableValueType.object,
          _ => VariableValueType.string,
        },
        defaultValue: isDefault ? safeValue : null,
      );
    } on FormatException {
      warn('有变量的值过深或不是有限 JSON 数据，已跳过。');
    }
  }

  void _addRule({
    required String kind,
    required String identity,
    required String name,
    required RuleTriggerEvent trigger,
    List<RuleCondition> conditions = const [],
    List<RuleAction> actions = const [],
  }) {
    final id = _id(kind, identity);
    if (rules.containsKey(id)) return;
    if (rules.length >= _limit) {
      warn('规则草稿数量超过上限，超出的规则已跳过。');
      return;
    }
    rules[id] = RuleDefinition(
      id: id,
      name: _short(name),
      enabled: false,
      trigger: trigger,
      conditions: List.unmodifiable(conditions),
      actions: List.unmodifiable(actions),
    );
  }

  static String _id(String kind, String source) {
    var hash = 0x811c9dc5;
    for (final unit in source.codeUnits) {
      hash = ((hash ^ unit) * 0x01000193) & 0xffffffff;
    }
    return 'imported_${kind}_${hash.toRadixString(16)}';
  }

  static String _short(String text) => text.runes.length <= 100
      ? text
      : '${String.fromCharCodes(text.runes.take(100))}…';
}
