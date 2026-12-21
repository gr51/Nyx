// 按插件提供的块、初值对象和静态调用描述导入变量声明，坏字段与坏调用独立诊断并继续扫描。
part of 'nyx_declarative_extensions.dart';

const _syntaxRuleBlockLimit = 4096;
const _syntaxRuleDeclarationLimit = 8192;

final class _RuleSyntaxBlock {
  const _RuleSyntaxBlock(
    this.pattern,
    this.mode,
    this.feature,
    this.simpleYaml,
    this.group,
  );
  final _BlockPattern pattern;
  final String mode;
  final String feature;
  final bool simpleYaml;
  final String? group;
}

/// 外部标签、根包装、键和操作名均来自包描述；这里只解释静态数据，不运行脚本。
final class _SyntaxRuleInterpreter implements RuleImportBlockInterpreter {
  const _SyntaxRuleInterpreter({
    required this.id,
    required this.blocks,
    required this.commands,
    required this.commandFeature,
    required this.nodeObjectKeys,
    required this.nodeExclusions,
    required this.labelPatterns,
    required this.stripKeys,
    required this.rootWrappers,
    required this.pathPrefixes,
    required this.objectOperations,
    required this.objectFeature,
    required this.corruptedTreeFeature,
    required this.scriptKeys,
    required this.helperKeys,
    required this.dynamicIdentifiers,
    required this.ignoreCase,
  });

  @override
  final String id;
  @override
  final Set<String> scriptKeys;
  @override
  final Set<String> helperKeys;
  @override
  final Set<String> dynamicIdentifiers;
  final List<_RuleSyntaxBlock> blocks;
  final _CommandSyntax? commands;
  final String commandFeature;
  final List<String> nodeObjectKeys;
  final Map<String, List<String>> nodeExclusions;
  final List<String> labelPatterns;
  final Set<String> stripKeys;
  final Set<String> rootWrappers;
  final List<String> pathPrefixes;
  final Map<String, String> objectOperations;
  final String objectFeature;
  final String? corruptedTreeFeature;
  final bool ignoreCase;

  static _SyntaxRuleInterpreter read(String id, Object? value) {
    final data = _object(value, {
      'blocks',
      'commands',
      'commandFeature',
      'nodeObjectKeys',
      'nodeExclusions',
      'labelPatterns',
      'stripKeys',
      'rootWrappers',
      'pathPrefixes',
      'objectOperations',
      'objectFeature',
      'corruptedTreeFeature',
      'scriptKeys',
      'helperKeys',
      'dynamicIdentifiers',
      'ignoreCase',
    });
    final rawBlocks = data['blocks'] ?? const [];
    if (rawBlocks is! List || rawBlocks.length > 8) {
      throw const FormatException('Expected bounded rule block array');
    }
    final blocks = <_RuleSyntaxBlock>[];
    for (final raw in rawBlocks) {
      final block = _object(raw, {
        'pattern',
        'mode',
        'feature',
        'simpleYaml',
        'group',
      });
      final mode = block['mode'];
      if (!{
        'initialObject',
        'operationObject',
        'declarations',
      }.contains(mode)) {
        throw const FormatException('Unknown rule block mode');
      }
      blocks.add(
        _RuleSyntaxBlock(
          _BlockPattern.read(
            block['pattern'],
            inputLimit: _syntaxRuleInputLimit,
            payloadLimit: _syntaxRuleInputLimit,
          ),
          mode as String,
          _string(block['feature'], 128),
          _boolean(block, 'simpleYaml'),
          _optionalString(block, 'group', 128),
        ),
      );
    }
    final keys = _syntaxStringList(data['nodeObjectKeys'], 16, 128);
    final rawExclusions = data['nodeExclusions'] ?? const <String, Object?>{};
    if (rawExclusions is! Map ||
        rawExclusions.length > 16 ||
        rawExclusions.keys.any((key) => !keys.contains(key))) {
      throw const FormatException('Invalid node exclusions');
    }
    if (blocks.isEmpty && !data.containsKey('commands') && keys.isEmpty) {
      throw const FormatException('Expected rule syntax');
    }
    return _SyntaxRuleInterpreter(
      id: id,
      blocks: List.unmodifiable(blocks),
      commands: data.containsKey('commands')
          ? _CommandSyntax.read(data['commands'])
          : null,
      commandFeature:
          _optionalString(data, 'commandFeature', 128) ?? 'literal_assignment',
      nodeObjectKeys: keys,
      nodeExclusions: Map.unmodifiable({
        for (final entry in rawExclusions.entries)
          entry.key as String: _syntaxStringList(entry.value, 16, 128),
      }),
      labelPatterns: _syntaxStringList(data['labelPatterns'], 8, 128),
      stripKeys: _syntaxStringList(data['stripKeys'], 16, 128).toSet(),
      rootWrappers: _syntaxStringList(data['rootWrappers'], 16, 128).toSet(),
      pathPrefixes: _syntaxStringList(data['pathPrefixes'], 16, 128),
      objectOperations: data.containsKey('objectOperations')
          ? _syntaxOperations(data['objectOperations'])
          : const {},
      objectFeature:
          _optionalString(data, 'objectFeature', 128) ?? 'initial_object',
      corruptedTreeFeature: _optionalString(data, 'corruptedTreeFeature', 128),
      scriptKeys: Set.unmodifiable(
        _syntaxStringList(data['scriptKeys'], 16, 128),
      ),
      helperKeys: Set.unmodifiable(
        _syntaxStringList(data['helperKeys'], 16, 128),
      ),
      dynamicIdentifiers: Set.unmodifiable(
        _syntaxStringList(data['dynamicIdentifiers'], 16, 128),
      ),
      ignoreCase: _boolean(data, 'ignoreCase'),
    );
  }

