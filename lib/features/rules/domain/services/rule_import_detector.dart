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
      draft.finish();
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
  static final _initTag = RegExp(
    r'\[initvar\]|<initvar>',
    caseSensitive: false,
  );
  static final _initBlock = RegExp(
    r'\[initvar\]([\s\S]*?)\[/initvar\]|<initvar>([\s\S]*?)</initvar>',
    caseSensitive: false,
  );
  static final _updateTag = RegExp(r'<UpdateVariable>', caseSensitive: false);
  static final _updateBlock = RegExp(
    r'<UpdateVariable>([\s\S]*?)</UpdateVariable>',
    caseSensitive: false,
  );
  static final _setStart = RegExp(r'_\s*\.\s*set\s*\(');
  static final _dynamic = RegExp(
    r'\b(?:(eval|Function|fetch|setTimeout|setInterval|import|require)\s*\(|'
    r'(XMLHttpRequest|WebSocket|SillyTavern)\b|(window|document)\s*\.)',
  );
  static final _additionalMvu = RegExp(
    r'_\s*\.\s*(?:assign|insert|remove|unset|delete|add)\s*\(',
  );
  static final _simplePath = RegExp(r'^[^\s.\[\]\x00]+(?:\.[^\s.\[\]\x00]+)*$');
  static final _yamlLine = RegExp(
    r'^( *)([^\s:#\[\]{}&*!|>][^:]*):(?:[ \t]+(.*)|\s*)$',
  );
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
  final _sets = <(String, Object?, Object?)>[];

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
    final initEntry =
        content is String && name != null && _initTag.hasMatch(name);
    if (initEntry) {
      features.add('mvu_initvar');
      if (!_initBlock.hasMatch(content)) _initBody(content);
    } else if (kind == 'entry' && content is String) {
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
      } else if ((key == 'initvar' ||
              (key == 'variables' && kind != 'helper')) &&
          value is Map) {
        features.add('initvar_object');
        _registerFields(value);
      } else if (value is Map || value is List) {
        inspectChild(value, kind == 'script' ? kind : null);
      } else if (initEntry &&
          key != 'content' &&
          key != 'code' &&
          key != 'script') {
        continue;
      } else if (value is String &&
          (key == 'content' ||
              key == 'code' ||
              key == 'script' ||
              _initTag.hasMatch(value) ||
              _setStart.hasMatch(value))) {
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
        _initTag.hasMatch(content) ||
        _setStart.hasMatch(content) ||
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
    for (final match in _initBlock.allMatches(text)) {
      features.add('mvu_initvar');
      _initBody(match[1] ?? match[2]!);
    }
    for (final match in _updateBlock.allMatches(text)) {
      features.add('mvu_update_variable');
      _updateBody(match[1] ?? match[2] ?? '');
    }
    final withoutBlocks = text
        .replaceAll(_initBlock, ' ')
        .replaceAll(_updateBlock, ' ');
    if (_updateTag.hasMatch(withoutBlocks)) {
      features.add('mvu_update_variable');
      warn('发现没有结束标记的 <UpdateVariable>；仅完整 JSON 更新块可转换。');
    }
    final script = withoutBlocks;
    if (_initTag.hasMatch(script)) {
      features.add('mvu_initvar');
      warn('发现没有结束标记的 [initvar]；请提供完整块或世界书条目。');
    }
    if (_additionalMvu.hasMatch(script)) {
      warn('仅支持静态 _.set；其他 MVU 更新命令已跳过。');
    }
    if (_dynamic.hasMatch(script)) {
      features.add('non_translatable_js');
      warn('检测到动态 JS、网络或页面 API，无法自动迁移。');
    }
    for (var index = 0; index < script.length;) {
      final char = script[index];
      final match =
          char == '_' &&
              (index == 0 || !_identifierChar.hasMatch(script[index - 1]))
          ? _setStart.matchAsPrefix(script, index)
          : null;
      if (char == '"' || char == "'" || char == '`') {
        index = _afterQuote(script, index);
      } else if (script.startsWith('//', index)) {
        final end = script.indexOf('\n', index + 2);
        index = end < 0 ? script.length : end + 1;
      } else if (script.startsWith('/*', index)) {
        final end = script.indexOf('*/', index + 2);
        index = end < 0 ? script.length : end + 2;
      } else if (match != null) {
        features.add('mvu_lodash_set');
        final call = _splitCall(script, match.end);
        if (call == null) {
          warn('有 _.set 语句缺少右括号或参数过长，已跳过。');
          index = match.end;
        } else {
          _inspectSet(call.$1);
          index = call.$2;
        }
      } else {
        index++;
      }
    }
  }

  void _updateBody(String source) {
    var body = source.trim();
    if (body.startsWith('```') && body.endsWith('```')) {
      final firstLine = body.indexOf('\n');
      if (firstLine > 0 && firstLine < body.length - 3) {
        body = body.substring(firstLine + 1, body.length - 3).trim();
      }
    }
    final decoded = _decode(body);
    if (decoded is! Map) {
      warn('<UpdateVariable> 只接受 JSON 对象；表达式与脚本内容未执行、未导入。');
      return;
    }
    _inspectDeclaredUpdates(decoded);
  }

  void _inspectDeclaredUpdates(Map updates, [String prefix = '']) {
    for (final entry in updates.entries) {
      if (entry.key is! String) {
        warn('声明式变量更新包含非文本键，已跳过。');
        continue;
      }
      var key = entry.key as String;
      if (prefix.isEmpty &&
          const {'stat_data', 'variables', 'mvu_data'}.contains(key)) {
        if (entry.value is Map) _inspectDeclaredUpdates(entry.value as Map);
        continue;
      }
      key = prefix.isEmpty ? key : '$prefix.$key';
      final value = entry.value;
      if (value is Map && value.length == 1 && value.keys.single is String) {
        final operation = value.keys.single as String;
        final operand = value[operation];
        if (const {'\$set', 'set'}.contains(operation)) {
          _addDeclaredUpdate(key, operand, increment: false);
          continue;
        }
        if (const {'\$add', '\$increment', '\$增量'}.contains(operation)) {
          _addDeclaredUpdate(key, operand, increment: true);
          continue;
        }
        warn('变量 `$key` 使用不支持的更新操作 `$operation`，已跳过。');
        continue;
      }
      _addDeclaredUpdate(key, value, increment: false);
    }
  }

  void _addDeclaredUpdate(
    String key,
    Object? value, {
    required bool increment,
  }) {
    final safeKey = key.startsWith('stat_data.')
        ? key.substring('stat_data.'.length)
        : key;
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
    if (field == null) _register(safeKey, safeValue, isDefault: false);
    _addRule(
      kind: 'update',
      identity:
          '$safeKey\u0000${increment ? 'increment:${parseRuleNumber(safeValue)}' : jsonEncode(safeValue)}',
      name: increment ? '变量增量：${_short(safeKey)}' : '更新变量：${_short(safeKey)}',
      trigger: RuleTriggerEvent.afterReply,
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

  static final _identifierChar = RegExp(r'[A-Za-z0-9_$.]');

  void _inspectSet(List<String> args) {
    final offset =
        args.length == 3 &&
            const {'stat_data', 'variables', 'mvu_data'}.contains(args.first)
        ? 1
        : 0;
    final checksOldValue = offset == 0 && args.length == 3;
    if (args.length != offset + 2 && !checksOldValue) {
      warn('有 _.set 使用动态对象或不支持的参数，已跳过。');
      return;
    }
    final path = _literal(args[offset]);
    final value = _literal(args.last);
    final oldValue = checksOldValue ? _literal(args[1]) : _unsupported;
    if (path is! String ||
        path.length > 160 ||
        !_simplePath.hasMatch(path) ||
        identical(value, _unsupported) ||
        (checksOldValue && identical(oldValue, _unsupported))) {
      warn('有 _.set 使用动态表达式或非点分隔路径，已跳过。');
      return;
    }
    final key = offset == 1 && path.startsWith('stat_data.')
        ? path.substring('stat_data.'.length)
        : path;
    if (_sets.length >= _limit) {
      warn('发现过多 _.set 调用，超出的调用已跳过。');
      return;
    }
    _sets.add((key, value, oldValue));
  }

  void finish() {
    for (final (key, value, oldValue) in _sets) {
      Object? safeValue;
      Object? safeOldValue;
      try {
        safeValue = _keepDescription(key, freezeRuleValue(_normalizeMacros(value)));
        if (!identical(oldValue, _unsupported)) {
          safeOldValue = freezeRuleValue(_normalizeMacros(oldValue));
        }
      } on FormatException {
        warn('有 _.set 的值过深或不是有限 JSON 数据，已跳过。');
        continue;
      }
      final parts = key.split('.');
      final exact = fields[key];
      final root = fields[parts.first];
      if (exact != null && !exact.acceptsValue(safeValue)) {
        warn('有 _.set 的值与已有变量类型不符，已跳过。');
        continue;
      }
      if (exact == null && parts.length > 1 && root != null) {
        if (root.type != VariableValueType.object) {
          warn('有 _.set 的路径穿过了非对象变量，已跳过。');
          continue;
        }
        Object? next = root.defaultValue;
        var compatible = true;
        for (final part in parts.skip(1).take(parts.length - 2)) {
          next = next is Map ? next[part] : null;
          if (next != null && next is! Map) {
            compatible = false;
            break;
          }
        }
        if (!compatible) {
          warn('有 _.set 的路径穿过了数组或标量，原路径未转换。');
          continue;
        }
      } else if (exact == null) {
        _register(key, safeValue, isDefault: false);
      }
      _addRule(
        kind: 'set',
        identity:
            '$key\u0000${identical(oldValue, _unsupported) ? 'any' : jsonEncode(safeOldValue)}\u0000${jsonEncode(safeValue)}',
        name: '设置变量：${_short(key)}',
        trigger: RuleTriggerEvent.afterReply,
        conditions: [
          if (!identical(oldValue, _unsupported))
            RuleCondition(
              path: 'variables.$key',
              operator: RuleConditionOperator.eq,
              value: safeOldValue,
            ),
        ],
        actions: [RuleAction.setVariable(key: key, value: safeValue)],
      );
    }
    if (rules.values.any((rule) => rule.id.startsWith('imported_set_'))) {
      warn('_.set 草稿只保留字面量赋值和可确认的旧值条件，原脚本的事件、MVU 包装值及其他条件需要手动复核。');
    }
  }

  void _initBody(String source) {
    var body = source.trim();
    if (body.startsWith('```') && body.endsWith('```')) {
      final firstLine = body.indexOf('\n');
      if (firstLine > 0 && firstLine < body.length - 3) {
        body = body.substring(firstLine + 1, body.length - 3).trim();
      }
    }
    final decoded = _decode(body);
    if (decoded is Map) {
      _registerFields(decoded);
      return;
    }
    // 以 `{` 开头的正文只按 JSON 读；按行退回 YAML 会拆出损坏的变量树。
    if (body.startsWith('{')) {
      warn('[initvar] 的 JSON 正文无法解析，请检查括号和逗号。');
      return;
    }
    final yaml = _simpleYaml(body);
    if (yaml != null && yaml.isNotEmpty) {
      _registerFields(yaml);
    } else {
      warn('无法读取 [initvar]。支持 JSON 对象及简单 YAML 映射；请将复杂 YAML 转成 JSON。');
    }
  }

  void _registerFields(Map values) {
    if (_isLineSplitJson(values)) {
      features.add('mvu_corrupted_tree');
      warn('发现旧版把 JSON 按行误拆的损坏变量树，已忽略；变量以 [initvar] 原文为准。');
      return;
    }
    final clean = _normalizeMacros(_stripMeta(values)) as Map;
    for (final entry in clean.entries) {
      if (entry.key is String) _register(entry.key as String, entry.value);
    }
  }

  /// 旧版按行拆 JSON 的树：键全部带引号，且有值是孤立的 `{` 或 `[`。
  static bool _isLineSplitJson(Map values) =>
      values.isNotEmpty &&
      values.keys.every((key) => key is String && key.startsWith('"')) &&
      values.values.any((value) => value == '{' || value == '[');

  /// 递归剥除 MVU 的 `$meta` 元数据键。
  static Object? _stripMeta(Object? node) {
    if (node is Map) {
      return {
        for (final entry in node.entries)
          if (entry.key != r'$meta') entry.key: _stripMeta(entry.value),
      };
    }
    if (node is List) return [for (final item in node) _stripMeta(item)];
    return node;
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

  static int _afterQuote(String text, int index) {
    final quote = text[index++];
    while (index < text.length) {
      final char = text[index++];
      if (char == quote) return index;
      if (char == '\\' && index < text.length) index++;
    }
    return index;
  }

  static (List<String>, int)? _splitCall(String text, int start) {
    final args = <String>[];
    final stack = <String>[')'];
    var argStart = start;
    for (
      var index = start;
      index < text.length && index - start <= 8192;
      index++
    ) {
      final char = text[index];
      if (char == '"' || char == "'" || char == '`') {
        index = _afterQuote(text, index) - 1;
      } else if (char == '(' || char == '[' || char == '{') {
        stack.add(switch (char) {
          '(' => ')',
          '[' => ']',
          _ => '}',
        });
      } else if (char == ')' || char == ']' || char == '}') {
        if (stack.removeLast() != char) return null;
        if (stack.isEmpty) {
          args.add(text.substring(argStart, index).trim());
          return (args, index + 1);
        }
      } else if (char == ',' && stack.length == 1) {
        args.add(text.substring(argStart, index).trim());
        argStart = index + 1;
      }
    }
    return null;
  }

  static Object? _literal(String raw) {
    final value = _decode(raw);
    if (!identical(value, _unsupported)) return value;
    if (raw.length < 2 || !raw.startsWith("'") || !raw.endsWith("'")) {
      return _unsupported;
    }
    final buffer = StringBuffer();
    for (var i = 1; i < raw.length - 1; i++) {
      final ch = raw[i];
      if (ch == "'" || ch == '\n' || ch == '\r') return _unsupported;
      if (ch != '\\') {
        buffer.write(ch);
        continue;
      }
      if (++i >= raw.length - 1) return _unsupported;
      final escape = switch (raw[i]) {
        "'" || '"' || '\\' => raw[i],
        'n' => '\n',
        'r' => '\r',
        't' => '\t',
        _ => null,
      };
      if (escape == null) return _unsupported;
      buffer.write(escape);
    }
    return buffer.toString();
  }

  static Map<String, Object?>? _simpleYaml(String body) {
    final root = <String, Object?>{};
    final stack = <({int indent, Map<String, Object?> map})>[];
    Map<String, Object?>? pending;
    for (final raw in body.split('\n')) {
      final line = raw.trimRight();
      if (line.isEmpty || line.trimLeft().startsWith('#')) continue;
      final match = _yamlLine.firstMatch(line);
      if (match == null) return null;
      final indent = match[1]!.length;
      if (stack.isEmpty) {
        stack.add((indent: indent, map: root));
      } else if (indent > stack.last.indent) {
        if (pending == null || stack.length >= 32) return null;
        stack.add((indent: indent, map: pending));
      } else {
        while (stack.isNotEmpty && indent < stack.last.indent) {
          stack.removeLast();
        }
        if (stack.isEmpty || indent != stack.last.indent) return null;
      }
      final rawKey = match[2]!.trim();
      final parsedKey = _literal(rawKey);
      final key = parsedKey is String ? parsedKey : rawKey;
      if (key.isEmpty || stack.last.map.containsKey(key)) return null;
      final value = _stripYamlComment(match[3] ?? '').trim();
      if (value.isEmpty) {
        pending = <String, Object?>{};
        stack.last.map[key] = pending;
      } else {
        pending = null;
        final parsed = _literal(value);
        if (!identical(parsed, _unsupported)) {
          stack.last.map[key] = parsed;
        } else if (RegExp(r'''^[^\s\[\]{}&*!|>"'`%@]|^$''').hasMatch(value) &&
            !value.contains(': ')) {
          stack.last.map[key] = value;
        } else {
          return null;
        }
      }
    }
    return root;
  }

  static String _stripYamlComment(String value) {
    for (var index = 0; index < value.length; index++) {
      if (value[index] == '"' || value[index] == "'") {
        index = _afterQuote(value, index) - 1;
      } else if (value[index] == '#' &&
          (index == 0 || value[index - 1] == ' ')) {
        return value.substring(0, index);
      }
    }
    return value;
  }
}