  bool _contains(String source, String token) => ignoreCase
      ? RegExp(RegExp.escape(token), caseSensitive: false).hasMatch(source)
      : source.contains(token);

  @override
  bool ownsText(String text) =>
      blocks.any(
        (block) => block.pattern.find(text, block.pattern.prefix) >= 0,
      ) ||
      commands?.hasCall(text) == true;

  @override
  RuleImportBlockResult interpret(String text) {
    if (text.length > _syntaxRuleInputLimit) {
      return RuleImportBlockResult(
        remaining: text,
        warnings: const ['变量指令超过静态导入上限，已保留原文。'],
      );
    }
    if (!ownsText(text)) return const RuleImportBlockResult();
    final declarations = <RuleImportDeclaration>[];
    final features = <String>{};
    final warnings = <String>{};
    final framed = <({int start, int end, String payload, int spec})>[];
    // 逐块收集；尾部未闭合只诊断尾部，不撤销前面完整的块。
    for (var index = 0; index < blocks.length; index++) {
      final spec = blocks[index];
      var cursor = 0;
      while (true) {
        final start = spec.pattern.find(text, spec.pattern.prefix, cursor);
        if (start < 0) break;
        features.add(spec.feature);
        final body = start + spec.pattern.prefix.length;
        final close = spec.pattern.find(text, spec.pattern.suffix, body);
        if (close < 0) {
          warnings.add('变量指令块未闭合，已保留尾部原文。');
          break;
        }
        if (framed.length >= _syntaxRuleBlockLimit) {
          return RuleImportBlockResult(
            remaining: text,
            features: List.unmodifiable(features),
            warnings: const ['变量指令块数量超过静态导入上限，本次未导入。'],
          );
        }
        final end = close + spec.pattern.suffix.length;
        framed.add((
          start: start,
          end: end,
          payload: text.substring(body, close),
          spec: index,
        ));
        cursor = end;
      }
    }
    int groupOrder(int index) {
      final group = blocks[index].group;
      return group == null
          ? index
          : blocks.indexWhere((block) => block.group == group);
    }

    framed.sort((a, b) {
      final order = groupOrder(a.spec).compareTo(groupOrder(b.spec));
      return order != 0 ? order : a.start.compareTo(b.start);
    });
    final removed = <({int start, int end})>[];
    for (final block in framed) {
      if (removed.any(
        (range) => block.start < range.end && block.end > range.start,
      )) {
        warnings.add('变量指令块互相重叠，已保留重叠原文。');
        continue;
      }
      try {
        final parsed = _body(
          block.payload,
          blocks[block.spec],
          warnings,
          features,
        );
        if (declarations.length + parsed.length > _syntaxRuleDeclarationLimit) {
          return RuleImportBlockResult(
            remaining: text,
            features: List.unmodifiable(features),
            warnings: const ['变量声明数量超过静态导入上限，本次未导入。'],
          );
        }
        declarations.addAll(parsed);
        removed.add((start: block.start, end: block.end));
      } on FormatException {
        warnings.add('变量指令块含无效、过深或超限数据，已保留原文。');
      }
    }
    removed.sort((a, b) => a.start.compareTo(b.start));
    final output = StringBuffer();
    var at = 0;
    for (final range in removed) {
      output.write(text.substring(at, range.start));
      output.write(' ');
      at = range.end;
    }
    output.write(text.substring(at));
    final remaining = output.toString();
    final grammar = commands;
    if (grammar != null) {
      for (final call in grammar.scanAssignments(
        remaining,
        onInvalid: () {
          warnings.add('静态变量调用包含动态表达式、未知命令或无效参数，已跳过该调用。');
        },
      )) {
        features.add(commandFeature);
        if (declarations.length >= _syntaxRuleDeclarationLimit) {
          return RuleImportBlockResult(
            remaining: text,
            features: List.unmodifiable(features),
            warnings: const ['变量声明数量超过静态导入上限，本次未导入。'],
          );
        }
        try {
          if (call.operation != 'set') {
            throw const FormatException('Expected assignment');
          }
          declarations.add(
            RuleImportDeclaration(
              key: _key(call.path),
              value: _freezeSyntaxRuleValue(call.value),
              oldValue: call.checksOldValue
                  ? _freezeSyntaxRuleValue(call.oldValue)
                  : null,
              checksOldValue: call.checksOldValue,
            ),
          );
        } on FormatException {
          warnings.add('静态变量调用的路径或值无效，已跳过该调用。');
        }
      }
    }
    return RuleImportBlockResult(
      remaining: remaining,
      declarations: List.unmodifiable(declarations),
      features: List.unmodifiable(features),
      warnings: List.unmodifiable(warnings),
    );
  }

  @override
  RuleImportNodeResult interpretNode(
    Map node, {
    String? kind,
    String? label,
    String? content,
  }) {
    final declarations = <RuleImportDeclaration>[];
    final features = <String>{};
    final warnings = <String>{};
    var handled = false;
    if (content != null &&
        label != null &&
        labelPatterns.any((token) => _contains(label, token)) &&
        !blocks.any(
          (block) =>
              block.pattern.find(content, block.pattern.prefix) >= 0 &&
              block.pattern.find(content, block.pattern.suffix) >= 0,
        )) {
      handled = true;
      final initial = blocks
          .where((block) => block.mode == 'initialObject')
          .firstOrNull;
      if (initial != null) {
        features.add(initial.feature);
        try {
          declarations.addAll(_body(content, initial, warnings, features));
        } on FormatException {
          warnings.add('初始变量节点无效或超出静态导入上限。');
        }
      }
    }
    // 只校验解释器负责的字段；无关脚本或元数据不消耗变量值的预算。
    for (final key in nodeObjectKeys) {
      final raw = node[key];
      if (raw is! Map || (nodeExclusions[key]?.contains(kind) ?? false)) {
        continue;
      }
      handled = true;
      features.add(objectFeature);
      try {
        declarations.addAll(_initial(raw, warnings, features));
      } on FormatException {
        warnings.add('初始变量对象无效或超出静态导入上限。');
      }
    }
    if (declarations.length > _syntaxRuleDeclarationLimit) {
      declarations.clear();
      warnings.add('变量声明数量超过静态导入上限，本次未导入。');
    }
    return RuleImportNodeResult(
      handled: handled,
      declarations: List.unmodifiable(declarations),
      features: List.unmodifiable(features),
      warnings: List.unmodifiable(warnings),
    );
  }

  List<RuleImportDeclaration> _body(
    String source,
    _RuleSyntaxBlock spec,
    Set<String> warnings,
    Set<String> features,
  ) {
    if (source.length > _syntaxRuleInputLimit) {
      throw const FormatException('Rule input limit');
    }
    var text = source.trim();
    if (text.startsWith('```') && text.endsWith('```')) {
      final newline = text.indexOf('\n');
      if (newline > 0 && newline < text.length - 3) {
        text = text.substring(newline + 1, text.length - 3).trim();
      }
    }
    Object? value;
    try {
      value = _syntaxRuleJson(text);
    } on FormatException {
      if (spec.mode != 'initialObject' ||
          !spec.simpleYaml ||
          text.startsWith('{')) {
        rethrow;
      }
      value = _simpleSyntaxYaml(text);
    }
    if (spec.mode == 'declarations') return _declarations(value);
    if (value is! Map) {
      if (spec.mode == 'initialObject' &&
          spec.simpleYaml &&
          !text.startsWith('{')) {
        value = _simpleSyntaxYaml(text);
      } else {
        throw const FormatException('Expected rule object');
      }
    }
    return spec.mode == 'initialObject'
        ? _initial(value, warnings, features)
        : _operations(value, warnings);
  }

  List<RuleImportDeclaration> _initial(
    Map values,
    Set<String> warnings,
    Set<String> features,
  ) {
    if (values.isNotEmpty &&
        values.keys.every((key) => key is String && key.startsWith('"')) &&
        values.values.any((value) => value == '{' || value == '[')) {
      final feature = corruptedTreeFeature;
      if (feature != null) features.add(feature);
      warnings.add('发现按行误拆的变量树，已忽略该对象；请使用完整初值正文。');
      return const [];
    }
    if (values.length > _syntaxRuleDeclarationLimit) {
      throw const FormatException('Initial declaration limit');
    }
    final budget = _SyntaxRuleValueBudget();
    final result = <RuleImportDeclaration>[];
    for (final entry in values.entries) {
      final key = entry.key;
      if (key is! String || _unsafeSyntaxKeys.contains(key)) {
        warnings.add('初始变量包含非文本键或不安全键，已跳过该字段。');
        continue;
      }
      if (stripKeys.contains(key)) continue;
      budget.units += key.length;
      if (budget.units > _syntaxRuleInputLimit) {
        throw const FormatException('Initial variable text limit');
      }
      // 初值登记的是原始顶层键；更新路径的根前缀不能用于初值键。
      if (key.trim().isEmpty || key.length > 160) {
        warnings.add('初始变量键为空或过长，已跳过该字段。');
        continue;
      }
      try {
        result.add(
          RuleImportDeclaration(
            key: key,
            value: _freezeSyntaxRuleValue(
              entry.value,
              stripKeys: stripKeys,
              budget: budget,
            ),
            defaultValue: true,
          ),
        );
      } on FormatException {
        warnings.add('初始变量值无效、过深或超限，已跳过该字段。');
      }
    }
    return result;
  }

  List<RuleImportDeclaration> _operations(
    Map values,
    Set<String> warnings, [
    int depth = 0,
  ]) {
    if (depth > _syntaxRuleDepthLimit) {
      throw const FormatException('Rule nesting limit');
    }
    final result = <RuleImportDeclaration>[];
    for (final entry in values.entries) {
      if (entry.key is! String) {
        warnings.add('变量更新包含非文本键，已跳过该字段。');
        continue;
      }
      if (rootWrappers.contains(entry.key)) {
        if (entry.value is Map) {
          result.addAll(_operations(entry.value as Map, warnings, depth + 1));
        }
        continue;
      }
      try {
        var value = entry.value;
        var increment = false;
        if (value is Map && value.length == 1) {
          final operation = objectOperations[value.keys.single];
          if (!{'set', 'add'}.contains(operation)) {
            warnings.add('变量更新使用未知操作，已跳过该字段。');
            continue;
          }
          increment = operation == 'add';
          value = value.values.single;
        }
        if (increment && parseRuleNumber(value) == null) {
          throw const FormatException('Expected finite increment');
        }
        result.add(
          RuleImportDeclaration(
            key: _key(entry.key as String),
            value: _freezeSyntaxRuleValue(value),
            increment: increment,
          ),
        );
      } on FormatException {
        warnings.add('变量更新路径或值无效，已跳过该字段。');
      }
      if (result.length > _syntaxRuleDeclarationLimit) {
        throw const FormatException('Declaration limit');
      }
    }
    return result;
  }

  String _key(String source) {
    // 先校验原路径，避免去掉前缀后意外接受本来超过旧模型上限的键。
    if (source.length > 160 || !_declarationKey.hasMatch(source)) {
      throw const FormatException('Invalid declaration path');
    }
    var value = source;
    for (final prefix in pathPrefixes) {
      if (value.startsWith(prefix)) {
        value = value.substring(prefix.length);
        break;
      }
    }
    if (value.isEmpty ||
        !_declarationKey.hasMatch(value) ||
        value.split('.').any(_unsafeSyntaxKeys.contains)) {
      throw const FormatException('Invalid variable declaration path');
    }
    return value;
  }
}

Object? _syntaxRuleJson(String source) => _syntaxJson(
  source,
  maxUnits: _syntaxRuleInputLimit,
  maxDepth: _syntaxRuleDepthLimit + 3,
  maxNodes: _syntaxRuleNodeLimit,
  byteBound: false,
);

final class _SyntaxRuleValueBudget {
  var nodes = 0;
  var units = 0;
}

Object? _freezeSyntaxRuleValue(
  Object? value, {
  Set<String> stripKeys = const {},
  _SyntaxRuleValueBudget? budget,
}) {
  final used = budget ?? _SyntaxRuleValueBudget();
  final active = Set<Object>.identity();
  Object? visit(Object? item, int depth) {
    if (++used.nodes > _syntaxRuleNodeLimit || depth > _syntaxRuleDepthLimit) {
      throw const FormatException('Rule value structure limit');
    }
    if (item is String) {
      used.units += item.length;
    } else if (item is Map) {
      if (!active.add(item)) throw const FormatException('Cyclic rule value');
      try {
        final result = <String, Object?>{};
        for (final entry in item.entries) {
          final key = entry.key;
          if (key is! String || _unsafeSyntaxKeys.contains(key)) {
            throw const FormatException('Invalid rule key');
          }
          if (stripKeys.contains(key)) continue;
          used.units += key.length;
          if (used.units > _syntaxRuleInputLimit) {
            throw const FormatException('Rule text limit');
          }
          result[key] = visit(entry.value, depth + 1);
        }
        return Map<String, Object?>.unmodifiable(result);
      } finally {
        active.remove(item);
      }
    } else if (item is List) {
      if (!active.add(item)) throw const FormatException('Cyclic rule value');
      try {
        return List<Object?>.unmodifiable([
          for (final child in item) visit(child, depth + 1),
        ]);
      } finally {
        active.remove(item);
      }
    } else if (item != null &&
        item is! bool &&
        !(item is num && item.isFinite)) {
      throw const FormatException('Expected finite rule data');
    }
    if (used.units > _syntaxRuleInputLimit) {
      throw const FormatException('Rule text limit');
    }
    return item;
  }

  return visit(value, 0);
}

extension _RuleCommandScan on _CommandSyntax {
  ({String name, int arguments})? _head(String source, int at) {
    final end = _prefixEnd(source, at);
    if (end == null) return null;
    var cursor = allowPrefixWhitespace ? _syntaxWhitespace(source, end) : end;
    final nameAt = cursor;
    while (cursor < source.length &&
        _syntaxIdentifierUnit(source.codeUnitAt(cursor))) {
      cursor++;
    }
    final name = source.substring(nameAt, cursor);
    cursor = _syntaxWhitespace(source, cursor);
    if (name.isNotEmpty && cursor < source.length && source[cursor] == '(') {
      return (name: name, arguments: cursor + 1);
    }
    return null;
  }

  bool hasCall(String source) {
    var at = 0;
    while (at < source.length) {
      final start = allowPrefixWhitespace
          ? _prefixPattern.allMatches(source, at).firstOrNull?.start ?? -1
          : source.indexOf(prefix, at);
      if (start < 0) return false;
      final head = _head(source, start);
      if (head != null && operations.containsKey(head.name)) return true;
      at = start + 1;
    }
    return false;
  }

  Iterable<_SyntaxCall> scanAssignments(
    String source, {
    required void Function() onInvalid,
  }) sync* {
    var at = 0;
    while (at < source.length) {
      final char = source[at];
      if (char == '"' || char == "'" || char == '`') {
        at = _syntaxAfterRuleQuote(source, at);
      } else if (source.startsWith('//', at)) {
        final end = source.indexOf('\n', at + 2);
        at = end < 0 ? source.length : end + 1;
      } else if (source.startsWith('/*', at)) {
        final end = source.indexOf('*/', at + 2);
        at = end < 0 ? source.length : end + 2;
      } else if ((at == 0 ||
              !_syntaxIdentifierUnit(source.codeUnitAt(at - 1)) &&
                  source[at - 1] != '.') &&
          _prefixEnd(source, at) != null) {
        final head = _head(source, at);
        if (head == null) {
          at++;
          continue;
        }
        final frame = _syntaxSplitRuleCall(source, head.arguments);
        if (frame == null) {
          onInvalid();
          at = head.arguments;
          continue;
        }
        at = frame.end;
        try {
          final operation = operations[head.name];
          if (operation == null) {
            throw const FormatException('Unknown static command');
          }
          final args = frame.arguments;
          final offset = args.length == 3 && rootArguments.contains(args.first)
              ? 1
              : 0;
          final oldCheck =
              allowOldValue &&
              operation == 'set' &&
              offset == 0 &&
              args.length == 3;
          if ((!oldCheck && args.length != offset + 2) || operation != 'set') {
            throw const FormatException('Invalid static argument count');
          }
          final path = _syntaxRuleLiteral(args[offset]);
          if (path is! String) {
            throw const FormatException('Expected literal path');
          }
          final value = _syntaxRuleLiteral(args.last);
          final old = oldCheck ? _syntaxRuleLiteral(args[1]) : null;
          yield _SyntaxCall(operation, path, value, old, oldCheck, at);
        } on FormatException {
          onInvalid();
        }
      } else {
        at++;
      }
    }
  }
}

int _syntaxAfterRuleQuote(String source, int at) {
  final quote = source[at++];
  while (at < source.length) {
    final char = source[at++];
    if (char == quote) break;
    if (char == '\\' && at < source.length) at++;
  }
  return at;
}

({List<String> arguments, int end})? _syntaxSplitRuleCall(
  String source,
  int start,
) {
  final args = <String>[];
  final stack = <String>[')'];
  var argStart = start;
  for (var at = start; at < source.length && at - start <= 8192; at++) {
    final char = source[at];
    if (char == '"' || char == "'" || char == '`') {
      at = _syntaxAfterRuleQuote(source, at) - 1;
      if (at - start > 8192) return null;
    } else if (char == '(' || char == '[' || char == '{') {
      if (stack.length > _syntaxRuleDepthLimit + 1) return null;
      stack.add(switch (char) {
        '(' => ')',
        '[' => ']',
        _ => '}',
      });
    } else if (char == ')' || char == ']' || char == '}') {
      if (stack.removeLast() != char) return null;
      if (stack.isEmpty) {
        args.add(source.substring(argStart, at).trim());
        return (arguments: args, end: at + 1);
      }
    } else if (char == ',' && stack.length == 1) {
      args.add(source.substring(argStart, at).trim());
      if (args.length > 3) return null;
      argStart = at + 1;
    }
  }
  return null;
}

Object? _syntaxRuleLiteral(String source) {
  try {
    return _syntaxRuleJson(source);
  } on FormatException {
    if (!source.startsWith("'") || !source.endsWith("'")) rethrow;
    final parser = _LiteralSyntaxReader(
      source,
      0,
      maxDepth: _syntaxRuleDepthLimit,
      maxNodes: _syntaxRuleNodeLimit,
      maxCollectionLength: _syntaxRuleNodeLimit,
      maxStringLength: _syntaxRuleInputLimit,
    );
    final value = parser.string();
    if (parser.cursor != source.length) {
      throw const FormatException('Trailing expression');
    }
    return value;
  }
}

Map<String, Object?> _simpleSyntaxYaml(String source) {
  if (source.length > _syntaxRuleInputLimit) {
    throw const FormatException('YAML text limit');
  }
  final linePattern = RegExp(
    r'^( *)([^\s:#\[\]{}&*!|>][^:]*):(?:[ \t]+(.*)|\s*)$',
  );
  final result = <String, Object?>{};
  final stack = <({int indent, Map<String, Object?> object})>[];
  Map<String, Object?>? pending;
  for (final raw in source.split('\n')) {
    final line = raw.trimRight();
    if (line.isEmpty || line.trimLeft().startsWith('#')) continue;
    final match = linePattern.firstMatch(line);
    if (match == null) throw const FormatException('Unsupported YAML mapping');
    final indent = match[1]!.length;
    if (stack.isEmpty) {
      stack.add((indent: indent, object: result));
    } else if (indent > stack.last.indent) {
      if (pending == null || stack.length >= 32) {
        throw const FormatException('Invalid YAML indentation');
      }
      stack.add((indent: indent, object: pending));
    } else {
      while (stack.isNotEmpty && indent < stack.last.indent) {
        stack.removeLast();
      }
      if (stack.isEmpty || stack.last.indent != indent) {
        throw const FormatException('Invalid YAML indentation');
      }
    }
    final rawKey = match[2]!.trim();
    Object? parsedKey;
    try {
      parsedKey = _syntaxRuleLiteral(rawKey);
    } on FormatException {
      parsedKey = rawKey;
    }
    final key = parsedKey is String ? parsedKey : rawKey;
    if (key.isEmpty ||
        _unsafeSyntaxKeys.contains(key) ||
        stack.last.object.containsKey(key)) {
      throw const FormatException('Invalid YAML key');
    }
    final body = _yamlWithoutComment(match[3] ?? '').trim();
    if (body.isEmpty) {
      pending = <String, Object?>{};
      stack.last.object[key] = pending;
    } else {
      pending = null;
      Object? value;
      try {
        value = _syntaxRuleLiteral(body);
      } on FormatException {
        if (RegExp(r'''^[\s\[\]{}&*!|>"'`%@]''').hasMatch(body) ||
            body.contains(': ')) {
          rethrow;
        }
        value = body;
      }
      stack.last.object[key] = value;
    }
  }
  return result;
}

String _yamlWithoutComment(String value) {
  for (var at = 0; at < value.length; at++) {
    if (value[at] == '"' || value[at] == "'") {
      at = _syntaxAfterRuleQuote(value, at) - 1;
    } else if (value[at] == '#' && (at == 0 || value[at - 1] == ' ')) {
      return value.substring(0, at);
    }
  }
  return value;
}
